#!/usr/bin/env python3
"""Record docs/demo.mp4 and docs/demo.gif from the real Rex app.

The demo makes one claim: a tab moves into its project when you `cd`.
Everything on screen is fictional: sessions, tabs, and directories are created
under /tmp/demo, shells run with HOME=/tmp/demo, and nothing is blurred. The
script refuses to record if Rex holds any session besides `Home`.

    python3 scripts/record_demo.py                   # stage, record, render
    python3 scripts/record_demo.py --stage-only      # stage, check, screenshot, tear down
    python3 scripts/record_demo.py --render-only .demo-work/last

Requirements: macOS, Rex with Remote Control on, swiftc, ffmpeg,
`pip install -r scripts/requirements.txt`.

While it runs the script temporarily rewrites ~/.config/rex/init.lua and sets
Rex's font sizes. It restores both, kills its demo sessions, and removes
/tmp/demo afterwards. The raw recording and event log stay in .demo-work/last
so `--render-only` can redo the overlays without recording again.
"""

import argparse
import getpass
import json
import os
import random
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"
DOCS = ROOT / "docs"
LAST = ROOT / ".demo-work" / "last"
CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "rex"
INIT_PATH = CONFIG_DIR / "init.lua"
DEFAULTS_DOMAIN = "com.superlogical.rex"
REX_HELPER = Path(
    "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
)

DEMO_ROOT = Path("/tmp/demo").resolve()  # /private/tmp/demo; shells use it as HOME
MARKER = ".rex-auto-group-demo"
SESSIONS = ("acme-shop", "notes-app", "scratch")
TABS = ("web", "api", "notes", "shell")
KEPT_SESSIONS = {"Home"}

TERMINAL_PT = 18
SIDEBAR_PT = 16
FPS = 30
CROP = (0, 0, 860, 430)  # window points; the part of Rex the video shows
SIDEBAR_W = 183
OUT_W, OUT_H = CROP[2] - CROP[0], CROP[3] - CROP[1]

# Timeline (seconds). Typing is paced like a person: BASE_DELAY plus jitter.
INTRO_HOLD = 3.0
BASE_DELAY, JITTER = 0.07, 0.06
PRE_ENTER = 0.7
POST_MOVE_HOLD = 3.6
BETWEEN_BEATS = 0.9
END_CARD = 4.5

CHROME_LABELS = {
    "Sidebar Tabs",
    "Tabs",
    "New Tab",
    "Collapse Session",
    "Expand Session",
    "Collapse Host",
    "Hide Sidebar",
    "Command Palette",
    "Activity",
    "This Mac",
    "New Session",
    "Add Remote Host",
    "Filter Hosts",
}

state = {
    "init_backup": None,
    "created": [],
    "restore_font": None,
    "restore_sidebar": "unset",
    "restore_tab": None,
    "restore_session": None,
    "recorder": None,
    "ffmpeg": None,
    "rex": None,
    "ui": None,
}


def log(message):
    print(message, file=sys.stderr, flush=True)


# --------------------------------------------------------------------------
# Tools
# --------------------------------------------------------------------------


def run(cmd, check=True, env=None):
    result = subprocess.run(cmd, check=False, text=True, capture_output=True, env=env)
    if check and result.returncode != 0:
        raise RuntimeError(
            f"{' '.join(map(str, cmd))} failed ({result.returncode}): "
            f"{result.stderr or result.stdout}"
        )
    return result


def find_ffmpeg():
    found = shutil.which("ffmpeg")
    if found:
        return found
    versions = (
        Path.home()
        / "Library/Application Support/Open Design/launcher/channels/stable/namespaces/release-stable/versions"
    )
    pattern = "*/payload/Open Design.app/Contents/Resources/app/node_modules/@ffmpeg-installer/darwin-arm64/ffmpeg"
    matches = sorted(p for p in versions.glob(pattern) if os.access(p, os.X_OK))
    if matches:
        return str(matches[-1])
    raise RuntimeError("ffmpeg not found")


