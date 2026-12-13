# childframe-wm 架构

本文档描述 `childframe-wm` 的模块分层、依赖方向、核心数据模型与原生 child frame 渲染机制。

## 1. 核心模型

`childframe-wm` 用 Emacs 原生 child frame 承载独立窗格，每个窗格内部只保留一个 Emacs window，显示普通 buffer，所有 major mode、补全与键盘命令照常运行。

逻辑层级分四层：

```text
controller（绑定一个顶层父 frame）
  └── workspace（独立分割树与独显状态）
        └── pane（一个 child frame，或平铺入树，或单独浮起）
              └── tab（持有 buffer 与各自独立的 point / window-start）
```

窗格没有独立标题字段，标题始终等于当前活动标签的名称，避免标题与 buffer 脱节。

## 2. 模块分层与无环依赖图

包结构分为四层，所有内部实现文件位于 `lisp/`，依赖严格向下，没有任何下层模块反向依赖入口文件 [childframe-wm.el](../childframe-wm.el)：

```text
Layer 3  Entry Facade
         childframe-wm.el
           ├─ Public API 清单与 lisp/ 自动寻路
           ├─ display-buffer 弹窗路由与 mode-line 布局指示
           └─ childframe-wm-command-map / 单一全局 childframe-wm-mode
               │
Layer 2  Native UI & Interaction
         ├─ childframe-wm-dock.el        (按需自适应三段式顶部任务栏与原生右键菜单，经 minibuffer 安全发起提示)
         ├─ childframe-wm-surface.el     (child-frame presenter、背景垫层、pane minor mode、钩子生命周期)
         ├─ childframe-wm-drag.el        (鼠标拖放分屏、浮窗移动、标签拖拽分离、标题栏右键菜单、边框/垫层缝隙缩放)
         ├─ childframe-wm-minibuffer.el  (复用式居中 minibuffer-only 浮层与防重入提示调度器)
         └─ childframe-wm-title.el       (原生 tab-line 标题/标签条排版、克制聚焦配色、扩展名截断与命中测试)
               │
Layer 1  Headless Domain Core (零 GUI 假定，支持 null presenter 批处理测试)
         ├─ childframe-wm-commands.el    (交互命令、方向聚焦与互换、回主窗口、独显、微调、关闭弹窗)
         ├─ childframe-wm-session.el     (会话版本 2 序列化、磁盘存取、旧布局迁移)
         ├─ childframe-wm-undo.el        (每控制器 20 步全状态快照、撤销与重做还原)
         ├─ childframe-wm-core.el        (控制器/工作区/窗格/标签生命周期、平铺几何与边界缩放引擎)
         └─ childframe-wm-present.el     (唯一反转边界：frames 真子窗口 vs null 记录器)
               │
Layer 0  Pure Data, Geometry & Colour (仅依赖 cl-lib / color)
         ├─ childframe-wm-theme.el       (WCAG 对比度色板推导、混色与每顶层 frame 缓存)
         ├─ childframe-wm-tree.el        (纯二叉分割树、重排预设、同轴均衡与索引映射)
         └─ childframe-wm-record.el      (tab/window/controller 结构定义、校验、纯查询、像素框几何原语)
```

关键边界约束：

- **唯一控制反转点**：只有 [childframe-wm-present.el](../lisp/childframe-wm-present.el) 向 [childframe-wm-surface.el](../lisp/childframe-wm-surface.el) 声明 7 个 presenter 动词（`open` / `close` / `hide` / `show` / `raise` / `move` / `resize`）和 4 个界面通知钩子。领域核心可在 `--batch` 下用 `null` presenter 跑完全部业务逻辑测试。
- **单一色板缓存**：[childframe-wm-theme.el](../lisp/childframe-wm-theme.el) 集中管理每顶层 frame 的色板缓存（`cfwm-theme-cached-palette`），标题条、拖拽预览、任务栏、输入浮层与边框统一读取同一真源，切换主题时调用 `cfwm-theme-clear-cache` 一次性失效。
- **按需挂钩**：[childframe-wm-surface.el](../lisp/childframe-wm-surface.el) 在加载包时不安装全局窗口钩子，打开首个 child frame 时通过 `cfwm-surface--start-tracking` 注册，最后一个窗格关闭时通过 `cfwm-surface--stop-tracking` 卸载。

