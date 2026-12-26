# rex-auto-group

English | [简体中文](README.zh-CN.md)

**Keep [Rex](https://www.superlogical.com/rex) tabs grouped by project.**

`rex-auto-group` is a fork of [rex-tidy-sidebar](https://github.com/yuyongyan29-dev/rex-tidy-sidebar) by yuyongyan29-dev. The original plugin grouped scattered tabs on a shortcut. This fork keeps that grouping, leaves the sidebar order and the names you chose alone, and moves a tab when its directory changes.

It never closes a running tab or pane.

## Features

- **Git-root aware.** Tabs in `repo/frontend` and `repo/backend` group under `repo`.
- **Stable sidebar.** Groups stay in the order they were first seen. The plugin does not sort or reorder sessions.
- **Names you chose stay.** Only Rex’s automatic session names, such as `quiet-meadow`, are renamed. Default tab names such as `Window 42ad5b05` can take the group name.
- **Shortcut rewrite.** `Shift+Cmd+O` can regroup every tab. That is the repair pass.
- **Live grouping.** With `auto_group = true`, a `cd`, a new tab, or a closed tab updates only that tab.
- **Focus stays put on the shortcut.** After a rewrite, the tab named by the shortcut stays selected. Live grouping moves the tab that changed and leaves the app’s selection alone, because Rex does not report which tab is on screen. The shortcut restore needs Remote Control in Rex Settings → General.
- **Preview.** The picker and `mode=preview` list the moves, creates, renames, labels, and skipped tabs.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/nilox94/rex-auto-group/main/install.sh | bash
```

Or copy `auto_group.lua` and the `auto_group/` directory into `~/.config/rex/`, then add:

```lua
require("auto_group").setup{
  auto_group = true,
}
```

Reload with `rex config reload`.

Turn on **Remote Control** in Rex Settings → General. Auto Group checks this during install and setup, and asks you to enable it when it is off.

## Shortcut and live grouping

A full rewrite scans every tab and moves each one into its project session. It can create a session, rename an automatic session, relabel a default tab, and destroy a session that ends up empty. That is useful when the sidebar has drifted. It is the wrong reaction to a single `cd`, because one directory change would reshuffle every group.

So:

- The shortcut runs the full rewrite.
- Live grouping moves only the tab that changed.
- Group order is not rewritten in either path.

If `shortcut_mode` is unset, the shortcut opens a picker. Set it to `"tidy_only"` or `"tidy_and_collapse"` to run immediately.

## Configuration

```lua
require("auto_group").setup{
  key = "shift+cmd+o",
  locale = "en",                 -- "en" | "zh" | "auto"
  shortcut_mode = nil,           -- nil opens the picker; "tidy_only" | "tidy_and_collapse" | "collapse_only"
  auto_group = true,             -- follow directory changes
  auto_collapse = false,         -- unused by live grouping; the shortcut uses tidy_and_collapse
  group_by = "git_root",         -- "git_root" | "cwd"
  home_label = "Home",
  root_label = "Root",
  cleanup_empty = true,
  rename_auto_sessions = true,   -- rename only Rex automatic session names
  label_default_tabs = true,     -- label only default tab names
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

## Testing

```bash
lua tests/test_auto_group.lua
rex do tests/test_auto_group.lua
```

## License

[MIT](LICENSE). Original work copyright 2026 yuyongyan29-dev.