def find_rex():
    found = shutil.which("rex")
    if found:
        return found
    if REX_HELPER.exists():
        return str(REX_HELPER)
    raise RuntimeError("rex CLI not found")


def rex(*args, check=True):
    return run([state["rex"], *args], check=check)


def rex_json(*args):
    args = list(args)
    at = args.index("--") if "--" in args else len(args)
    args.insert(at, "--json")
    return json.loads(rex(*args).stdout)


def ui(*args, check=True):
    return run([state["ui"], *args], check=check)


def lua_literal(value):
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return repr(value)
    if isinstance(value, dict):
        return "{ " + ", ".join(f"[{json.dumps(k)}] = {lua_literal(v)}" for k, v in value.items()) + " }"
    return json.dumps(value)


def perform(action, **args):
    """Run a Rex app action through Remote Control."""
    code = f"""
local list = rex.call("client.list", {{ kinds = {{ "app" }} }})
local id
for _, c in ipairs(list.clients or {{}}) do
  if c.connection_state ~= "lost" then id = c.client_id end
end
assert(id, "no Rex app connected")
local _, err = rex.call("client.perform", {{
  client_id = id, action = {json.dumps(action)}, args = {lua_literal(args)}, timeout_ms = 4000,
}})
if err then error(tostring(err)) end
"""
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as handle:
        handle.write(code)
    try:
        rex("do", handle.name)
    finally:
        os.unlink(handle.name)


def read_default(key):
    result = run(["defaults", "read", DEFAULTS_DOMAIN, key], check=False)
    return result.stdout.strip() if result.returncode == 0 else None


# --------------------------------------------------------------------------
# Staging
# --------------------------------------------------------------------------


def watcher_pids():
    out = run(["ps", "-ax", "-o", "pid=,uid=,command="], check=False).stdout
    pids = []
    for line in out.splitlines():
        parts = line.strip().split(None, 2)
        if len(parts) == 3 and parts[1] == str(os.getuid()):
            if "auto_group.lua" in parts[2] and "rex" in parts[2]:
                pids.append(int(parts[0]))
    return pids


def wait_for_watcher(timeout=6):
    deadline = time.time() + timeout
    while time.time() < deadline:
        if watcher_pids():
            return
        time.sleep(0.15)
    raise RuntimeError("auto_group watcher did not start")


def preflight():
    labels = {s.get("label") for s in rex_json("ls")["sessions"]}
    extra = labels - KEPT_SESSIONS
    if extra:
        raise RuntimeError(
            f"Rex has sessions besides Home: {sorted(extra)}. The sidebar would show "
            "them in the video. Close them (or run on a clean server) and retry."
        )
    if DEMO_ROOT.exists() and not (DEMO_ROOT / MARKER).exists():
        raise RuntimeError(f"{DEMO_ROOT} exists and is not a demo directory; remove it first")
    if not INIT_PATH.exists():
        raise RuntimeError(f"{INIT_PATH} not found")


def current_selection():
    for session in rex_json("ls")["sessions"]:
        view = rex_json("session", "inspect", session["session_id"])
        active = view.get("active_window_id")
        for window in view.get("windows") or []:
            if window.get("window_id") == active:
                return session.get("label"), window.get("label")
    return None, None


def write_demo_config():
    # The defaults are the point: no auto_group, no options.
    INIT_PATH.write_text('require("auto_group").setup{}\n')
    rex("config", "reload")
    time.sleep(0.8)
    wait_for_watcher()


def make_projects():
    if DEMO_ROOT.exists():
        shutil.rmtree(DEMO_ROOT)
    for sub in ("acme-shop/web", "acme-shop/api", "notes-app", "scratch"):
        (DEMO_ROOT / sub).mkdir(parents=True)
    (DEMO_ROOT / MARKER).write_text("temporary demo files\n")
    # A bare prompt, plus OSC 7 so Rex learns the directory after every command.
    (DEMO_ROOT / ".zshrc").write_text(
        "PS1='$ '\nRPROMPT=\nunsetopt PROMPT_SP\n"
        "precmd() { printf '\\e]7;file://%s%s\\a' \"$HOST\" \"$PWD\"; }\n"
    )
    for repo in ("acme-shop", "notes-app"):
        run(["git", "-C", str(DEMO_ROOT / repo), "init", "-q"])


