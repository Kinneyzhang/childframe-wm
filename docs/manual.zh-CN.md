# childframe-wm 使用手册

这份手册讲行为，不讲签名。函数和变量的签名在 `childframe-wm.el` 的 Commentary 里，
一个符号一条记录，那里是唯一清单。

## 1. 一个 window 是什么

一个 window 就是某个 frame 的 child frame，里面显示一个 buffer。buffer 本身什么都不变：
major mode 照旧、hook 照旧、局部键图照旧、你的全局按键照旧。原因是 window 显示的是真的
buffer，不是把一段文字画成图片。

window 没有 mode line。当前有键盘的那个 window，它的 mode line 压缩后放在 echo area
里显示，不想要就关掉 `childframe-wm-status-line`。

所有 window 都是同一个父 frame 的兄弟。父 frame 在 controller 创建的那一刻定下来，之后
不跟着当前选中变化。window 不会成为另一个 window 的 child frame。

## 2. 几个概念

**controller**。管着 window 记录、叠放顺序、焦点历史、workspace、layout 和父 frame。
你对 controller 说话，不对 frame 说话。

**window 记录**。一个 window 的全部已知信息：编号、标题、buffer、几个策略、workspace、
矩形、最大化之前的矩形、状态、创建顺序，还有那个 frame 的句柄。

**presenter**。controller 怎么画。`frames` 画真的 child frame；`null` 只记录动作、
不建 frame，批处理用它。你也可以传自己的对象进去。

**layout**。`floating` 时你自己摆的矩形说了算；`tile` 时 layout 说了算，它会重算。

## 3. 建一个 controller

```elisp
(setq notes (childframe-wm-create :name "notes" :workspaces '(main writing)))
```

交互命令用的是 `childframe-wm-default-controller`，第一次用到时自动建一个，带一个
`main` workspace。

只想看模型、不想画 frame 时用 `null` presenter：

```elisp
(setq model (childframe-wm-create :presenter 'null))
```

仓库里的 ERT 用例就是这么跑的：叠放、焦点、layout、workspace、会话全都能在批处理里验。

## 4. 开一扇浮窗

```elisp
(childframe-wm-open notes
                     :buffer (get-buffer "*scratch*")
                     :title "scratch"
                     :intent '(rect 80 120 640 400))
```

返回值是 window 编号，一个符号，后面所有命令都用它。

`:intent` 是 `(rect X Y W H)`，单位像素，原点是父 frame 的文本区。不写就用默认矩形。
宽高必须是正整数，否则抛 `childframe-wm-error`。

五个策略决定这扇窗怎么表现：

| 关键字 | 默认 | 含义 |
| --- | --- | --- |
| `:keys` | `t` | 传 `nil` 就是穿透窗：永远不接键盘。状态窗、预览窗用它。 |
| `:close` | `bury` | 关窗时 buffer 怎么办：`bury` 留着，`kill` 删掉，`stop` 什么都不做。 |
| `:dismiss` | `nil` | `t` 是失去键盘就关；数字是过多少秒关。 |
| `:dedicated` | `nil` | 非空时 `display-buffer` 不能换掉这个 buffer。 |
| `:fit` | `nil` | 显示出来后按内容定尺寸。 |

穿透窗适合做 HUD：看得见、会更新、不抢按键。这种 frame 建的时候就带
`no-accept-focus`，所以也不会把你正在打字的 window 的焦点抢走。

## 5. 焦点、叠放、最小化

开窗就会把它聚焦。`childframe-wm-focus` 也是，它还会把 frame 抬起来，并把它的
workspace 切成当前 workspace。

点一扇浮窗，它会上浮。Emacs 只是把被点的 frame 设成选中，叠放顺序它不动；所以包自己
盯着选中变化，把选中的 window 抬到兄弟 frame 最上面。

最小化保留记录。window 离屏，焦点交给下一个可见 window，叠放顺序不动，所以
`childframe-wm-restore`、`childframe-wm-focus`、`childframe-wm-cycle` 三条路都能把它
叫回来。最小化的 window 照样能关。

`childframe-wm-close` 会先按关闭策略处理 buffer，再删记录、删 frame，最后把焦点交给
焦点历史里的下一个 window。重复调用安全，第二次返回 nil。

## 6. 几何

所有矩形都是像素，都活在父 frame 的文本区里。文本区是父 frame 的根 window，tab-bar、
菜单栏、header line、mode line 都在它外面，minibuffer 在它下面。所以最大化既不会盖住
任务栏，也不会盖住模式行和 minibuffer。