## 3. 统一两态布局与单窗格浮动

顶层布局只有两种状态，记录在控制器的 `:layout` 字段：

| 布局 | 行为 |
| --- | --- |
| `tiled`（默认） | 非浮动窗格全部由 [childframe-wm-tree.el](../lisp/childframe-wm-tree.el) 的二叉分割树计算矩形，所有窗格无缝隙错位且支持任意边沿与十字交叉点拖拽缩放。 |
| `floating` | 所有窗格自由定位与缩放，保留各自矩形。 |

### 重排预设与手动树锁

- `childframe-wm-arrange`（`master` / `grid` / `columns`）是一次性构树动作，按预设重建当前工作区的分割树并清除 `tree-locked` 标记；此后新增或关闭窗格继续按该预设排布。
- 一旦用户执行手动分屏（`childframe-wm-split`）、拖放重排（`childframe-wm-tree-drop`）或拖拽边界缩放（`cfwm--resize-to`），`tree-locked` 置为 `t`，后续操作严格保持用户手工树形；新增窗格追加在末尾并只沿同轴均衡（`cfwm-tree--balance-axis`），不会挤窄正交列宽。
- `childframe-wm-swap` 与 `childframe-wm-swap-direction` 同时兼容未锁定预设（交换排序序）与手动锁定树（原地置换叶子节点）；`childframe-wm-balance` 按同轴跨度（`axis-span`）将当前分割树比例均分。

### 单窗格浮动

在 `tiled` 模式下，单个窗格可通过 `childframe-wm-toggle-float`、`childframe-wm-set-floating` 或 `(childframe-wm-open ... :floating t)` 浮起至平铺层之上：

- 底层从当前分割树摘除该节点并立刻重排剩余平铺窗格；
- 该 child frame 设置 `z-group` 为 `above`、标题前显示 `◇`、边框混入主题强调色；
- 拖动其标题栏直接平移，拖回任意平铺窗格半区或再次切换浮动即可沉回平铺树。

## 4. 窗格外观与交互机制

### 原生 `tab-line` 标题条

窗格顶部一行复用窗口原生的 `tab-line-format` window parameter 与预转义的 `cfwm-tab-line-str` frame 参数，不往 buffer 写入任何 overlay 或文本属性：

- 字体与高度锁定到父 frame 的 `default` face，不受 Markdown/Org 标题字号或 `text-scale-mode` 影响；
- 滚动零钩子开销；
- 同一 buffer 同时显示在多个窗格时各自渲染独立标签条；
- [childframe-wm-title.el](../lisp/childframe-wm-title.el) 的 `cfwm-title--layout` 同时驱动绘制与坐标命中，文件名超长时保留扩展名截断，溢出标签折叠为可点击的 `+N` 选择器，修改过的已保存文件显示 `*` 标记。聚焦窗格主标签用主题 `:accent` 强调色块与反白粗体字（并配合 1 px 强调色边框），未聚焦窗格保持中性素色与 `:line` 细边框；标题栏右键直连 `cfwm-dock--pane-menu`。

### 单窗口守卫与命令重映射

每个窗格只允许持有一个 Emacs window：

