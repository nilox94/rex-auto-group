# rex-autogroup

English | [简体中文](README.zh-CN.md)

**Keep [Rex](https://www.superlogical.com/rex) tabs in their project's session. `cd` into a project and the tab follows.**

<p align="center">
  <img src="https://raw.githubusercontent.com/nilox94/rex-autogroup/media/demo.gif" alt="A tab named shell starts in the scratch session. Typing cd ~/acme-shop/web moves it into the acme-shop session, and cd ~/notes-app moves it into notes-app." width="800">
</p>

<p align="center"><a href="https://raw.githubusercontent.com/nilox94/rex-autogroup/media/demo.mp4">Watch the demo as MP4</a></p>

It is on by default. Install it and keep working. It never closes a running tab or pane.

## Credits and what this fork adds

`rex-autogroup` is a fork of [rex-tidy-sidebar](https://github.com/yuyongyan29-dev/rex-tidy-sidebar) by yuyongyan29-dev, and it builds directly on that work: the project grouping, the picker, the preview, and the `Shift+Cmd+O` regroup all come from the original. Thank you to yuyongyan29-dev for it.

This fork adds a live path. Alongside the shortcut, a tab is regrouped on its own when it changes directory, opens, or closes. Because that runs unattended, it also makes a few small choices:

- It leaves the order of your sessions as you arranged it.
- It renames only Rex's automatic session names, such as `quiet-meadow`.
- After a live move, the tab that moved stays selected.

## Requirements

- Rex for Mac, tested with Rex 1.0.1.
- **Remote Control** turned on in Rex Settings → General. Without it, grouping still works, but the moved tab does not stay selected, and the log says so.

## Install

### With the script

```sh
curl -fsSL https://raw.githubusercontent.com/nilox94/rex-autogroup/main/install.sh | sh
```

Then choose Reload Config in Rex's command palette, or run `rex config reload`.

The script puts a checkout of the latest release into `~/.local/share/rex/autogroup`, links its `lua/autogroup` folder into your Rex config folder and adds one line to the end of `init.lua`. When `init.lua` is a symlink or already loads autogroup, it prints the line and you add it yourself. It runs `rex config check` afterwards and takes the line out again if the check fails. Run it again to update.

To remove what it added, and only that:

```sh
curl -fsSL https://raw.githubusercontent.com/nilox94/rex-autogroup/main/install.sh | sh -s -- --uninstall
```

### By hand

```sh
mkdir -p ~/.config/rex
git clone --single-branch https://github.com/nilox94/rex-autogroup ~/.local/share/rex/autogroup
ln -s ~/.local/share/rex/autogroup/lua/autogroup ~/.config/rex/autogroup
```

This follows `main`. For a [release](https://github.com/nilox94/rex-autogroup/releases), add `--branch` and its tag to `git clone`.

Add this to `~/.config/rex/init.lua` and reload the config:

```lua
require("autogroup").setup({})
```

To remove it, delete the link, the checkout and that line.

### With Amber

In your [Amber](https://github.com/rawnly/amber) setup:

```lua
amber.setup({
  plugins = {
    { "nilox94/rex-autogroup", main = "autogroup", opts = {} },
  },
})
```

`main` is needed because the repository is not called `autogroup.rex`. Amber has no uninstall command: delete the spec and run `amber clean`.

I have loaded the plugin through Amber with `rex config check` and a `path` spec. I have not run `amber install` from GitHub, and I have not tried [rexd](https://github.com/tornikegomareli/rexd) or [rexpkg](https://github.com/bedirhangull/rexpkg). The layout follows what their documentation asks for.

Whichever way you install, a plugin manager that removes the files does not stop the watcher this plugin starts. It notices within half a minute and stops itself.

### Coming from rex-tidy-sidebar

Remove its `require("tidy_sidebar")` line from `init.lua` first. Both plugins bind `Shift+Cmd+O`.

## How it works

**Live grouping** moves only the tab that changed. A `cd` moves that tab to the session named after its project, creating the session if needed. The tab stays selected. A session left empty by the move is removed.

**The shortcut** (`Shift+Cmd+O`) regroups every tab at once. It can create sessions, rename automatic ones, and remove empty ones. Use it when you want to regroup the whole sidebar. A single `cd` is handled by live grouping.

Projects are named by git root, so tabs in `repo/frontend` and `repo/backend` both group under `repo`. A tab in your home directory goes to `Home`.

If `shortcut_mode` is unset, the shortcut opens a picker whose first entry previews what it would move. Set `shortcut_mode` to `"tidy_only"` or `"tidy_and_collapse"` to skip the picker.

Live grouping runs in a small background process that `setup()` starts with `rex do`. Its process id is in `~/.local/state/rex/autogroup/watch.pid`.

## Configuration

All options are optional. These are the defaults:

| Option | Default | Effect |
|---|---|---|
| `autogroup` | `true` | Follow directory changes and new or closed tabs. `false` turns live grouping off |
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
require("autogroup").setup({
  shortcut_mode = "tidy_only",
  ignore_sessions = { "pinned" },
  aliases = {
    ["my-very-long-project-folder"] = "my-project",
  },
})
```

## Preview

```sh
rex do autogroup mode=preview
```

Lists the moves, creates, renames, labels, and skipped tabs without changing anything.

## Something broken?

- **Tabs do not move.** Check that the watcher is running: `ps -p "$(cat ~/.local/state/rex/autogroup/watch.pid)"` should show a `rex do --all …/autogroup/watcher.lua` process. If it is not, run `rex config reload`. The log is `rex server logs`, and the plugin's lines start with `autogroup:`.
- **The tab moves but is not selected.** Turn on Remote Control in Rex Settings → General.
- **Stop live grouping.** Set `autogroup = false` and run `rex config reload`.

To report a bug, [open an issue](https://github.com/nilox94/rex-autogroup/issues/new?template=bug.yml). The form asks for your Rex version and the output of `rex do autogroup mode=preview`.

## Limits

- Live grouping follows Rex's `terminal.pwd_changed` event. A tab whose program does not report its directory does not move.
- The watcher is a separate process started with `rex.exec.start`. Rex is still in beta, and an update to it can break this plugin.
- The shortcut regroups everything, including sessions you made by hand. Use `ignore_sessions` for the ones to leave alone, and `mode=preview` to look first.
- Tested with Rex 1.0.1 on macOS. Other versions and platforms are untested.

## Development

[mise](https://mise.jdx.dev) installs the pinned tools (Lua 5.1, which is what Rex runs, StyLua, ShellCheck and shfmt) and runs the tasks:

```sh
mise install
mise run check   # what CI runs: formatting, syntax, unit tests, installer tests
mise run fmt     # format the sources
```

Without mise, `lua tests/test_autogroup.lua` and `sh tests/install_test.sh` run the tests. The unit tests use a fake Rex. The installer tests run `install.sh` in throwaway home folders against a local fixture repository and a stub `rex`.

To work on the plugin in Rex, link `lua/autogroup` from your checkout into `~/.config/rex` and run `rex config reload` after a change.

The demo is recorded from the real Rex app with fictional sessions and directories, and it lives on the `media` branch so a clone of `main` does not carry it. `mise run demo` needs macOS, `swiftc`, ffmpeg and Python 3. Read the docstring in `scripts/record_demo.py` first, because it temporarily rewrites your Rex config. `mise run media` then publishes the result.

See the [changelog](CHANGELOG.md) for what changed in each release.

## License

[MIT](LICENSE). Original work copyright 2026 yuyongyan29-dev.