| 命令 | 作用 |
| --- | --- |
| `childframe-wm-move` | 左右上下各挪 DX、DY，挪不出文本区。 |
| `childframe-wm-resize` | 宽高各加 DW、DH，缩到一个还能用的下限为止。 |
| `childframe-wm-maximize` | 铺满文本区，并记住铺之前那个矩形。 |
| `childframe-wm-unmaximize` | 回到记住的那个矩形。 |
| `childframe-wm-toggle-maximize` | 上面两个按状态选一个。 |
| `childframe-wm-fit` | 按内容定尺寸：宽度看最长一行，高度看行数。 |

拖标题栏、拖边框、系统自己的缩放手势，最后都会落进记录：包监听 `move-frame-functions`
和 `window-size-change-functions`，把 frame 真正的几何抄回来。这样下一条命令从真位置
算，不是从旧矩形算。隐藏的 frame 报出来的几何是塌的，所以最小化期间不抄，回来时按记录
重新摆。

## 7. 两种 layout

```elisp
(childframe-wm-set-layout notes 'tile)
(childframe-wm-set-layout notes 'floating)
```

`childframe-wm-toggle-layout`（`C-c w l`）切的是默认 controller。当前 layout 在
`childframe-wm-state` 里能看到。

切到 `tile`，controller 会重算当前 workspace 里每个可见 window 的矩形。开窗、关窗、
最小化、恢复、切 workspace、父 frame 改尺寸，这几种时候都会重算。切回 `floating` 会保留
上次铺出来的样子，所以接着摆的时候是从眼前的位置开始，不是从几分钟前的位置开始。

三种铺法，靠 `childframe-wm-tile-style` 选：

| 铺法 | 排布 |
| --- | --- |
| `master` | 左边一列放 `childframe-wm-master-count` 个，其余在右边竖着叠。左列占宽度的 `childframe-wm-master-size`。 |
| `grid` | 方格，列数是 n 的平方根向上取整。 |
| `columns` | 等宽竖条，一扇窗一条。 |

`childframe-wm-tile-gap` 管两个相邻铺块之间留几像素。铺块本身顶到文本区的边：
留边会把父 frame 自己的 buffer 露在缝里。文本区到 tab-bar 下方、mode line 上方为止，
所以任务栏和你的 mode line 都留着。`childframe-wm-swap-master`
（`C-c w x`）把一扇窗挪到铺序最前，也就是送进 master 位。`childframe-wm-retile`
可以随时手动重排一次。

铺序就是开窗顺序，和任务栏一致。所以你点一下别处，铺块不会跟着跳。

`tile` 时几何归 layout 所有：拖动铺块会在指针停下后把位置摆回去，拖出来的尺寸也不会
写进记录。

### 两种 layout 各怎么用

浮动适合自己摆位置，平铺适合一眼看到全部。

| 动作 | floating | tile |
| --- | --- | --- |
| 拖标题栏 | 移动，记录跟着变 | 指针停下后摆回去 |
| 拖边框 | 改大小 | 同样摆回去 |
| `C-c w <方向键>` / `S-<方向键>` | 挪 / 改 10 像素 | 不生效，切回 floating 再用 |
| `C-c w M` | 最大化 / 还原 | 拒绝，尺寸归 layout |
| `C-c w m` 再 `C-c w r` | 收起，再叫回来 | 收起的窗口退出铺排，其余自动补位 |
| `C-c w x` | 没有铺序可调 | 送进 master 位 |
| 点窗口 | 上浮并聚焦 | 一样 |
| 点任务栏按钮 | 聚焦或恢复 | 一样 |

想自己跑一遍，在干净的 Emacs 里：

```elisp
(dolist (name '("*scratch*" "*Messages*" "*scratch*" "*Messages*"))
  (childframe-wm-open-buffer (get-buffer name)))

C-c w l        ; 平铺：四扇窗铺满，master 在左
C-c w x        ; 把当前窗口送进 master 位
C-c w m        ; 它退出铺排，其余三扇重新补位
C-c w r        ; 它回来，layout 合上原来的缝
C-c w l        ; 切回浮动，四扇窗保持平铺后的矩形
```

看什么：铺块和 tab-bar 之间没有缝，底部父 frame 的 mode line 还在，当前窗口的任务栏
按钮是选中脸，最小化的是变暗的 `◦`。

## 8. 任务栏

`childframe-wm-dock-mode` 把当前 workspace 的 window 做成按钮，摆在 frame 的 tab-bar
右端。

- 左键点一下聚焦它；最小化的会先恢复。
- 中键关掉它。
- 有键盘的 window 用 tab-bar 的选中脸，最小化的用变暗的脸；每个按钮都按「圆点加标题」
  的固定宽度排，所以整行不会跳。
- 按钮排在你真实的 tab 和新建按钮之后。frame 变窄时先丢最早的按钮，window 再多也不会
  把 tab-bar 撑宽。
- 按钮顺序是开窗顺序，不是叠放顺序。

