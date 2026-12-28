# rex-auto-group

[English](README.md) | 简体中文

**让 [Rex](https://www.superlogical.com/rex) 的标签页留在各自项目的会话里。`cd` 进一个项目，标签页就会跟过去。**

<p align="center">
  <img src="docs/demo.gif" alt="名为 shell 的标签页起初在 scratch 会话里。输入 cd ~/acme-shop/web 后它移到 acme-shop 会话，输入 cd ~/notes-app 后移到 notes-app。" width="800">
</p>

<p align="center"><a href="docs/demo.mp4">观看 MP4 演示</a></p>

默认开启。装好就能继续工作。它不会关闭任何正在运行的标签页或分栏。

## 致谢，以及这个分支新增了什么

`rex-auto-group` 是 [rex-tidy-sidebar](https://github.com/yuyongyan29-dev/rex-tidy-sidebar) 的分支，原作者为 yuyongyan29-dev，它直接建立在原作的基础上：按项目归类、选择菜单、预览以及 `Shift+Cmd+O` 重新归类都来自原插件。感谢 yuyongyan29-dev。

这个分支增加了实时路径。除了快捷键，标签页在切换目录、打开或关闭时会自动重新归类。因为这一步无需人工操作，它还做了几个小的选择：

- 保持你排好的会话顺序。
- 只重命名 Rex 自动生成的会话名，例如 `quiet-meadow`。
- 实时移动之后，被移动的标签页保持选中。

## 要求

- Rex，并在 Rex 设置 → 通用 中打开**远程控制**。
- 没有远程控制时，归类仍然有效，只是被移动的标签页不会保持选中，日志里会有提示。

## 安装

```bash
curl -fsSL https://raw.githubusercontent.com/nilox94/rex-auto-group/main/install.sh | bash
```

或者把 `auto_group.lua` 和 `auto_group/` 目录复制到 `~/.config/rex/`，然后在 `~/.config/rex/init.lua` 中加入：

```lua
require("auto_group").setup{}
```

执行 `rex config reload` 使其生效。安装脚本会替你重新加载。

### 从 rex-tidy-sidebar 迁移

请先删除 `init.lua` 中的 `require("tidy_sidebar")`。两个插件都绑定了 `Shift+Cmd+O`。

### 卸载

删除 `auto_group.lua`、`auto_group/` 目录，以及 `~/.config/rex/init.lua` 中的 `require("auto_group")`，然后执行 `rex config reload`。

## 工作方式

**实时归类**只移动发生变化的那个标签页。`cd` 之后，该标签页会移到以其项目命名的会话，必要时会创建这个会话，并保持选中。移动后变空的会话会被移除。

**快捷键**（`Shift+Cmd+O`）一次性重新归类每一个标签页，可能创建会话、重命名自动会话、删除空会话。想整理整个侧边栏时用它；单次 `cd` 由实时归类处理。

项目按 Git 根目录命名，所以 `repo/frontend` 和 `repo/backend` 都归到 `repo`。主目录里的标签页归到 `Home`。

如果没有设置 `shortcut_mode`，快捷键会打开选择菜单，第一项会预览将要执行的移动。把 `shortcut_mode` 设为 `"tidy_only"` 或 `"tidy_and_collapse"` 就会跳过菜单直接执行。

## 配置

所有选项都可以省略。默认值如下：

| 选项 | 默认值 | 作用 |
|---|---|---|
| `auto_group` | `true` | 跟随目录变化以及标签页的新建和关闭。设为 `false` 关闭实时归类 |
| `auto_collapse` | `false` | 实时移动之后收起其他会话 |
| `group_by` | `"git_root"` | `"git_root"` 或 `"cwd"` |
| `cleanup_empty` | `true` | 删除没有标签页的会话 |
| `rename_auto_sessions` | `true` | 只重命名 Rex 自动生成的会话名 |
| `label_default_tabs` | `false` | 快捷键会把默认标签页名（`Window 42ad5b05`）改成组名 |
| `shortcut_mode` | `nil` | `nil` 打开选择菜单；或 `"tidy_only"`、`"tidy_and_collapse"`、`"collapse_only"` |
| `key` | `"shift+cmd+o"` | 快捷键。`false` 或 `""` 表示禁用 |
| `home_label` / `root_label` | `"Home"` / `"Root"` | 主目录和 `/` 对应的组名 |
| `locale` | `"auto"` | `"en"`、`"zh"` 或 `"auto"`（跟随 `LANG`） |
| `ignore_sessions` | `{}` | 不处理的会话名 |
| `aliases` | `{}` | 按路径或文件夹名重命名分组 |

示例：

```lua
require("auto_group").setup{
  shortcut_mode = "tidy_only",
  ignore_sessions = { "pinned" },
  aliases = {
    ["my-very-long-project-folder"] = "my-project",
  },
}
```

## 预览

```bash
rex do -e 'print(rex.json.encode(rex.invoke("auto_group", { mode = "preview" })))'
```

列出将要执行的移动、创建、重命名、标记和跳过的标签页，不会做任何修改。

## 故障排查

- **标签页没有移动。** 实时监听是一个后台进程。检查 `~/.config/rex/auto_group.watch.pid` 是否存在，对应进程是否在运行。日志通过 Rex 输出，执行 `rex server logs` 并查找以 `auto_group:` 开头的行。
- **标签页移动了但没有选中。** 在 Rex 设置 → 通用 中打开远程控制。
- **停止实时归类。** 设置 `auto_group = false`，然后执行 `rex config reload`。

## 开发

```bash
lua tests/test_auto_group.lua
rex do tests/test_auto_group.lua
```

演示视频录自真实的 Rex 应用，会话和目录都是虚构的。需要 macOS、`swiftc`、ffmpeg，以及 `pip install -r scripts/requirements.txt`。运行前请先看 `scripts/record_demo.py` 的文档字符串，因为它会临时改写你的 Rex 配置。

```bash
python3 scripts/record_demo.py
```

## 许可

[MIT](LICENSE)。原作版权归 2026 yuyongyan29-dev。