SHELL_ENV = ["--env", f"HOME={DEMO_ROOT}", "--env", f"ZDOTDIR={DEMO_ROOT}"]


def blocks_for_session(sid):
    view = rex_json("session", "inspect", sid)
    blocks = {}
    for window in view.get("windows") or []:
        block_id = window.get("focused_block_id")
        if not block_id:
            for layer in window.get("layers") or []:
                for block in layer.get("blocks") or []:
                    block_id = block_id or block.get("block_id")
        if window.get("label") and block_id:
            blocks[window["label"]] = block_id
    return blocks


def create_session(label, first_tab, cwd, more=()):
    created = rex_json(
        "new", label, "-c", str(cwd), "--window", first_tab, *SHELL_ENV, "--", "zsh"
    )
    sid = created["session_id"]
    state["created"].append(sid)
    for tab, tab_cwd in more:
        rex_json(
            "window", "new", tab, "-s", sid, "-c", str(tab_cwd), "--focus=false",
            *SHELL_ENV, "--", "zsh",
        )
    return sid


def stage():
    make_projects()
    create_session(
        "acme-shop", "web", DEMO_ROOT / "acme-shop/web", [("api", DEMO_ROOT / "acme-shop/api")]
    )
    create_session("notes-app", "notes", DEMO_ROOT / "notes-app")
    scratch = create_session("scratch", "shell", DEMO_ROOT / "scratch")
    time.sleep(1.2)
    labels = [s["label"] for s in rex_json("ls")["sessions"]]
    expected = ["Home", *SESSIONS]
    if sorted(labels) != sorted(expected):
        raise RuntimeError(f"unexpected sessions after staging: {labels}")
    block = blocks_for_session(scratch)["shell"]
    ui("raise")
    time.sleep(0.4)
    if "shell - scratch" not in ui("title").stdout:
        ui("press", "shell", check=False)
        time.sleep(0.5)
    return block


def window_info():
    windows = json.loads(ui("windows").stdout)
    big = [w for w in windows if float(w.get("width") or 0) > 400]
    if not big:
        raise RuntimeError("Rex window not found")
    chosen = max(big, key=lambda w: float(w["width"]) * float(w["height"]))
    return chosen


def private_tokens():
    tokens = {
        getpass.getuser(),
        socket.gethostname().split(".")[0],
        str(Path.home()),
        run(["id", "-F"], check=False).stdout.strip(),
    }
    return {t for t in tokens if len(t) >= 3}


def check_visible(blocks):
    """Refuse to record unless everything visible is the fictional demo."""
    title = ui("title").stdout.strip()
    nodes = json.loads(ui("dump").stdout)
    top = min(float(n["y"]) for n in nodes if n.get("role") == "AXWindow")
    sidebar = {
        n["label"]
        for n in nodes
        if n.get("label")
        and float(n.get("y", 0)) >= top
        and float(n.get("x", 0)) < SIDEBAR_W
        and float(n.get("w", 0)) <= SIDEBAR_W
    }
    allowed = set(SESSIONS) | set(TABS) | KEPT_SESSIONS | CHROME_LABELS
    unknown = sidebar - allowed
    if unknown:
        raise RuntimeError(f"unexpected sidebar labels: {sorted(unknown)}")
    if any("Action failed" in (n.get("label") or "") for n in nodes):
        raise RuntimeError("Rex showed an error toast")
    screens = [rex("capture", "-b", b, "--trim", check=False).stdout for b in blocks]
    for line in "\n".join(screens).splitlines():
        text = line.strip()
        if text and not (text == "$" or text.startswith("$ cd ~/")):
            raise RuntimeError(f"terminal shows more than the demo prompt: {line!r}")
    haystack = "\n".join([title, *sidebar, *screens]).lower()
    for token in private_tokens():
        if token.lower() in haystack:
            raise RuntimeError(f"visible text contains {token!r}")
    return title


