# childframe-wm

给 Emacs 加浮窗。每个浮窗是一个真的 child frame，里面装的是普通 buffer，所以 isearch、
补全、各种 major mode 和你自己的按键都照常在浮窗里用，不需要为浮窗改任何东西。
window 记录、叠放顺序、焦点历史、workspace 和几何都由一个 controller 管，frame 只是它
画出来的样子。

```
  ┌──────────────────────────────────────────────┐
  │ ●  ●  ●              笔记.org                │  ← 标题栏，可用鼠标拖动
  ├──────────────────────────────────────────────┤
  │ * TODO 把任务栏收尾                          │
  │   - [X] 浮动与平铺两种 layout                │
  │   - [ ] 记住上次的位置                        │
  └──────────────────────────────────────────────┘
```

## 有什么

- **真 buffer**：window 里是 buffer 本身，不是把一段文字画成图片。
- **两种 layout**：浮动式自己摆位置、拖动改大小；平铺式有三种排法，window 自己铺满
  父 frame。
- **任务栏**：tab-bar 右端一个 window 一个按钮，点一下就把它叫回来，最小化的也能叫。
- **workspace**：window 归属某个 workspace，切换时会把别的 workspace 的 window 收起来。
- **会话**：默认 controller 在退出 Emacs 时把自己存盘，下次可以原样开回来。
- **没有 mode line**：浮窗自己不占一行 mode line，当前 window 的 mode line 放在
  echo area 显示。

## 需要什么

要鼠标拖动标题栏、拖边框改尺寸这些行为，需要 Emacs 30.1 以上。要真正画出 child frame，
需要图形界面；Emacs 31 在终端里也能画。其余部分，包括 controller 和 layout，在批处理里
用 `null` presenter 就能跑。

## 怎么装

```elisp
(add-to-list 'load-path "~/src/childframe-wm")
(add-to-list 'load-path "~/src/childframe-wm/lisp")
(require 'childframe-wm)
(childframe-wm-mode 1)        ; C-c w 前缀
(childframe-wm-dock-mode 1)   ; tab-bar 上的任务栏
```

`childframe-wm-dock-mode` 会把 tab-bar 打开，因为那是 Emacs 唯一预留出来放任务栏的一行；
如果 tab-bar 是它打开的，关掉任务栏时也会一并关掉，你自己开着的不动。

## 先用起来

| 按键 | 作用 |
| --- | --- |
| `C-c w f` | 在浮窗里打开文件 |
| `C-c w b` | 在浮窗里打开 buffer |
| `C-c w n` | 切到下一个 window |
| `C-c w c` | 关掉当前 window |
| `C-c w m` | 最小化当前 window |
| `C-c w r` | 把最小化的 window 叫回来 |
| `C-c w l` | 在浮动和平铺之间切换 |
| `C-c w x` | 把当前 window 送到 master 位 |
| `C-c w M` | 最大化，再按一次还原 |
| `C-c w <方向键>` | 当前 window 挪 10 像素 |
| `C-c w S-<方向键>` | 当前 window 改大小 10 像素 |

按住标题栏可以拖动 window，按住边框可以改大小。拖完的新位置会写回记录，下一条命令从
window 真正在的地方开始算。

## 文档

- [docs/manual.zh-CN.md](docs/manual.zh-CN.md)：中文手册。概念、每个命令、layout 怎么调、
  window 策略、会话、批处理、排错。
- [docs/manual.md](docs/manual.md)：英文手册，内容相同。
- `childframe-wm.el` 的 Commentary 是公开接口的唯一清单，函数和变量的签名以它为准。

## 开发

```sh
make check     # 结构检查、25 个 ERT 用例、公开接口签名核对
make compile   # 字节编译，警告即错误
make test      # 只跑 ERT 用例
```

用例走 `null` presenter，不碰任何 frame。

## 许可

GPL-3.0-or-later。
