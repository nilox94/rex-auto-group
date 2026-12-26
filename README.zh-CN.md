# rex-auto-group

[English](README.md) | 简体中文

**让 [Rex](https://www.superlogical.com/rex) 的标签页按项目归类。**

`rex-auto-group` 是 [rex-tidy-sidebar](https://github.com/yuyongyan29-dev/rex-tidy-sidebar) 的分支，原作者为 yuyongyan29-dev。原插件通过快捷键整理散落的标签页。这个分支保留按项目归类，但不改侧边栏顺序，也不改你自己起的名字，并在目录变化时移动对应的标签页。

它不会关闭任何正在运行的标签页或分栏。

## 特性

- **识别 Git 根目录。** `repo/frontend` 和 `repo/backend` 会归到 `repo`。
- **侧边栏顺序保持不变。** 分组按首次出现的顺序保留，不会排序或重排会话。
- **保留你起的名字。** 只会重命名 Rex 自动生成的会话名，例如 `quiet-meadow`。默认标签页名如 `Window 42ad5b05` 可以改成组名。
- **快捷键做完整整理。** `Shift+Cmd+O` 可以重新归类每一个标签页，用来修复已经乱掉的侧边栏。
- **实时归类。** 打开 `auto_group = true` 后，`cd`、新建标签页或关闭标签页只影响那一个标签页。
- **快捷键会保住焦点。** 完整整理后，快捷键所指的标签页保持选中。实时归类只移动发生变化的标签页，不改应用当前的选择，因为 Rex 不会报告屏幕上正在显示哪一个标签页。快捷键恢复选中需要在 Rex 设置 → 通用 中打开远程控制。
- **预览。** 选择菜单和 `mode=preview` 会列出移动、创建、重命名、标记和跳过的标签页。

## 安装

```bash
curl -fsSL https://raw.githubusercontent.com/nilox94/rex-auto-group/main/install.sh | bash
```

或者把 `auto_group.lua` 和 `auto_group/` 目录复制到 `~/.config/rex/`，然后加入：

```lua
require("auto_group").setup{
  auto_group = true,
}
```

然后执行 `rex config reload`。

请在 Rex 设置 → 通用 中打开 **远程控制**。安装和启动时会检查这项设置；如果没开，会提示你打开。

## 快捷键和实时归类

完整整理会扫描每一个标签页，并把它们移到对应的项目会话。它可能创建会话、重命名自动会话、标记默认标签页，并删除已经变空的会话。侧边栏乱了的时候，这样做是合适的。但一次 `cd` 不应该触发它，否则一个目录变化会重排所有分组。

因此：

- 快捷键执行完整整理。
- 实时归类只移动发生变化的那个标签页。
- 两种路径都不会改分组顺序。

如果没有设置 `shortcut_mode`，快捷键会打开选择菜单。把它设为 `"tidy_only"` 或 `"tidy_and_collapse"` 就会直接执行。

## 配置

```lua
require("auto_group").setup{
  key = "shift+cmd+o",
  locale = "zh",
  shortcut_mode = nil,
  auto_group = true,
  auto_collapse = false,
  group_by = "git_root",
  home_label = "Home",
  root_label = "Root",
  cleanup_empty = true,
  rename_auto_sessions = true,
  label_default_tabs = true,
  ignore_sessions = { "pinned" },
  aliases = {
    ["my-very-long-project-folder"] = "my-project",
  },
}
```

## 测试

```bash
lua tests/test_auto_group.lua
rex do tests/test_auto_group.lua
```

## 许可

[MIT](LICENSE)。原作版权归 2026 yuyongyan29-dev。