def row_rect(label):
    """The sidebar row for `label`, in window points."""
    win = window_info()
    for node in json.loads(ui("dump").stdout):
        w, h = float(node.get("w", 0)), float(node.get("h", 0))
        if node.get("label") == label and 100 <= w <= SIDEBAR_W and 18 <= h <= 60:
            return [float(node["x"]) - float(win["x"]), float(node["y"]) - float(win["y"]), w, h]
    raise RuntimeError(f"sidebar row {label!r} not found")


def session_label_of(block_id):
    for session in rex_json("ls")["sessions"]:
        view = rex_json("session", "inspect", session["session_id"])
        for window in view.get("windows") or []:
            for layer in window.get("layers") or []:
                for block in layer.get("blocks") or []:
                    if block.get("block_id") == block_id:
                        return session.get("label")
    return None


def wait_for_session(block_id, label, timeout=8):
    deadline = time.time() + timeout
    while time.time() < deadline:
        if session_label_of(block_id) == label:
            return time.time()
        time.sleep(0.05)
    raise RuntimeError(f"tab did not move into {label!r} within {timeout}s")


# --------------------------------------------------------------------------
# Recording
# --------------------------------------------------------------------------


def send_text(block, text):
    rex("send", "-b", block, "--", text)


def send_enter(block):
    rex("send-key", "-b", block, "enter")


def type_text(block, text, rng, keys):
    for char in text:
        started = time.time()
        send_text(block, char)
        keys.append({"t": started, "ch": char})
        wait = BASE_DELAY + rng.uniform(0, JITTER) - (time.time() - started)
        if wait > 0:
            time.sleep(wait)


def beat(block, command, destination, rng, events):
    entry = {"command": command, "destination": destination, "keys": []}
    type_text(block, command, rng, entry["keys"])
    time.sleep(PRE_ENTER)
    entry["enter"] = time.time()
    send_enter(block)
    entry["moved"] = wait_for_session(block, destination)
    time.sleep(1.4)
    entry["row"] = row_rect("shell")
    check_visible([block])
    time.sleep(POST_MOVE_HOLD - 1.4)
    events["beats"].append(entry)


def record(block, wid, geometry, run_dir):
    run_dir.mkdir(parents=True, exist_ok=True)
    raw = run_dir / "raw.mov"
    raw.unlink(missing_ok=True)
    rng = random.Random(7)
    events = {"window": geometry, "beats": [], "start_label": "scratch"}
    proc = subprocess.Popen(
        ["screencapture", "-v", "-o", "-l", wid, str(raw)],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    state["recorder"] = proc
    time.sleep(1.5)
    # Sync marker: a screenful of output, then clear. Its first frame anchors wall
    # time to video time during rendering.
    send_text(block, "seq 1 60")
    send_enter(block)
    events["sync"] = time.time()
    time.sleep(0.9)
    send_text(block, "clear")
    send_enter(block)
    time.sleep(0.8)
    events["start"] = time.time()
    time.sleep(INTRO_HOLD)
    beat(block, "cd ~/acme-shop/web", "acme-shop", rng, events)
    time.sleep(BETWEEN_BEATS)
    beat(block, "cd ~/notes-app", "notes-app", rng, events)
    events["end"] = time.time()
    time.sleep(0.4)
    stop_recorder()
    (run_dir / "events.json").write_text(json.dumps(events, indent=2))
    return events


def stop_recorder():
    proc = state["recorder"]
    state["recorder"] = None
    if proc and proc.poll() is None:
        proc.send_signal(signal.SIGINT)
        try:
            proc.wait(timeout=20)
        except subprocess.TimeoutExpired:
            proc.kill()


# --------------------------------------------------------------------------
# Rendering
# --------------------------------------------------------------------------


def probe_size(video):
    out = run([state["ffmpeg"], "-hide_banner", "-i", str(video)], check=False).stderr
    match = re.search(r"Video:.*?, (\d{2,5})x(\d{2,5})", out)
    if not match:
        raise RuntimeError(f"could not read video size from {video}")
    return int(match.group(1)), int(match.group(2))


def read_frames(video, w, h):
    cmd = [
        state["ffmpeg"], "-v", "error", "-i", str(video), "-vf", f"fps={FPS}",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-",
    ]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE)
    size = w * h * 3
    try:
        while True:
            buf = proc.stdout.read(size)
            if len(buf) < size:
                break
            yield np.frombuffer(buf, np.uint8).reshape(h, w, 3)
    finally:
        proc.kill()
        proc.wait()


