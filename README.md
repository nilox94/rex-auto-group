# rex-auto-group

English | [简体中文](README.zh-CN.md)

**Keep [Rex](https://www.superlogical.com/rex) tabs in their project's session. `cd` into a project and the tab follows.**

<p align="center">
  <img src="docs/demo.gif" alt="A tab named shell starts in the scratch session. Typing cd ~/acme-shop/web moves it into the acme-shop session, and cd ~/notes-app moves it into notes-app." width="800">
</p>

<p align="center"><a href="docs/demo.mp4">Watch the demo as MP4</a></p>

It is on by default. Install it and keep working. It never closes a running tab or pane.

## Credits and what this fork adds

`rex-auto-group` is a fork of [rex-tidy-sidebar](https://github.com/yuyongyan29-dev/rex-tidy-sidebar) by yuyongyan29-dev, and it builds directly on that work: the project grouping, the picker, the preview, and the `Shift+Cmd+O` regroup all come from the original. Thank you to yuyongyan29-dev for it.

This fork adds a live path. Alongside the shortcut, a tab is regrouped on its own when it changes directory, opens, or closes. Because that runs unattended, it also makes a few small choices:

- It leaves the order of your sessions as you arranged it.
- It renames only Rex's automatic session names, such as `quiet-meadow`.
- After a live move, the tab that moved stays selected.

## Requirements

- Rex, with **Remote Control** turned on in Rex Settings → General.
- Without Remote Control, grouping still works. The moved tab just does not stay selected, and the log says so.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/nilox94/rex-auto-group/main/install.sh | bash
```

Or copy `auto_group.lua` and the `auto_group/` directory into `~/.config/rex/`, then add this to `~/.config/rex/init.lua`:

```lua
require("auto_group").setup{}
```

Reload with `rex config reload`. The installer reloads for you.

### Coming from rex-tidy-sidebar

Remove its `require("tidy_sidebar")` line from `init.lua` first. Both plugins bind `Shift+Cmd+O`.

### Uninstall

Delete `auto_group.lua`, the `auto_group/` directory, and the `require("auto_group")` line from `~/.config/rex/init.lua`, then run `rex config reload`.

## How it works

**Live grouping** moves only the tab that changed. A `cd` moves that tab to the session named after its project, creating the session if needed. The tab stays selected. A session left empty by the move is removed.

**The shortcut** (`Shift+Cmd+O`) regroups every tab at once. It can create sessions, rename automatic ones, and remove empty ones. Use it when you want to regroup the whole sidebar. A single `cd` is handled by live grouping.

Projects are named by git root, so tabs in `repo/frontend` and `repo/backend` both group under `repo`. A tab in your home directory goes to `Home`.

If `shortcut_mode` is unset, the shortcut opens a picker whose first entry previews what it would move. Set `shortcut_mode` to `"tidy_only"` or `"tidy_and_collapse"` to skip the picker.

## Configuration

All options are optional. These are the defaults:

| Option | Default | Effect |
|---|---|---|
| `auto_group` | `true` | Follow directory changes and new or closed tabs. `false` turns live grouping off |
| `auto_collapse` | `false` | Collapse other sessions after a live move |
| `group_by` | `"git_root"` | `"git_root"` or `"cwd"` |
| `cleanup_empty` | `true` | Remove sessions left with no tabs |
| `rename_auto_sessions` | `true` | Rename only Rex's automatic session names |
| `label_default_tabs` | `false` | The shortcut renames default tab names (`Window 42ad5b05`) to the group name |
| `shortcut_mode` | `nil` | `nil` opens the picker. Or `"tidy_only"`, `"tidy_and_collapse"`, `"collapse_only"` |
| `key` | `"shift+cmd+o"` | Shortcut. `false` or `""` disables it |
| `home_label` / `root_label` | `"Home"` / `"Root"` | Group names for your home directory and `/` |
| `locale` | `"auto"` | `"en"`, `"zh"`, or `"auto"` (follows `LANG`) |
| `ignore_sessions` | `{}` | Session names to leave alone |
| `aliases` | `{}` | Rename a group, by path or by folder name |

Example:

```lua
require("auto_group").setup{
  shortcut_mode = "tidy_only",
  ignore_sessions = { "pinned" },
  aliases = {
    ["my-very-long-project-folder"] = "my-project",
  },
}
```

## Preview

```bash
rex do -e 'print(rex.json.encode(rex.invoke("auto_group", { mode = "preview" })))'
```

Lists the moves, creates, renames, labels, and skipped tabs without changing anything.

## Troubleshooting

- **Tabs do not move.** The live watcher is a background process. Check that `~/.config/rex/auto_group.watch.pid` exists and the process is running. It logs through Rex, so run `rex server logs` and look for lines starting with `auto_group:`.
- **The tab moves but is not selected.** Turn on Remote Control in Rex Settings → General.
- **Stop live grouping.** Set `auto_group = false` and run `rex config reload`.

## Development

```bash
lua tests/test_auto_group.lua
rex do tests/test_auto_group.lua
```

The demo is recorded from the real Rex app with fictional sessions and directories. It needs macOS, `swiftc`, ffmpeg, and `pip install -r scripts/requirements.txt`. See the docstring in `scripts/record_demo.py` before running it, because it temporarily rewrites your Rex config.

```bash
python3 scripts/record_demo.py
```

## License

[MIT](LICENSE). Original work copyright 2026 yuyongyan29-dev.