- `cfwm-surface--pane-mode` 在窗格 buffer 上通过 `[remap ...]` 菜单项过滤器（`cfwm-surface--pane-key-filter`）把 `split-window-below/right`、`delete-window`、`delete-other-windows`、`other-window`、`other-frame`、`windmove-*` 与 `tab-*` 翻译为对应窗格操作；同一 buffer 在主 frame 中显示时过滤器返回 `nil`，原生窗口命令不受影响。
- `window-configuration-change-hook` 上的 `cfwm-surface--keep-single-window` 在任何绕过重映射的内部拆窗发生后立即合并回单窗口。
- `kill-buffer-hook` 自动清理被杀 buffer 对应的标签：多标签窗格切换到存活标签，隐藏/批处理窗格在最后一个标签消失时关闭，可见 GUI 窗格在单标签 buffer 被杀后即时同步 Emacs 替换进去的新 buffer。
- `delete-frame-functions` 上的 `cfwm-surface--prune` 直接识别传入的待删 child frame（对自身关闭加 `cfwm-closing` 标记避免递归），外部删除 child frame 时即时清理记录并在最后一个窗格消失后卸载钩子。

### 缝隙垫层与边框缩放

平铺窗格间默认的 8 px 缝隙由两层组成：每块窗格 1 px 边框，加上铺在窗格下方、覆盖可用区的无焦点垫层 child frame（`cfwm-role = mat`），彻底遮挡父 frame 正文。

- 点击垫层缝隙或十字交叉点由 `cfwm-drag--mat-press` 定位最近内部接缝并直接进入 `cfwm-drag--resize-loop`；
- 拖动过程全部映射为绝对目标坐标调用 `cfwm--resize-to`，丢采样不累积误差；按 `ESC` 或 `C-g` 自动回滚撤销快照。

### 居中输入浮层与 `display-buffer` 路由

- [childframe-wm-minibuffer.el](../lisp/childframe-wm-minibuffer.el) 复用单个 `minibuffer-only` child frame，并提供统一的防重入调度原语 `cfwm-input-run-prompt` / `cfwm-input-schedule-prompt`。普通 echo 消息留在父 frame 底部；在窗格中触发交互提示，或通过顶部任务栏（`+`、重命名/删除工作区、打开文件/缓冲区）与标签溢出 `+N` 触发提示且 `childframe-wm-input-style` 为 `popup` 时，自动在屏幕中上部弹出浮层，结束或 `C-g` 后立即隐藏并归还焦点。若已有 minibuffer 处于活动态，重复点击会聚焦现有提示而绝不触发定时器重入报错。
- `childframe-wm-mode` 根据 `childframe-wm-display-buffer-action`（默认 `'floating`，设为 `nil` 禁用）将在窗格中触发的 `*Help*`、`*grep*`、`*compilation*`、`*Completions*` 等特殊缓冲区路由为居中临时浮窗（`:popup t`），按 `q`（重映射 `quit-window`）关闭并恢复原焦点。
- 顶部任务栏启用（`childframe-wm-dock-style` 非 `nil`）时，底部 mode line 的布局指示自动隐藏，避免与顶栏右端的 `⊞ Tiled ▾` 按钮重复显示；设为 `nil` 后自动恢复。
- [childframe-wm-surface.el](../lisp/childframe-wm-surface.el) 通过父 frame 底部窗口的 `'mode-line-format` window parameter（`cfwm-surface--parent-mode-line`）实时代理当前聚焦窗格的真实 `mode-line-format`（多底窗场景下仅最左可用底窗渲染，其余底窗留白，回到 `Home` 或关闭最后一个窗格后彻底移除参数恢复父窗口自身 mode line）；`cfwm-surface--refresh-parent-mode-line` 在命令后比对轻量状态戳并定向刷新父底窗，焦点切换不再往回显区输出冗余消息。

## 5. 自适应三段式顶部任务栏

[childframe-wm-dock.el](../lisp/childframe-wm-dock.el) 复用 Emacs `tab-bar` 按需挂载（零窗格时不启用 `tab-bar-mode`、不改动 `tab-bar-format`，首窗打开前挂载、末窗关闭后自动卸载并恢复原本 `tab-bar` 状态），并根据用户环境自动适配：