def analyse(video, w, h, scale, win_w, win_h):
    """Per-frame change in the terminal pane and the sidebar."""

    def box(x0, y0, x1, y1):
        return tuple(int(v * scale) for v in (x0, y0, x1, y1))

    tx0, ty0, tx1, ty1 = box(SIDEBAR_W + 8, 110, win_w - 40, win_h - 60)
    sx0, sy0, sx1, sy1 = box(0, 50, SIDEBAR_W, win_h - 60)
    term, side, prev = [], [], None
    for frame in read_frames(video, w, h):
        cur = (
            frame[ty0:ty1, tx0:tx1].astype(np.int16),
            frame[sy0:sy1, sx0:sx1].astype(np.int16),
        )
        if prev is None:
            term.append(0.0)
            side.append(0.0)
        else:
            term.append(float(np.abs(cur[0] - prev[0]).mean()))
            side.append(float(np.abs(cur[1] - prev[1]).mean()))
        prev = cur
    return np.array(term), np.array(side)


def load_font(names, size, variation=None):
    for name in names:
        try:
            font = ImageFont.truetype(name, size)
            if variation:
                try:
                    font.set_variation_by_name(variation)
                except Exception:
                    pass
            return font
        except OSError:
            continue
    return ImageFont.load_default()


SANS = ["/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/HelveticaNeue.ttc"]
MONO = ["/System/Library/Fonts/SFNSMono.ttf", "/System/Library/Fonts/Menlo.ttc"]
ACCENT = (90, 160, 255)


