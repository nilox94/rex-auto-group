# Changelog

Until 1.0 the options can still change. This file says when, and what to change in your config.

## 0.1.0 - 2026-12-29

First release of the fork. It builds on rex-tidy-sidebar by yuyongyan29-dev.

### Added

- Live grouping: a tab moves into its project's session when it changes directory, opens, or closes, and stays selected. It is on by default; set `autogroup = false` to turn it off.
- The shortcut's picker always previews what it would move.
- `install.sh` installs the latest release, checks it with `rex config check`, and has `--uninstall`, which removes only what it added.
- Loads through Amber (`main = "autogroup"`).

### Changed

- The plugin lives in `lua/autogroup/`. Link that one folder into `~/.config/rex`; there is no `autogroup.lua` beside it any more.
- Renamed from `tidy_sidebar`: the module, the action and the option are `autogroup`.
- Sessions are no longer re-sorted by tab count, and only Rex's automatic session names are renamed.
- `label_default_tabs` is off by default, and `locale` defaults to `"auto"`.
- The watcher's pid file moved to `~/.local/state/rex/autogroup/watch.pid`, and the watcher stops itself when the plugin files are gone.