Emacs 只有 tab-bar 这一行是留给这类东西的，所以打开任务栏会顺带打开 tab-bar。关掉
任务栏时，如果 tab-bar 是它开的就一并关掉，原本就开着的不动。

想把任务栏放到别的位置，用 `childframe-wm-dock-tabs` 拿条目自己排；只想要文字标签，
用 `childframe-wm-dock-labels`。

## 9. workspace

window 属于某个 workspace，workspace 是一个符号。controller 在创建时声明自己有哪些
workspace。在某 workspace 开窗，当前 workspace 就切成它。

```elisp
(childframe-wm-open notes :buffer buf :workspace 'writing)
(childframe-wm-switch-workspace notes 'main)
```

切 workspace 会把别的 workspace 的 window 收起来，把新 workspace 的 window 放出来，
再把它的最新 window 聚焦。任务栏只列当前 workspace 的 window，tile 也只排当前
workspace 的 window。

## 10. 会话

```elisp
(childframe-wm-save-session notes "/tmp/notes-session.el")
(childframe-wm-restore-session "/tmp/notes-session.el")
```

会话记三样东西：当前 workspace、workspace 列表，还有每扇窗的标题、workspace、矩形、
有没有最小化、文件名和 buffer 名。恢复时按这些把 window 重新开出来，最小化的照样最小化。

有文件的 buffer 从文件回来。没有文件的 buffer，只有在同一个 Emacs 里还活着时才能回来。
默认 controller 在退出时把自己存到 `childframe-wm-session-file`，所以重启之后 window
还在。

## 11. 标题栏

标题栏是 window 的 header line，不属于 buffer，所以不动 buffer 内容，也不动它的文本
属性。

版式跟着窗口系统走：

- `ns`（macOS）：左边三个圆点，标题居中。有键盘时三点上色，没有时变灰；三个圆点里一直
  带着各自的符号 `×`、`−`、`+`。
- `w32`（Windows）：标题靠左，右边 `－ □ ✕`，关闭键在指针下变红。
- `tty`：标题居中，没有按钮。

`childframe-wm-title-style` 可以强行指定，截图或者终端里画 child frame 时会用到。

圆点是运行时画的小 SVG，直径取标题行行高的 `childframe-wm-dot-scale` 倍，默认 0.62，
16 像素的行得到 10 像素的圆。圆和符号画在同一张图里，所以符号不会改变任何尺寸；用字形
做不到这点，因为大多数字体里实心圆和那几个符号宽度不一样。

因为是图，点击没法通过文本属性找到命令。包改成接 header line 的点击，按像素问 layout
落在哪个控件上，然后执行和键盘完全相同的那条命令。

## 12. echo area

`childframe-wm-status-line` 开着时，焦点一动就在 echo area 里显示当前 window 的标题和
压缩过的 mode line，因为 window 自己没有 mode line。嫌吵就设成 nil。

## 13. 批处理里用

`null` presenter 把每个动作记进日志，不建 frame，所以整个模型连 layout 一起都能在
批处理里测：

```elisp
(let ((controller (childframe-wm-create :presenter 'null)))
  (childframe-wm-open controller :buffer (get-buffer-create "*x*") :title "x")
  (childframe-wm-set-layout controller 'tile)
  (childframe-wm-state controller))
```

加载这个包不会建 frame、建定时器、建 controller。一切从你建第一个 controller 开始。

## 14. 出错的时候

出问题抛 `childframe-wm-error`，错误数据是一个消息列表：window 编号不存在、workspace
不存在、layout 名字不认识、矩形宽高不是正的、buffer 已经死了、当前显示画不了
child frame。交互命令做不了有用的事时抛 `user-error`，不会把调试器拉起来。

## 15. 排错

**window 不接键盘。** 开窗时用了 `:keys nil`，或者是默认值改掉之前留下的旧窗。用
`childframe-wm-window` 看一眼 `:keys`，关掉重开。

**改宽度之后标题栏没跟上。** 标题行会在 window 尺寸变化和焦点变化时重画，重画推迟到
空闲，因为那个钩子跑在 window 树更新之前，当场读到的还是旧宽度。看起来停在旧状态时，
调一次 `childframe-wm-retile`，或者把 window 挪一像素。

**window 比 frame 还大。** 最大化和平铺用的是父 frame 的文本区；自己拖出去的浮动窗，
下次移动时会被夹回去。`childframe-wm-maximize` 再 `childframe-wm-unmaximize` 可以复位。

**任务栏里什么都没有。** 先看 `childframe-wm-dock-mode`，再看
`childframe-wm-dock-labels`：没有 window、还没有 controller 时它就是空的。按钮在
tab-bar 右端，frame 太窄时一个也放不下。
