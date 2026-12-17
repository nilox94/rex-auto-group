# rex-tidy-sidebar

[![CI](https://github.com/yuyongyan29-dev/rex-tidy-sidebar/actions/workflows/ci.yml/badge.svg)](https://github.com/yuyongyan29-dev/rex-tidy-sidebar/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[English](README.md) | 简体中文

**给 [Rex](https://www.superlogical.com/rex) 终端打造的“一键整理侧边栏”插件。**

灵感来自浏览器的“一键整理标签页”。按一下快捷键，自动识别所有标签页所在的 Git 项目根目录或工作目录，把散落的标签页归类到对应的项目会话中、统一命名并排序，同时保持你当前正在看的标签页焦点不动——**绝不关闭任何正在运行的标签页或进程**。

```text
整理前                                  整理后（按 Shift + Cmd + O）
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

## 特性

- **零外部依赖**：单个纯 Lua 文件，直接运行在 Rex 内置脚本环境中。
- **自动识别 Git 项目根目录**：同一个仓库下不同子目录（如 `repo/frontend` 和 `repo/backend`）会自动归到同一个项目会话。
- **绝对安全不误关**：使用 `session.transfer_window` 无损迁移，终端里跑着的 Agent、服务、分屏和历史输出全部原样保留；只会在迁移完成后清理彻底为空（0 个标签页）的旧会话。
- **智能复用会话**：优先复用已有同名会话，或直接把包含该组标签页最多的旧会话就地重命名，减少无谓迁移。
- **整理前实时预览**：弹出菜单会直接展示整理结果预览，按 `Esc` 可随时取消。
- **支持中英文界面与灵活配置**：支持自定义快捷键、目录别名、忽略/固定会话、排序规则和默认整理模式。

## 快速安装

### 一键安装（macOS / Linux）

```bash
curl -fsSL https://raw.githubusercontent.com/yuyongyan29-dev/rex-tidy-sidebar/main/install.sh | bash
```

### 手动安装

1. 下载 `tidy_sidebar.lua` 到 Rex 配置目录：

```bash
curl -fsSL https://raw.githubusercontent.com/yuyongyan29-dev/rex-tidy-sidebar/main/tidy_sidebar.lua \
  -o ~/.config/rex/tidy_sidebar.lua
```

2. 在 `~/.config/rex/init.lua` 中加入（中文界面可加上 `locale = "zh"`）：

```lua
require("tidy_sidebar").setup{
  locale = "zh",
}
```

3. 重载 Rex 配置即可生效（无需重启 Rex）：

```bash
rex config reload
```

## 使用方式

- **快捷键**：在 Rex 中按 **`Shift + Cmd + O`**。
- **命令面板**：搜索 **`整理侧边栏会话`** 或 **`Tidy Sidebar`**。
- **菜单选项**：
  1. **按项目整理（保持全部展开）** *(默认)*：归类、重命名、排序，保持所有会话展开。
  2. **按项目整理并折叠其他会话**：归类排序后，自动收起非当前会话。
  3. **仅折叠其他会话**：不动现有分组，只折叠非当前会话。

## 完整配置项

所有选项均为可选：

```lua
require("tidy_sidebar").setup{
  key = "shift+cmd+o",          -- 快捷键（设为 false 可取消绑定）
  locale = "zh",                -- "en" | "zh" | "auto"（按系统语言自动判断）
  default_mode = "tidy_only",   -- "tidy_only"（保持展开）| "tidy_and_collapse"（折叠其他）
  sort = "count_desc",          -- "count_desc"（按标签页数降序）| "alpha"（按字母排序）
  group_by = "git_root",        -- "git_root"（按 Git 根目录）| "cwd"（按当前文件夹）
  home_label = "Home",          -- 家目录对应的会话名称
  cleanup_empty = true,         -- 迁移后是否清理彻底为空（0 标签页）的旧会话
  ignore_sessions = {           -- 不参与整理的会话名称（不会被移动、改名或清理）
    "pinned",
  },
  aliases = {                   -- 自定义目录路径或文件夹名对应的会话名
    ["my-very-long-project-folder"] = "my-project",
  },
}
```

## 运行测试

```bash
# 使用系统 Lua 5.1
lua5.1 tests/test_tidy_sidebar.lua

# 或直接使用 Rex 内置 Lua 运行（无需本机额外安装 Lua）
rex do tests/test_tidy_sidebar.lua
```

## 开源协议

[MIT](LICENSE)
