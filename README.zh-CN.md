# childframe-wm

给 Emacs 加窗格。每个窗格是一个真的 child frame，里面装的是普通 buffer，所以 isearch、
补全、各种 major mode 和你自己的按键都照常在窗格里用，不需要为窗格改任何东西。
窗格记录、叠放顺序、焦点历史、工作区、标签和几何都由一个 controller 管，frame 只是它
画出来的样子。

```
  ┌──────────────────────────────────────────────┐
  │  notes.org  todo.org                         │  ← 原生 tab-line 标签条，支持点击切换与拖拽
  ├──────────────────────────────────────────────┤
  │ * [X] 任务栏（窗格 │ ⌂ 工作区 + │ 布局）       │
  │   - [X] 平铺、分割树与浮动三种布局            │
  │   - [X] 会话、多工作区与撤销                  │
  └──────────────────────────────────────────────┘
```

## 有什么

- **真 buffer**：窗格里是 buffer 本身，不是把一段文字画成图片；左右内置 10px fringe 内边距，不受 `margin-mode` 影响。
- **三种布局**：`tile` 自动平铺（`master`、`grid`、`columns` 三种样式）、`tree` 分割树
  （按你的分屏与拖放保留形状）、`floating` 自由浮动。mode line 和任务栏最右端均以两字胶囊（`平铺` / `分割` / `浮动`）标出当前布局，点一下即可循环切换；拖动行为随当前布局而变。
- **任务栏**：tab-bar 右端从左到右依次放 `[当前工作区的窗格]` │ `[⌂ 工作区列表 +]` │ `[平铺/分割/浮动]`；点工作区切换并同步更新左侧窗格，点窗格聚焦或恢复最小化，中键可直接关闭。
- **标签页**：窗格顶部一行就是标签条——新建、切换、中键关闭、文件未保存 `*` 标记、每标签独立记忆光标/滚动位置、同窗格拖拽重排、跨窗格拖入标签条或拖到内容区/空白处拆出新窗格；溢出折叠为可点击的 `+N`，当前标签始终可见。
- **多工作区**：窗格归属工作区，支持新建、重命名、删除与跨区移动，每个工作区独立保存各自的布局树与独占状态，切换时自动显隐。
- **弹窗接管**：可选启用 `childframe-wm-display-buffer-mode`，让窗格内触发的 `*Help*`、`*grep*`、`*compilation*`、`*Completions*` 等特殊缓冲区以临时浮窗（或标签/分屏）弹出而不打乱平铺，按 `q` 关闭。
- **撤销与会话**：每种布局都支持 `C-c w u` 撤销；默认 controller 在退出 Emacs 时把工作区、
  布局、分割树与多标签存盘，下次可完整恢复。
- **窗格不占 mode line**：窗格按 window 级别隐藏自身 mode line，不污染原 buffer（主窗口
  同时打开同一 buffer 时 mode line、键位与显示完全不受影响），当前窗格的状态栏在回显区提示。
- **保留 Emacs 原生键位**：在窗格内通过 `remap` 接管 `C-x 2`、`C-x 3`、`C-x 0`、`C-x 1`、
  `C-x o`、`C-x 5 o` 与 `C-x t` 标签命令，无需重学键位，且 `C-x` 其余前缀照常可用。

## 需要什么

需要 Emacs 30.1 以上。要画出真实 child frame，需要图形界面（macOS、Windows、Linux
X11/PGTK 均可）；Emacs 31 在终端里也可通过 `tty-child-frames` 绘制。其余逻辑部分
在批处理里用 `null` presenter 即可运行。

## 怎么装

```elisp
(add-to-list 'load-path "~/src/childframe-wm")
(add-to-list 'load-path "~/src/childframe-wm/lisp")
(require 'childframe-wm)
(childframe-wm-mode 1)                ; C-c w 前缀与 mode line 布局指示
(childframe-wm-dock-mode 1)           ; tab-bar 上的任务栏
(childframe-wm-display-buffer-mode 1) ; 可选：接管 *Help*/*grep* 等弹窗缓冲区
```

`childframe-wm-dock-mode` 会顺手把 tab-bar 打开；如果 tab-bar 是它打开的，关掉任务栏时
也会一并关回，你自己开着的不动。

## 先用起来

| 按键 | 作用 |
| --- | --- |
| `C-c w f` | 在新窗格里打开文件 |
| `C-c w b` | 在新窗格里打开 buffer |
| `C-c w n` | 切到下一个窗格（窗格内 `C-x o` 相同） |
| `C-c w c` | 关掉当前窗格（窗格内 `C-x 0` 相同） |
| `C-c w m` / `r` | 最小化当前窗格，或把最小化的窗格叫回来 |
| `C-c w h` `j` `k` `l` | 按方向聚焦相邻窗格 |
| `C-c w s` / `v` | 向下/向右分出新窗格（窗格内 `C-x 2` / `C-x 3`） |
| `C-c w M` | 最大化当前窗格，再按一次还原（窗格内 `C-x 1`） |
| `C-c w L` / `y` / `=` | 循环布局（`tree` → `tile` → `floating`）、切换平铺样式、均衡窗格比例 |
| `C-c w g` | 调整窗格间距（像素） |
| `C-c w x` | 把当前窗格送到 `master` 主位 |
| `C-c w u` | 撤销上一次布局或标签改动 |
| `C-c w o` | 隐藏窗格回到主窗口，再按一次恢复（窗格内 `C-x 5 o`） |
| `C-c w t` / `T` / `]` / `[` / `1`…`9` | 新建、关闭、切换或直达第 N 个标签 |
| `C-c w w` / `S` / `R` / `D` / `V` | 切换、新建、重命名、删除工作区，或把窗格移去别的工作区 |
| `C-c w <方向键>` / `S-<方向键>` | 按像素微调位置或边界尺寸 |

按住标题栏空白处（或单标签窗格的标签块）可拖动整个窗格，多标签窗格按住标签块可切换或拖拽移动标签，按住四边/左右内边距/四角或直接按住窗格之间的可见缝隙（含十字交叉点）均可拖动边界调整尺寸，拖动中按 `ESC` / `C-g` 可取消还原。

## 文档

- [docs/manual.zh-CN.md](docs/manual.zh-CN.md)：中文完整手册（含一屏快捷键/鼠标速查表、每个命令、布局、标签、任务栏、输入浮层、会话、配置项与排错）。
- [docs/manual.md](docs/manual.md)：英文手册。
- [docs/architecture.zh-CN.md](docs/architecture.zh-CN.md)：架构设计与实测记录。
- `childframe-wm.el` 的 Commentary 是公开接口的唯一清单，函数和变量的签名以它为准。

## 开发

```sh
make check     # 仓库结构检查、零警告字节编译、83 个 ERT 用例、公开接口签名核对
make compile   # 字节编译，警告即错误
make test      # 只跑 ERT 用例
```

用例走 `null` presenter，不碰任何 frame。

## 许可

GPL-3.0-or-later。
