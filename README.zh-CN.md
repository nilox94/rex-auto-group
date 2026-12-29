# rex-autogroup

[English](README.md) | 简体中文

**让 [Rex](https://www.superlogical.com/rex) 的标签页留在各自项目的会话里。`cd` 进一个项目，标签页就会跟过去。**

<p align="center">
  <img src="https://raw.githubusercontent.com/nilox94/rex-autogroup/media/demo.gif" alt="名为 shell 的标签页起初在 scratch 会话里。输入 cd ~/acme-shop/web 后它移到 acme-shop 会话，输入 cd ~/notes-app 后移到 notes-app。" width="800">
</p>

<p align="center"><a href="https://raw.githubusercontent.com/nilox94/rex-autogroup/media/demo.mp4">观看 MP4 演示</a></p>

默认开启。装好就能继续工作。它不会关闭任何正在运行的标签页或分栏。

## 致谢，以及这个分支新增了什么

`rex-autogroup` 是 [rex-tidy-sidebar](https://github.com/yuyongyan29-dev/rex-tidy-sidebar) 的分支，原作者为 yuyongyan29-dev，它直接建立在原作的基础上：按项目归类、选择菜单、预览以及 `Shift+Cmd+O` 重新归类都来自原插件。感谢 yuyongyan29-dev。

这个分支增加了实时路径。除了快捷键，标签页在切换目录、打开或关闭时会自动重新归类。因为这一步无需人工操作，它还做了几个小的选择：

- 保持你排好的会话顺序。
- 只重命名 Rex 自动生成的会话名，例如 `quiet-meadow`。
- 实时移动之后，被移动的标签页保持选中。

## 要求

- Rex for Mac，已在 Rex 1.0.1 上测试。
- 在 Rex 设置 → 通用 中打开**远程控制**。没有远程控制时，归类仍然有效，只是被移动的标签页不会保持选中，日志里会有提示。

## 安装

### 用脚本

```sh
curl -fsSL https://raw.githubusercontent.com/nilox94/rex-autogroup/main/install.sh | sh
```

然后在 Rex 的命令面板中选择 Reload Config，或者执行 `rex config reload`。

脚本会把最新发布版本的检出放到 `~/.local/share/rex/autogroup`，把其中的 `lua/autogroup` 文件夹链接到 Rex 配置文件夹，并在 `init.lua` 末尾加一行。如果 `init.lua` 是符号链接，或者已经加载了 autogroup，脚本只会打印这一行，由你自己添加。之后它会执行 `rex config check`，检查失败就把这一行删掉。再运行一次即可更新。

要删除脚本添加的内容，并且只删除这些：

```sh
curl -fsSL https://raw.githubusercontent.com/nilox94/rex-autogroup/main/install.sh | sh -s -- --uninstall
```

### 手动安装

```sh
mkdir -p ~/.config/rex
git clone --single-branch https://github.com/nilox94/rex-autogroup ~/.local/share/rex/autogroup
ln -s ~/.local/share/rex/autogroup/lua/autogroup ~/.config/rex/autogroup
```

这样跟随的是 `main`。想用某个[发布版本](https://github.com/nilox94/rex-autogroup/releases)，在 `git clone` 中加上 `--branch` 和它的标签。

把下面这行加入 `~/.config/rex/init.lua`，然后重新加载配置：

```lua
require("autogroup").setup({})
```

要卸载，删除这个链接、检出目录和那一行即可。

### 用 Amber

在你的 [Amber](https://github.com/rawnly/amber) 配置中：

```lua
amber.setup({
  plugins = {
    { "nilox94/rex-autogroup", main = "autogroup", opts = {} },
  },
})
```

因为仓库名不是 `autogroup.rex`，所以需要写 `main`。Amber 没有卸载命令：删除这段配置，再执行 `amber clean`。

我用 `rex config check` 和 `path` 配置验证过插件能通过 Amber 加载。我没有从 GitHub 执行过 `amber install`，也没有试过 [rexd](https://github.com/tornikegomareli/rexd) 和 [rexpkg](https://github.com/bedirhangull/rexpkg)。目录结构按它们文档的要求设计。

无论怎么安装，插件管理器删除文件时并不会停止本插件启动的监听进程。它会在半分钟内发现并自行退出。

### 从 rex-tidy-sidebar 迁移

请先删除 `init.lua` 中的 `require("tidy_sidebar")`。两个插件都绑定了 `Shift+Cmd+O`。

## 工作方式

**实时归类**只移动发生变化的那个标签页。`cd` 之后，该标签页会移到以其项目命名的会话，必要时会创建这个会话，并保持选中。移动后变空的会话会被移除。

**快捷键**（`Shift+Cmd+O`）一次性重新归类每一个标签页，可能创建会话、重命名自动会话、删除空会话。想整理整个侧边栏时用它；单次 `cd` 由实时归类处理。

项目按 Git 根目录命名，所以 `repo/frontend` 和 `repo/backend` 都归到 `repo`。主目录里的标签页归到 `Home`。

如果没有设置 `shortcut_mode`，快捷键会打开选择菜单，第一项会预览将要执行的移动。把 `shortcut_mode` 设为 `"tidy_only"` 或 `"tidy_and_collapse"` 就会跳过菜单直接执行。

实时归类由一个小的后台进程完成，`setup()` 用 `rex do` 启动它。它的进程号保存在 `~/.local/state/rex/autogroup/watch.pid`。

## 配置

所有选项都可以省略。默认值如下：

| 选项 | 默认值 | 作用 |
|---|---|---|
| `autogroup` | `true` | 跟随目录变化以及标签页的新建和关闭。设为 `false` 关闭实时归类 |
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
require("autogroup").setup({
  shortcut_mode = "tidy_only",
  ignore_sessions = { "pinned" },
  aliases = {
    ["my-very-long-project-folder"] = "my-project",
  },
})
```

## 预览

```sh
rex do autogroup mode=preview
```

列出将要执行的移动、创建、重命名、标记和跳过的标签页，不会做任何修改。

## 出问题了？

- **标签页没有移动。** 检查监听进程是否在运行：`ps -p "$(cat ~/.local/state/rex/autogroup/watch.pid)"` 应该显示一个 `rex do --all …/autogroup/watcher.lua` 进程。如果没有，执行 `rex config reload`。日志用 `rex server logs` 查看，插件的日志行以 `autogroup:` 开头。
- **标签页移动了但没有选中。** 在 Rex 设置 → 通用 中打开远程控制。
- **停止实时归类。** 设置 `autogroup = false`，然后执行 `rex config reload`。

要报告问题，请[提交 issue](https://github.com/nilox94/rex-autogroup/issues/new?template=bug.yml)。表单会询问你的 Rex 版本和 `rex do autogroup mode=preview` 的输出。

## 限制

- 实时归类依赖 Rex 的 `terminal.pwd_changed` 事件。不上报当前目录的程序所在的标签页不会移动。
- 监听进程是用 `rex.exec.start` 启动的独立进程。Rex 仍处于测试阶段，它的更新可能会让本插件失效。
- 快捷键会重新归类所有标签页，包括你手动建立的会话。用 `ignore_sessions` 排除不想动的会话，并先用 `mode=preview` 查看。
- 在 macOS 上用 Rex 1.0.1 测试过。其他版本和平台没有测试。

## 开发

[mise](https://mise.jdx.dev) 会安装固定版本的工具（Lua 5.1，也就是 Rex 运行的版本，以及 StyLua、ShellCheck 和 shfmt），并运行任务：

```sh
mise install
mise run check   # CI 运行的内容：格式、语法、单元测试、安装脚本测试
mise run fmt     # 格式化源码
```

没有 mise 时，用 `lua tests/test_autogroup.lua` 和 `sh tests/install_test.sh` 运行测试。单元测试使用模拟的 Rex。安装脚本测试在临时主目录里，对本地的测试仓库和一个假的 `rex` 运行 `install.sh`。

要在 Rex 里调试插件，把检出目录中的 `lua/autogroup` 链接到 `~/.config/rex`，改完后执行 `rex config reload`。

演示视频录自真实的 Rex 应用，会话和目录都是虚构的。它放在 `media` 分支，这样克隆 `main` 不会带上它。`mise run demo` 需要 macOS、`swiftc`、ffmpeg 和 Python 3。运行前请先看 `scripts/record_demo.py` 的文档字符串，因为它会临时改写你的 Rex 配置。之后用 `mise run media` 发布。

每个版本的变化见[更新日志](CHANGELOG.md)。

## 许可

[MIT](LICENSE)。原作版权归 2026 yuyongyan29-dev。
