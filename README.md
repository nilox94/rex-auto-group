# rex-tidy-sidebar

[![CI](https://github.com/yuyongyan29-dev/rex-tidy-sidebar/actions/workflows/ci.yml/badge.svg)](https://github.com/yuyongyan29-dev/rex-tidy-sidebar/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

English | [简体中文](README.zh-CN.md)

**One-shortcut smart sidebar organizer for [Rex](https://www.superlogical.com/rex).**

Inspired by browser "Tidy Tabs", `rex-tidy-sidebar` scans every tab across your Rex sessions, detects each tab's Git root or working directory, groups scattered tabs into cleanly named project sessions, sorts them, and keeps your active tab focused — **without ever closing a running tab or pane**.

```text
BEFORE                                  AFTER  (Shift + Cmd + O)
─────────────────────────────           ─────────────────────────────
▼ brave-meadow                          ▼ api-server
    codex: fix auth (api-server)            codex: fix auth
    agy: refactor db (api-server/db)        agy: refactor db
    zsh (web-app)                           dev server
    dev server (api-server)             ▼ web-app
    claude: landing page (web-app)          zsh
    notes (personal)                        claude: landing page
                                        ▼ personal
                                            notes
```

## Features

- **Zero dependencies** — single pure Lua file running natively inside Rex's built-in Lua runtime.
- **Git-root aware** — tabs in `repo/frontend` and `repo/backend` automatically group under `repo`.
- **Non-destructive by design** — uses `session.transfer_window`, so running processes, coding agents, split layouts, and scrollback stay intact. Never closes a window; only removes sessions left completely empty (`0` tabs).
- **Smart session reuse** — matches existing session labels first, or renames the largest matching session in place to minimize moves.
- **Interactive preview menu** — shows the exact grouping summary before touching anything (`Esc` to cancel).
- **Focus preserved** — returns right to the tab you were looking at, with optional one-click collapse of other sessions.
- **Customizable** — supports English & Chinese UI, custom folder aliases, ignored/pinned sessions, sort order, and custom shortcuts.

## Quick Install

### One-line install (macOS / Linux)

```bash
curl -fsSL https://raw.githubusercontent.com/yuyongyan29-dev/rex-tidy-sidebar/main/install.sh | bash
```

### Manual install

1. Download `tidy_sidebar.lua` into your Rex config directory:

```bash
curl -fsSL https://raw.githubusercontent.com/yuyongyan29-dev/rex-tidy-sidebar/main/tidy_sidebar.lua \
  -o ~/.config/rex/tidy_sidebar.lua
```

2. Add this line to `~/.config/rex/init.lua`:

```lua
require("tidy_sidebar").setup{}
```

3. Reload Rex config:

```bash
rex config reload
```

## Usage

- **Shortcut**: Press **`Shift + Cmd + O`** anywhere in Rex.
- **Command Palette**: Search for **`Tidy Sidebar Sessions`** (or **`整理侧边栏会话`**).
- **Interactive menu options**:
  1. **Organize by project (keep all expanded)** *(Default)* — groups tabs, renames and sorts sessions, keeps all sessions expanded.
  2. **Organize by project & collapse others** — organizes and folds non-active sessions.
  3. **Collapse other sessions only** — leaves sessions untouched and folds non-active ones.
- **CLI / Dry-run preview**:

```bash
rex do -e 'print(rex.json.encode(rex.invoke("tidy_sidebar", { mode = "preview" })))'
```

## Configuration

All options are optional:

```lua
require("tidy_sidebar").setup{
  key = "shift+cmd+o",          -- Shortcut key (set to false to disable keybinding)
  locale = "en",                -- "en" | "zh" | "auto" (detects from LANG/LC_ALL)
  default_mode = "tidy_only",   -- "tidy_only" | "tidy_and_collapse"
  sort = "count_desc",          -- "count_desc" (most tabs first) | "alpha" (A-Z)
  group_by = "git_root",        -- "git_root" (nearest .git root) | "cwd" (exact folder)
  home_label = "Home",          -- Session name for tabs at $HOME
  cleanup_empty = true,         -- Destroy sessions left with 0 tabs after transfers
  ignore_sessions = {           -- Session labels to never move, rename, or clean up
    "pinned",
  },
  aliases = {                   -- Map a full path or folder name to a custom session name
    ["my-very-long-project-folder"] = "my-project",
  },
}
```

Run `rex config reload` after editing `init.lua`.

## Testing

```bash
# With Lua 5.1
lua5.1 tests/test_tidy_sidebar.lua

# Or using Rex's built-in Lua runtime (no local Lua install needed)
rex do tests/test_tidy_sidebar.lua
```

## License

[MIT](LICENSE)