1. **独立三段式模式**（`childframe-wm-dock-style` 为 `'standalone`，或 `'auto` 下由 dock 自行启用 `tab-bar-mode` 且不存在多原生 tab 与自定义 `tab-bar-format` 组件）：左侧为带序号的高饱和实心强调色工作区徽章（`1:main`）与 `+`，中间为视觉居中的当前工作区窗格胶囊与可点击 `+N ▾` 溢出菜单，右侧为透明底 1 px 细描边布局 Split Button（默认 `⊞ Tiled ▾` / `◇ Floating ▾`，由 `childframe-wm-layout-labels` 控制）与幽灵 `Home` 切换按钮（由 `childframe-wm-home-label` 控制）。三类元素背景色与形态严格分离：实心强调色块专用于当前工作区，中性卡片底+主题高亮底线专用于聚焦窗格（打开未聚焦为正体+浅色细底线，最小化为无底线暗色斜体，原生右键菜单标 `(minimized)`），工具栏控制项保持透明无实底+细描边。
2. **原生共存模式**（`childframe-wm-dock-style` 为 `'coexist`，或 `'auto` 检测到用户已启用 `tab-bar-mode`、含自定义 `tab-bar-format` 组件或打开多个原生 tab）：完整保留原有 `tab-bar-format` 组件（从独立模式切回共存模式时亦从 `cfwm-dock--saved-tab-bar-format` 恢复），在 `tab-bar-format-align-right` 右侧按父子层级输出 `[1:main ▾] › 窗格 │ [⊞ Tiled | ▾] Home`，把工作区收起为单个下拉选择器（支持左键管理菜单与中键轮切），不与左侧原生 tab-bar 出现两个 `+`。

交互约定：

- 全部左键在 `mouse-1` 松手触发（`drag-mouse-1` 轻抖容忍），避免按压瞬间与子 frame 争抢焦点；
- 点击当前已聚焦窗格胶囊可最小化收起，点击最小化窗格恢复并退出独显/主窗状态；
- 右键全部由 `cfwm-dock--context-menu` 接管弹出原生管理菜单（窗格、工作区、布局与预设、溢出窗格、主窗）。

## 6. 撤销、会话与公共边界

- **撤销与重做**：[childframe-wm-undo.el](../lisp/childframe-wm-undo.el) 在每次布局、窗格、标签或工作区结构变更前记录全量轻量快照（默认保留 20 步）并清空重做栈；撤销（`childframe-wm-undo`）与重做（`childframe-wm-redo`）对称还原树、工作区、浮起标志、标签与焦点，并重开仍存活 buffer 对应的已关闭窗格。
- **会话与多顶层 frame 隔离**：[childframe-wm-session.el](../lisp/childframe-wm-session.el) 仅在 `childframe-wm-mode` 开启且 `childframe-wm-session-file` 非 `nil` 时注册退出保存钩子（零窗格退出清理旧会话文件）；将窗口按创建顺序编号，把各工作区分割树的叶子 id 映射为 0-based 索引写入 `:version 2` 文件；恢复时重建工作区、按索引还原树（丢失文件的节点自动剪枝），并将旧版 `tile`/`tree` 布局无损升级为 `tiled`。`Home` 状态保存在每个 `cfwm--controller` 实例内部，多顶层 frame 互不干扰。
- **公共接口与门禁**：`childframe-wm-mode` 为唯一全局入口次模式，`childframe-wm-mode-map` 默认不绑定任何全局键盘前缀，所有命令通过 `childframe-wm-*` 公开，并提供可选的 `childframe-wm-command-map`。根入口 [childframe-wm.el](../childframe-wm.el) 的 `Commentary` 是唯一公共 API 清单，由 `make check`（结构检查 policy 12、零告警字节编译、101 项 ERT 公开接口验收测试、110 项 API 签名核验）与 `elpa-readiness` 门禁持续守卫。