class Layers:
    """Pre-rendered overlay layers; fades are alpha multiplies of cached images."""

    def __init__(self):
        self.caption_font = load_font(SANS, 30, "Semibold")
        self.pill_font = load_font(MONO, 26)
        self.key_font = load_font(SANS, 18, "Medium")
        self.cache = {}

    def fade(self, key, make, alpha):
        base = self.cache.setdefault(("base", key), make())
        step = max(0, min(10, round(alpha * 10)))
        if step == 10:
            return base
        faded = self.cache.get((key, step))
        if faded is None:
            faded = base.copy()
            channel = faded.getchannel("A").point(lambda p: p * step // 10)
            faded.putalpha(channel)
            self.cache[(key, step)] = faded
        return faded

    def caption(self, text, alpha):
        def make():
            layer = Image.new("RGBA", (OUT_W, OUT_H), (0, 0, 0, 0))
            draw = ImageDraw.Draw(layer)
            band = 70
            draw.rectangle([0, OUT_H - band, OUT_W, OUT_H], fill=(8, 10, 12, 215))
            width = draw.textlength(text, font=self.caption_font)
            draw.text(
                ((OUT_W - width) / 2, OUT_H - band / 2), text,
                font=self.caption_font, fill=(255, 255, 255, 255), anchor="lm",
            )
            return layer

        return self.fade(("caption", text), make, alpha)

    def pill(self, full, typed, enter_lit, show_key):
        def make():
            layer = Image.new("RGBA", (OUT_W, OUT_H), (0, 0, 0, 0))
            draw = ImageDraw.Draw(layer)
            text_w = draw.textlength(full, font=self.pill_font)
            key_w = 92
            w, h = int(text_w + 56 + key_w + 18), 58
            x0 = int(SIDEBAR_W + (OUT_W - SIDEBAR_W - w) / 2)
            y0 = OUT_H - 70 - 22 - h
            draw.rounded_rectangle([x0, y0, x0 + w, y0 + h], 16, fill=(14, 16, 20, 238),
                                   outline=(255, 255, 255, 60), width=2)
            draw.text((x0 + 28, y0 + h / 2), typed, font=self.pill_font,
                      fill=(255, 255, 255, 255), anchor="lm")
            if show_key:
                kx0 = x0 + w - key_w - 12
                fill = ACCENT + (255,) if enter_lit else (60, 64, 72, 255)
                draw.rounded_rectangle([kx0, y0 + 10, kx0 + key_w, y0 + h - 10], 10, fill=fill)
                draw.text((kx0 + key_w / 2, y0 + h / 2), "return", font=self.key_font,
                          fill=(255, 255, 255, 255), anchor="mm")
            return layer

        return self.fade(("pill", full, typed, enter_lit, show_key), make, 1.0)

    def pulse(self, rect, alpha):
        def make():
            layer = Image.new("RGBA", (OUT_W, OUT_H), (0, 0, 0, 0))
            x, y, w, h = rect
            ImageDraw.Draw(layer).rounded_rectangle(
                [x - 3, y - 3, x + w + 3, y + h + 3], 14, outline=ACCENT + (255,), width=4
            )
            return layer

        return self.fade(("pulse", tuple(rect)), make, alpha)


def end_card():
    img = Image.new("RGB", (OUT_W, OUT_H), (17, 21, 24))
    draw = ImageDraw.Draw(img)
    big = load_font(SANS, 46, "Bold")
    small = load_font(SANS, 24, "Regular")
    mono = load_font(MONO, 22)
    draw.text((OUT_W / 2, OUT_H / 2 - 30), "Tabs follow your projects.", font=big,
              fill=(255, 255, 255), anchor="mm")
    draw.text((OUT_W / 2, OUT_H / 2 + 28), "Live grouping is on by default.", font=small,
              fill=(170, 178, 186), anchor="mm")
    draw.text((OUT_W / 2, OUT_H - 44), "rex-auto-group", font=mono,
              fill=ACCENT, anchor="mm")
    return img


def render(run_dir):
    events = json.loads((run_dir / "events.json").read_text())
    raw = run_dir / "raw.mov"
    vw, vh = probe_size(raw)
    win = events["window"]
    win_w, win_h = float(win["width"]), float(win["height"])
    scale = vw / win_w
    log(f"video {vw}x{vh} (scale {scale:g}), analysing")
    term, side = analyse(raw, vw, vh, scale, win_w, win_h)

    big = np.nonzero(term > 0.5)[0]
    if not len(big):
        raise RuntimeError("sync marker not found in the recording")
    v_sync = big[0] / FPS

    def video_t(wall):
        return wall - events["sync"] + v_sync

    base = video_t(events["start"])
    end_t = video_t(events["end"]) - base

    beats = []
    for entry in events["beats"]:
        enter_v = video_t(entry["enter"])
        lo = int(enter_v * FPS)
        hits = [i for i in range(lo, min(len(side), lo + 5 * FPS)) if side[i] > 0.25]
        moved_v = hits[0] / FPS if hits else video_t(entry["moved"])
        beats.append({
            "command": entry["command"],
            "keys": [(video_t(k["t"]) - base, k["ch"]) for k in entry["keys"]],
            "enter": enter_v - base,
            "moved": moved_v - base,
            "row": entry["row"],
        })
        log(f"{entry['command']}: enter {beats[-1]['enter']:.2f}s, move seen {beats[-1]['moved']:.2f}s")

    first = [b["keys"][0][0] for b in beats]
    captions = [
        (0.0, first[0], f"This tab is in {events['start_label']}."),
        (first[0], beats[0]["moved"], "Just cd into a project."),
        (beats[0]["moved"], first[1], "The tab moves itself."),
        (first[1], end_t, "Any project. Any time."),
    ]

    layers = Layers()
    n_main = int(end_t * FPS)
    n_end = int(END_CARD * FPS)
    fade_frames = int(0.4 * FPS)
    card = end_card()
    crop = tuple(int(v * scale) for v in CROP)
    base_idx = round(base * FPS)
    sheet_every = int(1.6 * FPS)
    sheet = []
    last_main = None

    out_mp4 = DOCS / "demo.mp4"
    DOCS.mkdir(exist_ok=True)
    encoder = subprocess.Popen(
        [
            state["ffmpeg"], "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24",
            "-s", f"{OUT_W}x{OUT_H}", "-r", str(FPS), "-i", "-",
            "-c:v", "libx264", "-preset", "slow", "-crf", "20", "-pix_fmt", "yuv420p",
            "-movflags", "+faststart", str(out_mp4),
        ],
        stdin=subprocess.PIPE,
    )

    def emit(img, k):
        encoder.stdin.write(img.convert("RGB").tobytes())
        if k % sheet_every == 0:
            sheet.append(img.convert("RGB").resize((OUT_W // 2, OUT_H // 2)))

    def alpha_in(t, start):
        return min(1.0, (t - start) / 0.2 + 0.05)

    for k, frame in enumerate(read_frames(raw, vw, vh)):
        if k < base_idx:
            continue
        i = k - base_idx
        if i >= n_main:
            break
        t = i / FPS
        img = Image.fromarray(frame[crop[1]:crop[3], crop[0]:crop[2]]).convert("RGBA")
        if scale != 1:
            img = img.resize((OUT_W, OUT_H), Image.LANCZOS)
        for beat_ in beats:
            if beat_["moved"] <= t < beat_["moved"] + 1.8:
                phase = (t - beat_["moved"]) / 1.8
                alpha = 1.0 if phase < 0.55 else max(0.0, (1.0 - phase) / 0.45)
                img = Image.alpha_composite(img, layers.pulse(beat_["row"], float(alpha)))
        for start, stop, text in captions:
            if start <= t < stop:
                img = Image.alpha_composite(img, layers.caption(text, alpha_in(t, start)))
        for beat_ in beats:
            if beat_["keys"][0][0] - 0.2 <= t < beat_["moved"] + 0.7:
                typed = "".join(ch for kt, ch in beat_["keys"] if kt <= t)
                pressed = t >= beat_["enter"]
                lit = pressed and t < beat_["moved"]
                img = Image.alpha_composite(
                    img, layers.pill(beat_["command"], typed, lit, pressed)
                )
        last_main = img
        emit(img, i)

    for j in range(n_end):
        if j < fade_frames:
            img = Image.blend(last_main.convert("RGB"), card, (j + 1) / fade_frames)
        else:
            img = card
        emit(img, n_main + j)
    encoder.stdin.close()
    encoder.wait()
    if encoder.returncode != 0:
        raise RuntimeError("mp4 encode failed")

    palette = (
        "fps=12,scale=800:-1:flags=lanczos,split[a][b];"
        "[a]palettegen=max_colors=128:stats_mode=diff[p];"
        "[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle"
    )
    run([state["ffmpeg"], "-v", "error", "-y", "-i", str(out_mp4), "-vf", palette,
         "-loop", "0", str(DOCS / "demo.gif")])

    cols = 3
    rows = (len(sheet) + cols - 1) // cols
    contact = Image.new("RGB", (cols * OUT_W // 2, rows * OUT_H // 2), "white")
    for n, thumb in enumerate(sheet):
        contact.paste(thumb, ((n % cols) * OUT_W // 2, (n // cols) * OUT_H // 2))
    contact.save(run_dir / "review.png")
    total = (n_main + n_end) / FPS
    log(f"wrote {out_mp4} ({out_mp4.stat().st_size // 1024} KB, {total:.1f}s), "
        f"{DOCS / 'demo.gif'} ({(DOCS / 'demo.gif').stat().st_size // 1024} KB)")
    log(f"contact sheet: {run_dir / 'review.png'}")


# --------------------------------------------------------------------------
# Restore and main
# --------------------------------------------------------------------------


def restore():
    stop_recorder()
    for session in rex_json("ls")["sessions"] if state["rex"] else []:
        if session.get("label") in SESSIONS or session["session_id"] in state["created"]:
            rex("kill", session["session_id"], check=False)
    if state["init_backup"] is not None:
        INIT_PATH.write_text(state["init_backup"])
        rex("config", "reload", check=False)
        time.sleep(0.8)
        pids = watcher_pids()
        keep = None
        pid_file = CONFIG_DIR / "auto_group.watch.pid"
        if pid_file.exists() and pid_file.read_text().strip().isdigit():
            keep = int(pid_file.read_text().strip())
        if len(pids) > 1:
            for pid in pids:
                if pid != keep:
                    try:
                        os.kill(pid, signal.SIGTERM)
                    except (ProcessLookupError, PermissionError):
                        pass
    if state["restore_font"] is not None:
        perform("client.setting.terminal.typography.size", value=int(state["restore_font"]))
    if state["restore_sidebar"] == "unset":
        perform("client.setting.interface.window.sidebar_text_size", reset=True)
    elif state["restore_sidebar"] is not None:
        perform("client.setting.interface.window.sidebar_text_size",
                value=int(state["restore_sidebar"]))
    if state["restore_tab"]:
        if not ui("press", state["restore_tab"], check=False).returncode == 0 and state["restore_session"]:
            ui("press", state["restore_session"], check=False)
    elif state["restore_session"]:
        ui("press", state["restore_session"], check=False)
    if (DEMO_ROOT / MARKER).exists():
        shutil.rmtree(DEMO_ROOT, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--stage-only", action="store_true")
    parser.add_argument("--render-only", metavar="DIR", type=Path)
    args = parser.parse_args()

    state["ffmpeg"] = find_ffmpeg()
    if args.render_only:
        render(args.render_only)
        return

    os.environ["PATH"] = os.pathsep.join(
        [str(Path.home() / ".local/bin"), "/opt/homebrew/bin", str(REX_HELPER.parent),
         os.environ.get("PATH", "")]
    )
    state["rex"] = find_rex()
    ui_bin = Path(tempfile.mkdtemp(prefix="rex-auto-group-ui-")) / "rex_ui"
    run(["swiftc", "-O", str(SCRIPTS / "rex_ui.swift"), "-o", str(ui_bin)])
    state["ui"] = str(ui_bin)

    preflight()
    state["init_backup"] = INIT_PATH.read_text()
    state["restore_session"], state["restore_tab"] = current_selection()
    state["restore_font"] = read_default("Workspace.terminalFontPointSize")
    state["restore_sidebar"] = (
        read_default("Workspace.sidebarTextPointSize") or "unset"
    )
    try:
        write_demo_config()
        perform("client.setting.terminal.typography.size", value=TERMINAL_PT)
        perform("client.setting.interface.window.sidebar_text_size", value=SIDEBAR_PT)
        block = stage()
        blocks = list(blocks_for_session_all())
        title = check_visible(blocks)
        log(f"staged and checked: {title}")
        info = window_info()
        if args.stage_only:
            LAST.mkdir(parents=True, exist_ok=True)
            run(["screencapture", "-o", "-x", "-l", str(info["id"]), str(LAST / "stage.png")])
            log(f"screenshot: {LAST / 'stage.png'}")
            return
        geometry = {k: info[k] for k in ("x", "y", "width", "height")}
        record(block, str(info["id"]), geometry, LAST)
    finally:
        try:
            restore()
        except Exception as exc:  # restoring is best effort; report and continue
            log(f"restore problem: {exc}")
    render(LAST)


def blocks_for_session_all():
    for session in rex_json("ls")["sessions"]:
        if session.get("label") in SESSIONS:
            yield from blocks_for_session(session["session_id"]).values()


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        if os.environ.get("DEMO_DEBUG"):
            raise
        log(f"error: {exc}")
        sys.exit(1)
