# childframe-wm

[English](README.md) | 简体中文

[![CI](https://github.com/Kinneyzhang/childframe-wm/actions/workflows/ci.yml/badge.svg)](https://github.com/Kinneyzhang/childframe-wm/actions/workflows/ci.yml)
[![Repository structure](https://github.com/Kinneyzhang/childframe-wm/actions/workflows/structure.yml/badge.svg)](https://github.com/Kinneyzhang/childframe-wm/actions/workflows/structure.yml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/License-GPLv3%2B-blue.svg)](LICENSE)
[![Emacs 30.1+](https://img.shields.io/badge/Emacs-30.1%2B-7F5AB6.svg)](https://www.gnu.org/software/emacs/)

基于原生 child frame 的 Emacs 窗口管理器，提供统一的「平铺 / 浮动」两态布局与单窗格浮动、窗格内多标签、多工作区、三段式顶部任务栏、居中命令浮层与临时弹窗管理。

每个窗格都是真实的 child frame，里面显示普通 Emacs buffer，因此 `isearch`、补全、各 major mode 与你原有的键位都能原生工作。窗格记录、叠放顺序、焦点历史、工作区、标签与几何状态统一由 controller 维护，frame 只是呈现层。

```text
  1:main   2:docs   +        Makefile   *scratch*   ◇ CHANGELOG.md        ⊞ Tiled ▾   Home
  ┌───────────────────────────────┐  ┌───────────────────────────────────────────────────┐
  │  Makefile                     │  │  README.md   *scratch*                            │
  ├───────────────────────────────┤  ├───────────────────────────────────────────────────┤
  │  all: check                   │  │  ┌───────────────────────────────┐                │
  │  check: structure-check ...   │  │  │ ◇ CHANGELOG.md                │ ← 单窗格浮起    │
  │                               │  │  ├───────────────────────────────┤                │
  │  ← 平铺分割树（8 px 缝隙）     │  │  │ ## [0.3.0] - 2026-12-13       │                │
  └───────────────────────────────┘  └──┴───────────────────────────────┴────────────────┘
```

## 核心特性

- **真 buffer 显示**：每个窗格直接承载真实 buffer，内置 10 px fringe 内边距，不受 `window-margins` 影响。
- **单一总开关**：只开一个 `(childframe-wm-mode 1)` 即可统管窗格鼠标交互、按需顶部任务栏（`childframe-wm-dock-style`）、特殊 `display-buffer` 弹窗路由（`childframe-wm-display-buffer-action`）与退出会话自动保存（`childframe-wm-session-file`），不需要某项时把对应选项设为 `nil` 即可。
- **两态极简布局，全能不缩水**：对外只有 `tiled`（默认平铺）与 `floating`（全局浮动）两种布局。平铺底层统一走二叉分割树，新开窗格默认按 `master` / `grid` / `columns` 预设自动排齐，手切分屏、方向互换（`childframe-wm-swap-*`）或拖缝直接生效不跳模式；随时用 `childframe-wm-arrange` 一键重排，并支持任意单个窗格浮起或沉回平铺（`childframe-wm-toggle-float`）。
- **克制聚焦层级与窗格原生多标签**：基于 `tab-line` 零滚动开销渲染，支持未保存 `*` 标记、单窗格浮动 `◇` 标记、完整路径 tooltip、每标签独立光标/滚动记忆、溢出 `+N` 选择器、拖拽排序与拖出拆窗格，且右键点击任意窗格标题栏即可弹出完整操作菜单。当前聚焦窗格使用主题强调色主标签与 1 px 强调色边框，其余未聚焦窗格保持中性素色，视线一眼锁定当前焦点。
- **直接鼠标交互**：平铺窗格拖标题栏拆分重排，浮动窗格拖标题栏自由移动；标题栏右键直达新标签、分屏、浮起、移工作区与关闭；拖四边、左右内边距、四角或窗格间 8 px 缝隙（含十字交叉点）调整尺寸；拖动中按 `ESC` / `C-g` 取消还原。
- **按需显隐的三段式顶部任务栏与多工作区**：未打开任何窗格时完全隐身（不强开 `tab-bar-mode`、不留顶部空行），打开第一个窗格自动亮出，关闭最后一个窗格自动收起并还原原本 `tab-bar` 状态。三类元素采用严格隔离的视觉语法，左区为编号实心强调色工作区徽章（`1:main`）与 `+`，中区为唯一带中性卡片底与强调底线的聚焦窗格（打开态正体细底线，最小化暗色斜体无底线，窄窗自动收成 `+N ▾`），右区为透明底 1 px 细描边布局 Split Button（`⊞ Tiled ▾` / `◇ Floating ▾`）与幽灵 `Home`。已有原生 `tab-bar` 或自定义顶栏组件时自动退居右侧共存为 `1:main ▾ › 窗格 │ ⊞ Tiled ▾ Home`（可通过 `childframe-wm-dock-style` 显式指定或设为 `nil` 关闭）。默认界面统一英文，支持通过 `childframe-wm-layout-labels` 与 `childframe-wm-home-label` 定制；底部父 frame mode line 实时代理聚焦窗格，回显区保持干净。
- **居中输入浮层与弹窗接管**：内置居中 minibuffer 浮层（`childframe-wm-input-style`），窗格内交互命令与顶栏/溢出提示均自动居中弹出并带防重入保护；内置 `display-buffer` 路由（`childframe-wm-display-buffer-action`）将 `*Help*`、`*grep*`、`*compilation*`、`*Completions*` 等特殊缓冲区显示为临时浮窗而不打乱平铺，按 `q` 关闭。
- **不写死全局按键**：默认不占用任何 `C-c <字母>` 等用户保留键位；全部功能均以交互命令（`childframe-wm-*`）暴露，由用户按个人习惯自由绑定（同时提供默认未绑定的可选前缀键图 `childframe-wm-command-map`）。在窗格内部通过 `[remap ...]` 自动适配 Emacs 标准窗口与标签命令。
- **撤销/重做与会话持久化**：支持最多 20 步布局/标签撤销与重做（`childframe-wm-undo` / `childframe-wm-redo`）、多顶层 frame 独立 `Home` 状态，退出 Emacs 时自动保存并可完整恢复会话（零窗格退出自动清理旧会话文件）。

## 环境要求

- **Emacs 30.1** 及以上（零外部 Lisp 与二进制依赖）。
- 图形界面（macOS、Windows、Linux X11/PGTK）或 Emacs 31 终端 `tty-child-frames` 即可使用 `frames` presenter。
- 批处理与测试环境可通过 `null` presenter 无界面运行。

## 安装与配置

### 方式一：Emacs 30+ 内置 `package-vc-install`

```elisp
(package-vc-install "https://github.com/Kinneyzhang/childframe-wm")
```

### 方式二：`use-package` + `:vc`（推荐）

`childframe-wm-mode` **默认不绑定任何全局键盘快捷键**。你可以把需要的命令直接绑到顺手的键位，也可以按需把可选前缀键图 `childframe-wm-command-map` 绑到任意前缀键：

```elisp
(use-package childframe-wm
  :vc (:url "https://github.com/Kinneyzhang/childframe-wm"
       :rev :newest)
  :bind
  ;; 方案 A：按需把单个命令绑到自己顺手的键位
  (("s-o" . childframe-wm-open-file)
   ("s-b" . childframe-wm-open-buffer)
   ("s-n" . childframe-wm-cycle)
   ("s-l" . childframe-wm-toggle-layout)
   ("s-=" . childframe-wm-balance)
   ("s-u" . childframe-wm-undo))
  :config
  ;; 方案 B：若习惯前缀键，可自行把可选键图绑到任意前缀
  ;; (keymap-global-set "C-c w" childframe-wm-command-map)
  (childframe-wm-mode 1)
  ;; 可选：把顶栏标签自定义为中文或图标
  ;; (setq childframe-wm-layout-labels '((tiled . "平铺") (floating . "浮动"))
  ;;       childframe-wm-home-label "主窗")
  )
```

### 方式三：`straight.el`

```elisp
(straight-use-package
 '(childframe-wm :type git :host github :repo "Kinneyzhang/childframe-wm"))
```

### 方式四：手动克隆安装

```sh
git clone https://github.com/Kinneyzhang/childframe-wm.git ~/src/childframe-wm
```

```elisp
(add-to-list 'load-path "~/src/childframe-wm")
(require 'childframe-wm)
(childframe-wm-mode 1)
```

只需将仓库根目录加入 `load-path` 即可（入口文件已内置兼容 `.eln` 原生编译的 `lisp/` 自动查找逻辑）。

## 顶部任务栏与鼠标速查

| 位置 | 左键 / 拖动 | 中键 | 右键菜单 |
| --- | --- | --- | --- |
| **工作区胶囊**（左上） | 切换工作区（主窗态点当前区直接恢复） | 删除工作区（窗格自动迁移） | 重命名、新建、删除、直达该区窗格 |
| **新建 `+`**（左上） | 居中弹窗输入名称新建工作区 | — | 同左键 |
| **窗格胶囊**（中） | 聚焦/恢复（已聚焦再点则最小化收起） | 关闭窗格 | 新开标签（文件/buffer）、关标签、向右/向下分屏、最小化、浮起/沉回、独显或最大化、设为主位、移工作区、关闭 |
| **溢出 `+N ▾`**（中） | 下拉选择折叠窗格 | — | 同左键 |
| **布局 `⊞ Tiled ▾`**（右上） | 点文字切换平铺/浮动；点 `▾` 展开布局与重排菜单 | 均衡分割比例 | 切换布局、主副/网格/多列重排、均衡、浮起/沉回、撤销、重做 |
| **主窗 `Home`**（右上） | 收起当前区全部窗格回主窗口（再点恢复） | — | 收放窗格、在新窗格打开 buffer/文件 |
| **窗格标题栏 / 标签块** | 拖空白条或单标签块分屏/移动；拖多标签块排序/合并/拆出 | 关闭标签 | 完整窗格菜单：新开标签（文件/buffer）、关标签/关其他标签、向右/向下分屏、最小化、浮起/沉回、独显/最大化、设为主位、移工作区、关闭 |
| **四边 / 左右内边距 / 8 px 缝隙** | 拖边沿、四角或十字交叉点缩放（`ESC`/`C-g` 取消还原） | — | — |

## 常用命令

所有功能均可通过 `M-x` 调用，或由用户自行绑定快捷键：

| 分类 | 命令 | 说明 |
| --- | --- | --- |
| **窗格开关** | `childframe-wm-open-file` / `childframe-wm-open-buffer` | 在新窗格中打开文件或 buffer |
| | `childframe-wm-open-current-buffer` | 免提示直接把当前 buffer 开成新窗格 |
| | `childframe-wm-close-focused` | 关闭当前窗格 |
| | `childframe-wm-minimize-focused` / `childframe-wm-restore-window` | 最小化当前窗格 / 恢复已最小化窗格 |
| | `childframe-wm-toggle-maximize-focused` | 当前窗格独占最大化 / 还原 |
| | `childframe-wm-home` | 暂存当前工作区窗格回到主 frame（再调恢复） |
| **焦点与互换** | `childframe-wm-cycle` | 循环切换到下一个可见窗格 |
| | `childframe-wm-focus-left` / `down` / `up` / `right` | 按方向聚焦相邻窗格 |
| | `childframe-wm-swap-left` / `down` / `up` / `right` / `swap-direction` | 按方向互换当前平铺窗格与相邻窗格 |
| **布局几何** | `childframe-wm-split-below` / `childframe-wm-split-right` | 向下 / 向右分出新窗格 |
| | `childframe-wm-toggle-layout` | 在 `tiled`（平铺）与 `floating`（浮动）之间切换 |
| | `childframe-wm-toggle-float` | 让当前窗格单独浮起或沉回平铺树 |
| | `childframe-wm-arrange` | 一键按 `master` / `grid` / `columns` 预设重排平铺窗格 |
| | `childframe-wm-balance` | 一键均衡当前分割树比例 |
| | `childframe-wm-set-tile-gap` | 设置窗格间距（像素） |
| | `childframe-wm-swap-master-focused` | 将当前窗格换到 `master` 主位 |
| | `childframe-wm-nudge` | 方向键微调位置 / Shift+方向键调尺寸（支持连按） |
| **窗格标签** | `childframe-wm-tab-open-file` / `childframe-wm-tab-new-buffer` / `childframe-wm-tab-new` | 在当前窗格新开文件标签 / 选 buffer / 复制标签 |
| | `childframe-wm-tab-close-focused` / `childframe-wm-tab-close-others-focused` | 关闭当前标签 / 关闭其他标签 |
| | `childframe-wm-tab-next-focused` / `childframe-wm-tab-previous-focused` | 切换下 / 上一个标签 |
| | `childframe-wm-tab-goto` | 按序号直达第 N 个标签 |
| **工作区** | `childframe-wm-switch-workspace-interactively` / `childframe-wm-workspace-goto` | 按名称或 1-based 序号切换工作区 |
| | `childframe-wm-new-workspace` / `childframe-wm-rename-current-workspace` | 新建 / 重命名当前工作区 |
| | `childframe-wm-delete-current-workspace` | 删除当前工作区并迁移其窗格 |
| | `childframe-wm-move-focused-to-workspace` | 将当前窗格移动到其他工作区 |
| **历史会话** | `childframe-wm-undo` / `childframe-wm-redo` | 撤销 / 重做上一次布局或标签改动 |
| | `childframe-wm-save-session` / `childframe-wm-restore-session` | 保存 / 恢复工作区与窗格会话 |

在窗格内部，Emacs 原生窗口与标签命令（`split-window-below`、`split-window-right`、`delete-window`、`delete-other-windows`、`other-window`、`other-frame`、`windmove-*`、`tab-new`、`tab-next`、`tab-previous`、`tab-close`、`tab-close-other`，以及弹窗中的 `quit-window`）通过 `[remap ...]` 自动作用于窗格与标签，无论你把它们绑定在什么按键上都能沿用原有肌肉记忆。

## 文档索引

- [docs/manual.zh-CN.md](docs/manual.zh-CN.md)：中文完整手册（概念、全部命令、按键自定义、布局、标签、任务栏、输入浮层、弹窗、会话、配置项与排错）。
- [docs/manual.md](docs/manual.md)：英文完整手册。
- [docs/architecture.zh-CN.md](docs/architecture.zh-CN.md)：架构设计与实测记录。
- [CHANGELOG.md](CHANGELOG.md)：版本变更记录。
- [childframe-wm.el](childframe-wm.el) 开头的 `Commentary` 是公开 API 的权威清单。

## 开发、贡献与发布流程

### 本地验证

```sh
make setup-hooks  # 安装仓库 pre-commit 与 commit-msg 钩子
make check        # 结构策略检查（policy 12）、零警告字节编译、101 个 ERT 用例、公开 API 核对
make compile      # 字节编译（警告即错误）
make test         # 仅运行 ERT 验收测试（走 headless null presenter）
```

### 贡献规范

1. 提交信息遵守 [Conventional Commits](https://www.conventionalcommits.org/)（`type(scope): summary`，标题不超过 72 字符），正文说明改动原因并附带 `Validation:` 实测记录，由 [scripts/check-commit-message.py](scripts/check-commit-message.py) 校验。
2. 公开接口变更须同步更新 [childframe-wm.el](childframe-wm.el) 的 `Commentary` 并在 [tests/acceptance.json](tests/acceptance.json) 登记对应的公开 API 验收用例。
3. 提交 PR 前本地运行 `make check`，GitHub Actions 会自动执行 [CI](.github/workflows/ci.yml) 与 [Repository structure](.github/workflows/structure.yml)。

### 正式发布流程

发布遵循 [语义化版本（SemVer）](https://semver.org/)：

1. 更新 [childframe-wm.el](childframe-wm.el) 中的 `;; Version:`，并在 [CHANGELOG.md](CHANGELOG.md) 中整理对应版本发布说明。
2. 本地执行 `make check` 确认零错误零警告。
3. 提交版本更新并推送 `main`，再打上与 `Version` 一致的标签（如 `vX.Y.Z`）并推送。
4. [Release 工作流](.github/workflows/release.yml) 会自动校验标签与 `Version` 一致性、运行 `make check`、打包发布归档与 `SHA256SUMS.txt` 并生成 GitHub Release。

## 许可

采用 [GNU General Public License v3.0 or later](LICENSE)（`GPL-3.0-or-later`）开源许可。
