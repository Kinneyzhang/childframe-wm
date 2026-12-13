# childframe-wm 使用手册

这份手册写给日常使用它的人：先给你一张**一屏速查表**（全部核心功能、交互命令与鼠标操作），后面再分章节细讲每个模块的原理、按键绑定方式、配置项、批处理用法与排错。
`childframe-wm.el` 开头的 Commentary 是公开 Lisp 接口的权威清单。

---

## 速查总览（一屏看全）

### 功能与章节导航

- **窗格与命令**：[§1 核心概念](#1-这里的窗口是什么) · [§2 安装与启动](#2-装好并启动) · [§4 窗格内原生命令映射](#4-窗格里的键) · [§5 全部交互命令与自定义按键](#5-交互命令与自定义按键)
- **布局与拖拽**：[§6 布局与单窗格浮动](#6-布局) · [§8 鼠标拖动与改尺寸](#8-拖动)
- **标签与工作区**：[§7 窗格内多标签](#7-标签) · [§9 多工作区](#9-工作区) · [§10 顶部任务栏](#10-任务栏)
- **输入、会话与外观**：[§11 居中输入浮层与弹窗](#11-输入浮层) · [§12 会话保存与恢复](#12-会话) · [§13 全部配置项](#13-配置项) · [§14 主题色板](#14-颜色)
- **进阶与排错**：[§15 嵌页面/ETAF](#15-窗格里画页面) · [§16 批处理](#16-批处理与测试) · [§17 边界行为](#17-边界与失败) · [§18 常见问题排查](#18-排查)

### 全部核心命令速查（不写死全局快捷键，由用户自行绑定）

| 分类 | 窗格内原生命令映射（自动 `remap`） | 交互命令（`M-x` 或自行绑定） | 作用 |
| --- | --- | --- | --- |
| **开/关窗格** | `delete-window`（如 `C-x 0`） | `childframe-wm-open-file` / `open-buffer` / `open-current-buffer` / `close-focused` | 开文件 / 开 buffer / 当前 buffer 直接开窗格 / 关当前窗格 |
| **分屏** | `split-window-below` / `right` | `childframe-wm-split-below` / `split-right` | 向下 / 向右分出新窗格 |
| **聚焦与互换** | `other-window` / `windmove-*` | `childframe-wm-cycle` / `focus-left` `down` `up` `right`<br>`childframe-wm-swap-left` `down` `up` `right` / `swap-direction` | 轮转下一窗格 / 按方向聚焦或互换相邻平铺窗格 |
| **最大化/隐藏** | `delete-other-windows`（如 `C-x 1`） | `childframe-wm-toggle-maximize-focused` / `minimize-focused` / `restore-window` | 独占还原 / 最小化 / 恢复最小化窗格 |
| **回主窗口** | `other-frame`（如 `C-x 5 o`） | `childframe-wm-home` | 隐藏窗格回主 frame，再调放回 |
| **窗格内标签** | `tab-new` / `tab-next` / `tab-previous`<br>`tab-close` / `tab-close-other` | `childframe-wm-tab-open-file` / `tab-new-buffer` / `tab-close-focused`<br>`childframe-wm-tab-next-focused` / `tab-previous-focused`<br>`childframe-wm-tab-goto` | 在同一子 frame 内管理多个标签页；<br>`switch-to-buffer` / `find-file` 替换当前标签内容 |
| **布局与浮动** | — | `childframe-wm-toggle-layout` / `toggle-float`<br>`childframe-wm-arrange` / `balance` / `set-tile-gap` / `swap-master-focused` | 切换平铺与浮动 / 单窗格浮起或沉回 / 预设重排 / 均衡比例 / 改缝隙 / 送主位 |
| **微调几何** | — | `childframe-wm-nudge` | 方向键移动（浮动） / Shift+方向键调边界尺寸（支持连按） |
| **工作区** | — | `childframe-wm-switch-workspace-interactively` / `workspace-goto` / `new-workspace`<br>`childframe-wm-rename-current-workspace` / `delete-current-workspace`<br>`childframe-wm-move-focused-to-workspace` | 按名称或序号切换 / 新建 / 重命名 / 删除 / 移当前窗格去别的工作区 |
| **弹窗、撤销与会话** | `quit-window`（弹窗内按 `q`） | `childframe-wm-quit-popup-window` / `childframe-wm-undo` / `redo`<br>`childframe-wm-save-session` / `restore-session` | 关临时弹窗 / 撤销或重做布局与标签改动（最多 20 步） / 手动保存与恢复会话 |

### 鼠标操作速查

| 位置 | 动作 | 效果 |
| --- | --- | --- |
| **标题栏空白处 / 单标签块** | 按住拖动 / 右键单击 | 拖动到另一窗格半区拆分重排（浮动布局直接移动；`ESC`/`C-g` 取消）；右键弹出窗格菜单（新标签、分屏、浮起、移工作区、关闭） |
| **多标签窗格的标签块** | 左键单击 / 中键单击 / 右键单击 / 拖动 | 切换标签 / 关闭标签 / 弹出标签与窗格菜单 / 同栏排序、跨栏合并、拖到正文拆出新窗格 |
| **标签溢出 `+N`** | 左键单击 | 弹出当前窗格完整标签列表选择 |
| **窗格四边 / 左右内边距 / 四角 / 窗格间缝隙** | 按住拖动 | 调整相邻分屏缝隙与十字交叉点（`tiled`）或独立缩放（浮动窗格 / `floating`）；`ESC`/`C-g` 取消 |
| **顶部任务栏** `[工作区 +]   [窗格 (+N ▾)]   [⊞ Tiled ▾  Home]` | 左 / 中 / 右键 | 左键在松手触发：切换工作区、聚焦/最小化窗格、点布局主体切换平铺/浮动、点 `▾` 弹布局菜单、点 `Home` 收放窗格；中键关闭窗格 / 删除工作区 / 均衡比例；右键全部弹出专属管理菜单 |

---

## 1. 这里的「窗口」是什么

一个窗口是一块真的 child frame，里面显示一个普通缓冲区。好处就在这句话里：
`isearch`、补全、Dired、Magit、你自己的键绑定、主模式，全都跟在普通窗口里一样，
因为它们本来就在同一个缓冲区里。

```
控制器 controller ── 窗格 windows ── 窗格 pane ── frame ── 缓冲区
      │                 │                  └── 标签 tabs：缓冲区、标题、id
      │                 └── 矩形、工作区、状态（正常或最小化）、关闭策略
      └── 工作区、当前工作区、布局、叠放顺序、焦点历史
```

五个核心概念，后文通用：

| 词 | 意思 |
| --- | --- |
| 控制器 | 记着有哪些窗格、各自在哪的那份记录 |
| 窗格 | 一块 child frame，里面恰好一个 Emacs 窗口 |
| 标签 | 窗格里显示的一个缓冲区；一个窗格可以有多个标签，一次只显示一个 |
| 工作区 | 一组命名的窗格，只有当前工作区在屏幕上 |
| 布局 | 窗格的摆放方式：`tiled`（平铺，默认）与 `floating`（全局浮动）；平铺下也可单独浮起任意窗格 |

## 2. 装好并启动

通过 Emacs 30+ 内置 `package-vc-install` 安装，或直接克隆仓库后仅将根目录加入 `load-path`（入口文件会自动查找 `lisp/`）：

```elisp
;; 方式一：package-vc-install
(package-vc-install "https://github.com/Kinneyzhang/childframe-wm")

;; 方式二：手动克隆
(add-to-list 'load-path "~/src/childframe-wm")
(require 'childframe-wm)

(childframe-wm-mode 1)
```

只开这一个全局次模式即可启用全部功能：窗格标题栏与边框鼠标交互、按需顶部任务栏（由 `childframe-wm-dock-style` 控制）、特殊 `display-buffer` 弹窗路由（由 `childframe-wm-display-buffer-action` 控制）、无顶栏时的 mode line 布局指示，与退出自动保存会话（由 `childframe-wm-session-file` 控制）。不想要其中某项时，把对应变量设为 `nil` 即可。

然后开点东西：

```elisp
(childframe-wm-open-file "~/notes.org")   ; 也可 M-x childframe-wm-open-file
```

打开的窗格按布局摆放。新控制器默认用 `tiled`（平铺，默认按 `master` 主副栏排），所以
`M-x childframe-wm-open-buffer` 连开两个就是并排平铺，不是一个叠一个。
想要别的默认值：

```elisp
(setq childframe-wm-default-layout 'floating) ; 'tiled 或 'floating

(childframe-wm-create :layout 'floating)      ; 或者只让这一个控制器浮动
```

平铺下的默认重排预设由 `childframe-wm-tile-style` 决定：`master`（默认，主副栏）、
`grid`（网格）、`columns`（等宽多列）。随时可以执行 `M-x childframe-wm-arrange` 一键重排，
执行 `M-x childframe-wm-toggle-float` 单独浮起或沉回某个窗格，或点 mode line / 顶部任务栏切换布局。

也可以从 Lisp 里完全控制：

```elisp
(let* ((controller (childframe-wm-controller))
       (id (childframe-wm-open controller
                               :buffer (get-buffer "*scratch*")
                               :title "scratch"
                               :workspace 'main)))
  (childframe-wm-focus controller id)
  ;; 之后
  (childframe-wm-close controller id))
```

## 3. 第一分钟

先看顶部任务栏最右端的 `Tiled ▾`（或 `Floating ▾`；未开启任务栏时由 mode line 显示布局标签）。
点文字部分一键切换平铺/浮动，点 `▾` 或右键展开重排预设与单窗格浮动菜单。拖动整个窗格可以直接按住标题栏空白区（或单标签窗格的标签块）。

| 做什么 | 命令 / 窗格内原生键 | 结果 |
| --- | --- | --- |
| 开个文件 | `M-x childframe-wm-open-file` | 出现一个窗格，键盘跟过去 |
| 分屏 | 窗格内 `C-x 2` / `C-x 3` | 下面或右边多一个窗格 |
| 换窗格 | 窗格内 `C-x o` 或 `windmove-*` | 键盘跟着走 |
| 只看当前这个 | 窗格内 `C-x 1` | 其他窗格先藏起来，再按一次放回来 |
| 加标签 | 窗格内 `C-x t 2` | 同一个窗格里再开一个标签，显示同一个缓冲区 |
| 关窗格 | 窗格内 `C-x 0` | 窗格没了，缓冲区还在 |
| 回主窗口 | 窗格内 `C-x 5 o` 或 `M-x childframe-wm-home` | 收起窗格回到主 frame；再按一次把窗格放回来 |
| 撤销/重做 | `M-x childframe-wm-undo` / `redo` | 退回或重做上一步布局或标签改动 |

## 4. 窗格里的键

每个窗格的缓冲区上挂着一个 minor mode，用 `remap` 把本来给窗口用的命令改答窗格
操作。键本身没有被重绑，所以 `C-x C-f` 在窗格里照常能用：把 `C-x 2` 绑进一个
minor mode 的键图，会让 `C-x` 前缀里只剩一个 `2`。

| 你按 | 普通窗口里是什么 | 窗格里变成 |
| --- | --- | --- |
| `C-x 2` | 上下分屏 | 下面开新窗格 |
| `C-x 3` | 左右分屏 | 右边开新窗格 |
| `C-x 0` | 删掉这个窗口 | 关掉这个窗格 |
| `C-x 1` | 删掉别的窗口 | 藏起别的窗格（再按一次放回） |
| `C-x o` | 下一个窗口 | 下一个窗格 |
| `C-x 5 o` | 下一个 frame | 收起窗格回主 frame，再按一次回来 |
| `C-x t 2` | 主 frame 新标签页 | 这个窗格新标签 |
| `C-x t o` | 下一个标签页 | 这个窗格的下一个标签 |
| `C-x t 0` | 关这个标签页 | 关这个窗格的标签 |
| `C-x t 1` | 关掉别的标签页 | 关掉这个窗格的其它标签 |
| `M-x windmove-*` | 在窗口间移动 | 在窗格间移动 |

## 5. 交互命令与自定义按键

遵循 Emacs 按键规范，`childframe-wm-mode` **默认不写死任何全局键盘快捷键**。所有操作都是独立命令，你可以按自己的习惯选择两种绑定方式：

```elisp
;; 方式 A：只绑定你常用的独立命令
(keymap-global-set "s-o" #'childframe-wm-open-file)
(keymap-global-set "s-b" #'childframe-wm-open-buffer)
(keymap-global-set "s-n" #'childframe-wm-cycle)
(keymap-global-set "s-l" #'childframe-wm-toggle-layout)
(keymap-global-set "s-=" #'childframe-wm-balance)
(keymap-global-set "s-u" #'childframe-wm-undo)

;; 方式 B：将可选前缀键图 childframe-wm-command-map 绑到任意你喜欢的前缀键
(keymap-global-set "C-c w" childframe-wm-command-map)
```

下面各表同时列出命令名，以及该命令在可选键图 `childframe-wm-command-map` 中的子键（仅在你主动绑定该键图时生效）：

### 开关

| 命令 | 可选键图子键 | 作用 |
| --- | --- | --- |
| `childframe-wm-open-file` | `f` | 在新窗格里打开文件 |
| `childframe-wm-open-buffer` | `b` | 在新窗格里打开缓冲区 |
| `childframe-wm-open-current-buffer` | `.` | 免提示直接把当前 buffer 开进新窗格 |
| `childframe-wm-close-focused` | `c` | 关掉当前窗格 |
| `childframe-wm-minimize-focused` | `m` | 藏起来，记录留着 |
| `childframe-wm-restore-window` | `r` | 把藏起来的窗格放回来 |
| `childframe-wm-toggle-maximize-focused` | `M` | 让它铺满，或者把其他窗格还回来 |

### 移动键盘与互换

| 命令 | 可选键图子键 | 作用 |
| --- | --- | --- |
| `childframe-wm-cycle` | `n` | 下一个窗格，循环 |
| `childframe-wm-focus-left` / `down` / `up` / `right` | `h` `j` `k` `l` | 去那个方向上最近的窗格 |
| `childframe-wm-swap-direction` / `swap-left` / `down` / `up` / `right` | `p` | 把当前平铺窗格与相邻方向窗格互换位置 |
| `childframe-wm-home` | `o` | 收起窗格回主 frame；再调一次回来 |
| `childframe-wm-switch-workspace-interactively` | `w` | 按名字选工作区 |
| `childframe-wm-workspace-goto` | `W` | 按 1-based 序号直达对应工作区 |

### 分屏与几何

| 命令 | 可选键图子键 | 作用 |
| --- | --- | --- |
| `childframe-wm-split-below` | `s` | 往下分出新窗格 |
| `childframe-wm-split-right` | `v` | 往右分出新窗格 |
| `childframe-wm-nudge` | `<方向键>` / `S-<方向键>` | 按 `childframe-wm-nudge-step` 像素挪窗格（加 Shift 为缩放）；方向键会短暂保持连按 |
| `childframe-wm-swap-master-focused` | `x` | 送到平铺布局的主位 |

### 布局与间距

| 命令 | 可选键图子键 | 作用 |
| --- | --- | --- |
| `childframe-wm-toggle-layout` | `L` | 在 `tiled`（平铺）与 `floating`（浮动）之间切换 |
| `childframe-wm-toggle-float` | `F` | 让当前窗格单独浮起在平铺层之上，或沉回平铺树 |
| `childframe-wm-arrange` | `a` | 按 `master` / `grid` / `columns` 预设一键重排当前平铺窗格 |
| `childframe-wm-balance` | `=` | 一键均衡当前分割树比例 |
| `childframe-wm-set-tile-gap` | `g` | 问一个像素数，立刻改缝隙 |

### 标签

| 命令 | 可选键图子键 | 作用 |
| --- | --- | --- |
| `childframe-wm-tab-new-buffer` | `t` | 加标签并问要哪个缓冲区 |
| `childframe-wm-tab-open-file` | `e` | 直接在当前窗格新开一个文件标签 |
| `childframe-wm-tab-close-focused` | `T` | 关当前标签（如果是最后一个，窗格一起关） |
| `childframe-wm-tab-next-focused` | `]` | 下一个标签 |
| `childframe-wm-tab-previous-focused` | `[` | 上一个标签 |
| `childframe-wm-tab-goto` | `1` … `9` | 跳到第 N 个标签（通过数字键触发时免提示直达） |

### 工作区

| 命令 | 可选键图子键 | 作用 |
| --- | --- | --- |
| `childframe-wm-new-workspace` | `S` | 新建工作区并切过去 |
| `childframe-wm-rename-current-workspace` | `R` | 给当前工作区改名 |
| `childframe-wm-delete-current-workspace` | `D` | 删除当前工作区并将其窗格迁入保留工作区 |
| `childframe-wm-move-focused-to-workspace` | `V` | 把当前窗格移到别的工作区 |

### 历史与会话

| 命令 | 可选键图子键 | 作用 |
| --- | --- | --- |
| `childframe-wm-undo` | `u` | 退回上一步布局或标签改动 |
| `childframe-wm-redo` | `U` | 重做刚刚撤销的布局或标签改动 |
| `childframe-wm-save-session` / `restore-session` | — | 手动保存或恢复工作区与窗格会话 |

## 6. 布局

布局只有两种状态，外加「单窗格浮动」能力，心智清晰零负担：

| 显示 | 内部名字 | 窗格怎么摆 | 拖动标题栏 |
| --- | --- | --- | --- |
| `Tiled` | `tiled`（默认） | 统一由二叉分割树铺满整屏；新开窗格默认按 `childframe-wm-tile-style` 预设自动排齐，手切或拖缝后自动保留你的结构 | 拖到另一窗格半区拆分重排（单独浮起的窗格直接自由拖动） |
| `Floating` | `floating` | 每个窗格保留独立坐标与尺寸，允许自由叠放 | 移动被拖窗格，不分割 |

顶部任务栏右端默认显示 `Tiled ▾` / `Floating ▾`（开启任务栏时底部 mode line 自动避让不重复，关闭任务栏后由 mode line 接替显示）；可通过 `childframe-wm-layout-labels` 与 `childframe-wm-home-label` 改成中文或任意图标。

### 一键重排预设（`childframe-wm-arrange`）

`master` / `grid` / `columns` 不是独立的顶层模式，而是平铺下的一次性重排预设（同时记为新开窗格的默认排列风格）：

| 预设名 | 摆法 |
| --- | --- |
| `master`（默认） | 左边一列放 `childframe-wm-master-count` 个窗格，宽度占 `childframe-wm-master-size`，其余堆在右侧 |
| `grid` | 方正的网格 |
| `columns` | 等宽多列 |

重排后随时可继续用 `C-x 2` / `C-x 3` 切屏或拖缝微调（纵向分屏只均衡纵向，不挤窄已调好的横向列宽）；从 `tiled` 切到 `floating` 再切回时，原有的自定义分割树与比例都会保留；需要恢复均分时执行 `M-x childframe-wm-balance`。

```elisp
(setq childframe-wm-tile-style 'grid)
(setq childframe-wm-master-size 0.5)
```

### 单窗格浮动（`childframe-wm-toggle-float`）

在平铺工作区里，不必把整屏切去全局浮动，可以随时让任意单个窗格单独浮起（例如参考文档、日志或便签）：

- 执行 `M-x childframe-wm-toggle-float`（或在任务栏窗格胶囊右键选择「单独浮起窗格」），该窗格会带着 `◇` 标记与强调色边框浮在平铺层之上，其余平铺窗格自动补满空位。
- 浮起的窗格可自由拖动位置、任意拖四边/四角独立缩放，切换焦点到平铺窗格时仍保持在浮层之上。
- 再执行一次 `childframe-wm-toggle-float`、右键「沉回平铺布局」，或把它的标题栏拖到某个平铺窗格的半区，即可重新并回平铺树。

### 窗格之间的缝

窗格之间不留洞。每个窗格在自己的 frame 里画掉半个 `childframe-wm-tile-gap`，再留住
自己的 1 像素边线；一张铺满整个排列区的垫层 frame 用色板里最暗的那层铺在窗格下面。
所以缝里出现的永远是垫层，窗格背后的缓冲区写什么都透不出来。

```elisp
(childframe-wm-set-tile-gap 4)   ; 窗格之间和窗格到边缘的可见宽度
```

实测：4、8、16 三个取值下，横竖两个方向量到的缝分别是 4.0、8.0、16.0 点；
窗格背后放一份满是文字的缓冲区，缝里一个字都没露出来。改缝不动任何 frame 的尺寸，
所以立刻生效，窗格不用重开。

## 7. 标签

窗格的标题行直接就是标签条：每个标签一块，左侧与正文内边距对齐。

- 当前聚焦窗格的主标签使用实心主题强调色与高对比反白粗体字（并配合 1 px 强调色边框），其余未聚焦窗格保持中性素色与淡边框，同屏多个窗格一眼看清焦点在哪
- 已修改的文件缓冲区会在标签名后显示 `*` 标记；鼠标悬停 tooltip 显示完整文件路径、修改态与只读状态
- 每个标签独立记住自己的光标位置（`point`）与窗口首行（`window-start`），切回时自动还原
- 左键点标签块切换；中键点标签块关闭；右键点窗格标题栏任意位置直接弹出原生菜单（新开文件/buffer 标签、关闭当前/其他标签、向右/向下分屏、最小化、浮起/沉回、独显/最大化、设为主位、移工作区、关闭窗格）；缓冲区被 `kill-buffer` 杀死时对应标签自动清理（可见单标签窗格自动同步接替显示的缓冲区）
- 关掉最后一个标签，窗格一起关：一个什么都显示不了的窗格没有存在的理由

标签和窗格是两件事：`C-x t 2` 加标签（同一个缓冲区的第二个视图），`C-x 3` 加窗格。

`C-x b` 和 `C-x C-f` **替换当前标签的内容**，不新开标签：按 `C-x b` 想的是「这一格换个
文件看」，不是「再开一格」。标签的名字、任务栏上的按钮、标题条会一起跟着换过去。
新开标签的方式有：`M-x childframe-wm-tab-open-file`（直接开文件成新标签）、`M-x childframe-wm-tab-new-buffer`（选已有缓冲区新开标签）、`C-x t 2`（复制当前标签再换文件）、标题栏右键菜单，或把其他窗格的标签拖进标题栏。

一个标签最多占 20 列，也不超过这一行的三分之一：两个长文件名不可能把别的标签全挤掉，
放不下的折成 `+N`。被截断的文件名保留扩展名，`notes-from-the-meeting.md` 显示成
`notes-….md`，而不是看不出类型的 `notes-from-the-meet…`。

每个标签都是一个完整的窗格：切到第二个标签后，拖动标题栏、左右边界缩放、`C-x 2` 这些
键照常在它里面工作。同一个缓冲区同时显示在两个窗格里时，各自标题行存放在窗口独立的
`tab-line` 里，互不干扰。

## 8. 拖动

拖窗格：按住标题栏空白区（或单标签窗格的标签块本身），拖到另一个窗格的上半、下半、左半或右半区松手。
拖标签：多标签窗格里按住标签块本身，拖到另一个窗格的标题行就是插入，拖到内容区就是新开一块。

窗格里任何位置都能按，按到了什么由位置决定：边框/左右内边距上拖边界，标题栏空白区或单标签块拖整个窗格，多标签块上切换或拖动那个标签，正文里照常选文字。这与缓冲区内容无关，目录列表、只读缓冲区、只有一行的缓冲区都一样。

| 抓 | 放在 / 动作 | 结果 |
| --- | --- | --- |
| 标题栏空白区 / 单标签块 | 另一个窗格的某半区 | 那个窗格一分为二，整体重排（浮动布局下直接移动并贴边限制在工作区内） |
| 标题栏空白区 / 单标签块 | 空白 | 不生效，窗格回原位；拖动中按 `ESC`/`C-g` 亦可取消 |
| 窗格左/右边界、左右内边距、或窗格间竖向缝隙 | 拖动 | 移动这条竖边界（`ESC`/`C-g` 取消并还原） |
| 窗格上/下边界、或窗格间横向缝隙 | 拖动 | 移动这条横边界 |
| 窗格四个角 / 窗格间十字缝隙交叉点 | 拖动 | 同时移动横竖两条边界 |
| 多标签窗格的标签块 | 另一个窗格的标题行 | 插到那个位置，插入点标一根 `▏` |
| 多标签窗格的标签块 | 某个窗格的内容区（含自身正文） | 新开一个窗格装着该标签（浮动布局保持浮动，不强行切到分割树） |
| 多标签窗格的标签块 | 空白 | 新开一个窗格，装着这个标签 |

拖窗格时，半透明 frame 盖住将要占的那一半，左上角写着要放进去的东西叫什么。

一个窗格只有一个标签时，拖那个标签等于**拖整个窗格**：没有第二个标签可排序，用户手上
就是「把这格搬走」。窗格里有多个标签时，拖标签才是搬标签，落到别的内容区会开一个新窗格。

拖标签时的反馈有两种，按落点分：落在标题行上是一根插入标记 `▏`，因为标签有顺序，
落点必须精确到两个标签之间；落在内容区上是同一个半透明半区，因为那里问的是「哪一半」。
同一次拖动只出现其中一种，屏幕上不会同时有两种说法。

实测：把 `notes.md` 拖到右边窗格的右半区，右半区泛色、左上角写着 `notes.md`，
覆盖矩形与窗格右半区逐像素一致。

### 拖边界（resize）在各布局下的行为

拖动边界改的是布局，不是像素：命令会先问「这个布局在这条边上有东西可动吗」。

| 布局 / 窗格态 | 拖窗格之间的边界 | 拖窗格自己的外沿 |
| --- | --- | --- |
| `tiled`（平铺窗格） | 移动对应分割节点的比例（含外层祖先缝隙），两侧互换空间，整体始终铺满 | 不动（外沿属于整个排列区） |
| `floating` 或单窗格浮起 | 只改这一块的大小，其他窗格不受影响 | 同上 |

平铺的规则只有一条：**缝是两侧共有的，拖它等于两边换空间**。拖动时缝就跟着指针走，
所以松手时它停在你松手的地方，不会自己弹回去。所以拖完还是铺满，
不会出现空档，也不会压到邻居身上。外沿不属于任何一块，拖它不动，因为那会破坏整个
排列区。比例存在控制器里，不影响别的控制器，也不会改掉 `childframe-wm-master-size`
这个默认值。

键盘等价是 `childframe-wm-nudge`（Shift+方向键）或编程接口 `childframe-wm-resize-edge`：在平铺布局下改的是共享接缝，两侧互换空间；在浮动布局或单窗格浮起态下只改这一块，拖动中按 `ESC` / `C-g` 可随时取消还原。

## 9. 工作区

工作区是一组一起出现的窗格。切走时别的工作区的窗格只是藏起来，没有关，切回来连
「刚才哪个有键盘」都会恢复。

```elisp
(childframe-wm-create :name "*work*" :workspaces '(main docs chat))
(childframe-wm-switch-workspace controller 'docs)
```

用 `childframe-wm-new-workspace` 新建、`childframe-wm-rename-current-workspace` 改名、`childframe-wm-delete-current-workspace` 删除当前工作区（把里面的窗格迁移到保留的工作区；最后一个工作区不允许删除），`childframe-wm-move-focused-to-workspace` 把当前窗格挪进另一个工作区。每个工作区独立保存自己的分割树与 `C-x 1` 独占状态。

## 10. 任务栏

只要启用了 `childframe-wm-mode` 且 `childframe-wm-dock-style` 非 `nil`（默认 `'auto`），顶部任务栏即按需自动工作：在配置中提前启用时，若尚未打开任何窗格，不会强开 `tab-bar-mode` 也不会占顶部空行；打开第一个窗格时自动亮出（最小化或停在 `Home` 时保持可见），关闭最后一个窗格后自动收起并恢复原本的 `tab-bar` 状态。把 `childframe-wm-dock-style` 设为 `nil` 可彻底关闭顶栏，改由底部 mode line 显示可点击布局指示：

- **独立三段式顶栏（`auto` 默认，且未启用原生 `tab-bar-mode` 也无自定义 `tab-bar-format` 组件时）**：自动接管整条顶栏并隐藏冗余的左侧单标签，自然分布为左（工作区）、中（居中窗格列表）、右（布局与主窗控制）：

```text
  1:main  2:docs  +          README.md  notes.org  [ *scratch* ]  ◇ *Help*          ⊞ Tiled ▾   Home
```

- **原生标签共存模式**：当你已启用 `tab-bar-mode`、`tab-bar-format` 含自定义组件（如 `tab-bar-format-global` 时钟）、打开了多个原生标签页，或将 `childframe-wm-dock-style` 设为 `'coexist` 时，完整保留原有原生 `tab-bar` 组件，并在右侧按「工作区容器 › 窗格 │ 工具栏控制」层级紧凑排列（`1:main ▾  ›  窗格  │  ⊞ Tiled ▾  Home`），避免与左侧原生 tab-bar 出现两个 `+`。

三类元素的视觉语法彻底隔离：当前工作区用**高饱和实心主题强调色徽章**（`1:main`）无底线；聚焦窗格是整栏**唯一中性灰卡片底 + 底部强调横线**的元素；布局与主窗按钮采用**透明无实底 + 1 px 细描边与图标**（`⊞ Tiled ▾` / `◇ Floating ▾`），不抢焦点、一眼可区分。

所有左键操作统一在 `mouse-1` 松手触发（防子 frame 焦点回抢，轻微手抖触发 `drag-mouse-1` 仍稳定生效），右键全面接管弹出上下文菜单：

| 区域 | 显示样式 | 左键 | 中键 | 右键菜单 |
| --- | --- | --- | --- | --- |
| **工作区（独立模式）** | 当前区为编号实心强调色徽章（`1:main`），其余透明柔字 | 切换工作区（若已在当前区且在主窗态则恢复窗格） | 删除工作区（窗格自动迁移） | 重命名、新建、删除、直达该区下任意窗格 |
| **工作区选择器（共存模式）** | 实心强调色下拉徽章（`1:main ▾`），右侧以 `›` 连接窗格 | 打开工作区菜单（切换、新建、重命名、删除、恢复窗格） | 切换到下一个工作区 | 同左键 |
| **新建 `+`（独立模式）** | 透明 `+` | 提示输入名称新建（回车用默认名） | — | 同左键 |
| **窗格胶囊** | 聚焦态中性卡片+强调底线；打开未聚焦为清晰正体+浅色细底线；最小化为无底线暗色斜体；浮起带 `◇ `；多标签带 `·N` | 未聚焦/最小化 → 聚焦恢复（同步退出独显/主窗态）；已聚焦 → 最小化收起 | 关闭窗格 | 新开文件/buffer 标签、关标签/关其他标签、向右/向下分屏、聚焦/最小化、单独浮起/沉回、独显/恢复（浮动窗格为最大化/还原）、设为主窗格、移到其他工作区、关闭 |
| **溢出 `+N ▾`** | 窗口变窄时显示细框下拉按钮 | 弹出被折叠窗格菜单一键恢复/聚焦 | — | 同左键 |
| **布局按钮** | 透明底 1 px 细描边 Split Button `⊞ Tiled ▾`（`floating` 为强调色细框 `◇ Floating ▾`） | 点文字切换平铺/浮动；点 `▾` 弹布局与重排菜单 | 一键均衡比例 | 切换平铺/浮动、排成主副/网格/多列、均衡比例、当前窗格浮起/沉回、撤销布局、重做布局 |
| **主窗 `Home`** | 透明幽灵文字（仅在挂起窗格回到主窗口时高亮细框） | 收起当前区全部窗格回到主 Emacs，再点完整恢复 | — | 收放窗格、在新窗格打开 buffer/文件 |

开启顶部任务栏（`childframe-wm-dock-style` 非 `nil`）时，底部 mode line 的布局指示自动隐藏，避免与顶栏右端的 `⊞ Tiled ▾` 重复；设为 `nil` 时底部 mode line 指示自动接替显示。有窗格显示时，父 frame 底部 mode line 实时代理当前聚焦窗格的 `mode-line-format`（回到 `Home` 或关闭最后一个窗格后自动恢复父窗口原本的 mode line），让底部保持单行真实状态栏，回显区保持干净。若希望顶栏按钮显示中文（或自定义图标），配置两项即可：

```elisp
(setq childframe-wm-layout-labels '((tiled . "平铺") (floating . "浮动"))
      childframe-wm-home-label "主窗")
```

## 11. 输入浮层

窗格平时复用主窗口底部的 echo area 显示普通消息（`message`、ElDoc、保存提示等），
不会在后台常驻任何可见的输入框。在窗格内触发交互式输入（`M-x`、`C-x b`、
`swiper`、`completing-read` 等），或从顶部任务栏（`+` 新建工作区、右键重命名/删除、
打开文件/缓冲区）与标签溢出 `+N` 发起提示时，都会居中弹出共享输入浮层；命令完成或按 `C-g`
取消后立刻真正隐藏（`make-frame-invisible`）并将焦点交回原处。如果此时已有 minibuffer
正在等待输入，再次点击顶栏按钮会自动聚焦现有提示而不会触发重入报错。

```elisp
(setq childframe-wm-input-style 'popup)  ; `popup'（默认居中浮层）或 `parent'（主窗口底部）
(setq childframe-wm-input-lines 10)      ; 最小候选行数
```

如果你已经使用 `vertico-posframe` / `ivy-posframe` 或更习惯主窗口底部 minibuffer，
只需把 `childframe-wm-input-style` 设为 `'parent` 即可立即生效，无需重建窗格。

### 特殊缓冲区弹窗（`childframe-wm-display-buffer-action`）

在窗格里按 `C-h f` / `M-x grep` / `M-x compile` 时，Emacs 默认的 `display-buffer`
可能会把 `*Help*` 等缓冲区开到被垫层遮住的主窗口，或试图在单窗口窗格里分屏后被合并掉。
`childframe-wm-mode` 默认自动接管匹配 `childframe-wm-display-buffer-regexp` 的缓冲区：

```elisp
(setq childframe-wm-display-buffer-action 'floating) ; 'floating（默认临时浮窗）/'tab/'split/nil
```

默认 `'floating` 会在居中浮窗里显示 `*Help*`、`*Completions*`、`*grep*`、`*compilation*`、`*Warnings*` 等缓冲区，
不打乱当前平铺布局，也不会写入持久化会话；按 `q`（`quit-window` 自动 remap 到
`childframe-wm-quit-popup-window`）即可直接关掉弹窗并返回原窗格。设为 `nil` 可彻底关闭接管。

## 12. 会话

启用 `childframe-wm-mode` 且 `childframe-wm-session-file` 非 `nil` 时，默认控制器在退出 Emacs 时自动保存会话（若退出时已无窗格，则自动删除旧会话文件避免下次恢复过时布局）。把 `childframe-wm-session-file` 设为 `nil` 可禁用退出自动保存，也可随时手动 `M-x childframe-wm-save-session`：

```elisp
(childframe-wm-restore-session)            ; 默认文件、默认控制器
(childframe-wm-save-session)               ; 立刻保存默认控制器（支持 M-x 交互调用）
(childframe-wm-restore-session file other) ; 指定文件和控制器
```

会话里有：工作区列表、当前工作区、布局、默认重排预设（`tile-style`）、当前焦点、各工作区
分割树与锁定状态，以及每个窗格的浮动标记（`:floating`）、标签、当前标签、每标签光标/滚动位置、所属工作区和矩形。
恢复时先把当前开着的窗格关掉：会话是你离开时的那个样子，不是在现有窗格旁边再摆一份。
若在 `childframe-wm-home` 回到主窗口状态下保存会话，挂起的窗格仍以可见状态记录，恢复后不会永久最小化。
旧会话中记录的 `tile` 或 `tree` 布局会在恢复时自动升级为 `tiled`。

有文件的标签在文件仍存在时从文件回来；没有文件的缓冲区或已被删除的文件会被安全跳过并自动修剪分割树，不会破坏其余窗格。

保存的格式是 `:version 2`。版本 1 的文件没有树也没有标签，恢复出来只有尺寸。

## 13. 配置项

| 变量 | 默认 | 作用 |
| --- | --- | --- |
| `childframe-wm-default-layout` | `tiled` | 新建控制器的默认布局：`tiled` 或 `floating` |
| `childframe-wm-tile-style` | `master` | `tiled` 布局与 `childframe-wm-arrange` 的默认预设：`master`、`grid`、`columns` |
| `childframe-wm-master-count` | 1 | 主列里放几个窗格 |
| `childframe-wm-master-size` | 0.6 | 主列占的宽度比例 |
| `childframe-wm-tile-gap` | 8 | 两个窗格之间、窗格到 frame 边缘的可见像素（经 Customize 修改即时重排） |
| `childframe-wm-pane-padding` | 10 | 每个窗格内部左右留白像素（通过 fringe 实现，不受 `margin-mode` 影响） |
| `childframe-wm-nudge-step` | 10 | 方向键一次挪多少像素 |
| `childframe-wm-show-title-bar` | `t` | 窗格顶部的 `tab-line` 标签条开关（设为 `nil` 隐藏标题行） |
| `childframe-wm-dock-style` | `auto` | 顶部任务栏集成模式：`auto`（自动判断）、`standalone`（三段式）、`coexist`（始终右侧共存）或 `nil`（禁用顶栏） |
| `childframe-wm-layout-labels` | `((tiled . "Tiled") (floating . "Floating"))` | 任务栏和 mode line 显示的布局名称 |
| `childframe-wm-home-label` | `"Home"` | 任务栏右端回主窗口按钮的显示文本 |
| `childframe-wm-input-style` | `popup` | 窗格内交互输入位置：`popup`（居中浮层）或 `parent`（主窗口底部） |
| `childframe-wm-input-lines` | 10 | 浮层的最小候选行数（若启用 `ivy-mode` 自动取与 `ivy-height` 的较大值） |
| `childframe-wm-display-buffer-action` | `floating` | `childframe-wm-mode` 接管特殊缓冲区的方式：`floating`、`tab`、`split` 或 `nil`（禁用） |
| `childframe-wm-display-buffer-regexp` | `*Help*` / `*grep*` 等正则 | 特殊缓冲区路由匹配的缓冲区名正则 |
| `childframe-wm-session-file` | `~/.emacs.d/childframe-wm-session.el` | 退出自动保存路径，设为 `nil` 禁用自动保存 |
| `childframe-wm-default-controller` | nil | 没有窗格拿到键盘时，交互命令默认使用的控制器 |
| `childframe-wm-command-map` | 可选（默认未绑定） | 可选前缀键图，用户可按需绑到任意前缀键 |
| `childframe-wm-mode-map` | — | `childframe-wm-mode` 的键图（只含窗格/顶栏鼠标交互与回主窗口映射，不含默认快捷键） |

`childframe-wm-show-title-bar` 决定窗格顶部原生 `tab-line` 标签条的显隐，通过 Customize 修改会立刻刷新已打开窗格。

若想把可选前缀键图绑到某个前缀键（例如 `C-c w`）：

```elisp
(keymap-global-set "C-c w" childframe-wm-command-map)
```

## 14. 颜色

窗格身体、边线、标题条、标签块、窗格之间的桌面、任务栏、输入浮层，全都读同一份
色板；色板从当前 frame 自己的主题推出来，所以亮色主题和暗色主题都能看。

| 角色 | 是什么 |
| --- | --- |
| `:ink` | 正文色，主题自己的前景色 |
| `:surface` | 窗格身体 |
| `:canvas` | 窗格底下的桌面，比窗格暗 |
| `:bar` | 标题条，夹在两者之间 |
| `:line` | 1 像素边线 |
| `:ink-muted` | 非当前标签的字，在标题条上仍有 4.5:1 |
| `:chips` | 按亮暗主题调校过的候选强调色组，供外部调用与焦点色回退使用 |
| `:accent` | 焦点色，主题的链接色读得清时就用它 |

色板由构造保证并由测试锁住：正文（`:ink`）对窗格（`:surface`）至少满足 WCAG AA（4.5:1），
边线（`:line`）对窗格保持可见区分度（≥ 1.10:1），聚焦窗格的 `:accent` 标签块自动选用黑白中高对比反白字，未聚焦标签保持中性素色并维持 ≥ 4.5:1 对比度。

```elisp
(let ((palette (childframe-wm-palette)))
  (plist-get palette :accent))  ; "#3548cf"
```

`childframe-wm-palette` 读当前 frame 的主题，传一个 frame 就读那个 frame 的。换主题时所有窗格、标题条、边框、任务栏和桌面都会自动重画。

## 15. 窗格里画页面

窗格就是一块显示缓冲区的 frame，所以往缓冲区里画东西的包都能直接出现在窗格里，
不需要窗口管理器配合。以 ETAF 为例：

```elisp
;; 照常把缓冲区开进窗格
(etaf-mount that-buffer (lambda () (etaf-view ...)))
```

窗格从来不知道自己显示的是什么缓冲区，所以拖拽、标签、分屏、拖放、工作区、会话
在渲染出来的页面上和在纯文本上一样工作。

## 16. 批处理与测试

除绘图之外都能在没有显示器的环境里跑。用 `(childframe-wm-create :presenter 'null)`
建出来的控制器只记记录和几何，不碰 frame，测试套件就是这么跑的：

```elisp
(let* ((controller (childframe-wm-create :presenter 'null :workspaces '(main)))
       (one (childframe-wm-open controller :buffer (get-buffer "*scratch*") :title "one"))
       (two (childframe-wm-split controller one 'right)))
  (childframe-wm-arrange 'grid controller)
  (mapcar (lambda (pane) (cons (plist-get pane :title) (plist-get pane :rect)))
          (childframe-wm-windows controller)))
```

## 17. 边界与失败

| 情况 | 会发生什么 |
| --- | --- |
| 没有图形显示，又用 `frames` presenter | `childframe-wm-error "this display cannot show child frames"`；批处理用 `null` |
| 某条命令在窗格自己的 frame 里分屏 | 命令结束后窗格并回一个窗口 |
| 窗格的标题行 | 画在窗格窗口原生的 `tab-line` 里，字号锁定为父窗口默认字体，滚动零开销且不侵入正文 |
| `C-x 1` | 藏起当前工作区的其他窗格，不关 |
| 关掉最后一个标签 | 窗格一起关 |
| 恢复会话 | 替换现开的窗格，不是叠加 |
| 缝宽设成 0 | 窗格贴在一起，1 像素边线仍然分得开 |
| 边上按 `M-x windmove-*` | 报 `user-error "No pane to the right"`（或同类的），而不是乱跳 |
| 给了不存在的窗格 id | `childframe-wm-error`，带 `"unknown window"` 和那个 id |

## 18. 排查

| 症状 | 多半是 | 怎么办 |
| --- | --- | --- |
| 报 `Wrong type argument: cfwm--window, nil` | 把别的控制器的窗格 id 传进来了 | 控制器和 id 一起传 |
| 窗格还是上一套主题的颜色 | 换主题时钩子没跑到 | 开关一次主题就会重画；否则重开这个窗格 |
| 一个窗格里出现两行标题 | 某条命令绕过重映射在子 frame 内部拆了窗 | 单窗口合并守卫挂在 `window-configuration-change-hook` 上自动执行，确认窗格正常处于运行态即可 |
| 手动重载后残留旧窗格 frame | 旧 frame 在新控制器里没有对应记录 | 无记录的 frame 不会重绘标题并会自动退场；通过 `delete-frame` 外部关闭的子 frame 也会由 `delete-frame-functions` 自动清理记录 |
| 提示出现在主 frame | `childframe-wm-input-style` 设为了 `parent`，或启用了 `vertico-posframe` 等外部浮层 | 如需内置居中浮层，将 `childframe-wm-input-style` 设为 `'popup`（即时生效，无需重开窗格） |
| 缝里露出文字 | 垫层 frame 被删了（reload 会重置它） | 任何一次重排都会重建；`M-x childframe-wm-set-tile-gap` 也能触发 |
| `childframe-wm-set-tile-gap` 不接受这个值 | 缝宽必须是整数像素 | 给整数 |

## 19. 代码在哪

整个包采用四层无环依赖分层，底层完全脱离 GUI，可在 `--batch` 下以 `null` presenter 独立运行：

| 层级 | 文件 | 职责 |
| --- | --- | --- |
| 第 0 层（纯数据与算法） | `lisp/childframe-wm-record.el` | 核心结构（`tab` / `window` / `controller`）、校验、纯查询、frame 像素几何原语 |
| 第 0 层（纯数据与算法） | `lisp/childframe-wm-tree.el` | 纯二叉分割树、重排预设、同轴均衡与索引序列化 |
| 第 0 层（纯数据与算法） | `lisp/childframe-wm-theme.el` | WCAG 对比度色板推导、十六进制混色与顶层 frame 色板缓存 |
| 第 1 层（无头领域核心） | `lisp/childframe-wm-present.el` | presenter 反转边界（`frames` 真子窗口 vs `null` 批处理记录器）与 UI 通知原语 |
| 第 1 层（无头领域核心） | `lisp/childframe-wm-core.el` | 控制器、工作区、窗格、标签、平铺/浮动布局与边界缩放核心引擎 |
| 第 1 层（无头领域核心） | `lisp/childframe-wm-undo.el` | 按控制器维护的布局快照捕获、撤销与重做还原 |
| 第 1 层（无头领域核心） | `lisp/childframe-wm-session.el` | 会话序列化、磁盘持久化与旧布局迁移 |
| 第 1 层（无头领域核心） | `lisp/childframe-wm-commands.el` | 交互命令、方向聚焦与互换、回主窗口、独显、微调与弹窗关闭 |
| 第 2 层（原生界面与交互） | `lisp/childframe-wm-title.el` | 原生 `tab-line` 标题/标签条排版、聚焦配色、扩展名保留截断与坐标命中 |
| 第 2 层（原生界面与交互） | `lisp/childframe-wm-minibuffer.el` | 复用式居中 `minibuffer-only` 输入浮层生命周期 |
| 第 2 层（原生界面与交互） | `lisp/childframe-wm-drag.el` | 鼠标拖放分屏、浮窗拖动、标签拖拽分离、标题栏右键菜单、边框与垫层缝隙缩放 |
| 第 2 层（原生界面与交互） | `lisp/childframe-wm-surface.el` | 真子窗口 presenter、背景垫层、窗格 minor mode 重映射与生命周期钩子 |
| 第 2 层（原生界面与交互） | `lisp/childframe-wm-dock.el` | 按需自适应三段式顶部任务栏与原生右键上下文菜单 |
| 第 3 层（公共入口） | `childframe-wm.el` | Public API 清单、`lisp/` 自动寻路、`display-buffer` 弹窗路由、mode-line 指示、单一全局 `childframe-wm-mode` 与可选键图 |

为什么是这样设计的、背后量过什么，都在 `docs/architecture.zh-CN.md` 里。

## 许可

GPL-3.0-or-later。
