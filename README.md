# childframe-wm

Floating windows for Emacs. Each window is a real child frame that shows an
ordinary buffer, so isearch, completion, major modes and your own key bindings
work inside it without any of them being rewritten. A controller keeps the
window records, the stacking order, the focus history, the workspaces and the
geometry; the frames are only how a controller draws itself.

```
  ┌──────────────────────────────────────────────┐
  │ ●  ●  ●            notes.org                 │  ← title bar, dragged with the mouse
  ├──────────────────────────────────────────────┤
  │ * TODO  finish the taskbar                   │
  │   - [X] floating and tiled layouts           │
  │   - [ ] remember where windows were          │
  └──────────────────────────────────────────────┘
```

## What it gives you

- **Real buffers.** A window holds a buffer, not a rendered picture of one.
- **Three layouts.** `floating` panes you place and drag, `tile` arrangements
  (`master`, `grid`, `columns`) that fill the frame by themselves, and `tree`
  where a drop or a split decides the arrangement. The mode line names the
  current one and a click cycles it; what a drag does follows the layout.
- **A taskbar.** The way home, one button per workspace, and one per pane, at
  the right end of the tab bar. A click brings a pane back, including a
  minimized one.
- **Tabs.** A pane's title row is a strip of tabs: add, switch, close, and drag
  a tab into another pane or out into a pane of its own.
- **Workspaces.** Panes belong to a workspace; switching hides the others.
- **Sessions.** The default controller writes its panes, their tabs and the
  arrangement to disk when Emacs exits and reopens them later.
- **No mode line in a pane.** The title row is the whole chrome; the parent
  frame keeps the mode line that names the layout.
- **Emacs keys keep their meaning.** Inside a pane, `C-x 2`, `C-x o`,
  `C-x 1` and the tab keys act on panes and tabs through `remap`, so nothing has
  to be relearned and `C-x` keeps working.

## Requirements

Emacs 30.1 or newer for the mouse-driven frame geometry. A graphical display is
needed for the `frames` presenter; Emacs 31 can also draw child frames in a
terminal. Everything else, including the controller and the layouts, runs in
batch with the `null` presenter.

## Install

```elisp
(add-to-list 'load-path "~/src/childframe-wm")
(add-to-list 'load-path "~/src/childframe-wm/lisp")
(require 'childframe-wm)
(childframe-wm-mode 1)        ; the C-c w prefix
(childframe-wm-dock-mode 1)   ; the taskbar in the tab bar
```

`childframe-wm-dock-mode` turns the tab bar on, because that row is the only
place Emacs reserves for a taskbar, and turns it off again when the dock was the
one that turned it on.

## First steps

| Key | What it does |
| --- | --- |
| `C-c w f` | open a file in a window |
| `C-c w b` | open a buffer in a window |
| `C-c w n` | move to the next window |
| `C-c w c` | close the focused window |
| `C-c w m` | minimize it |
| `C-c w r` | bring a minimized window back |
| `C-c w l` | switch between floating and tiled |
| `C-c w x` | send the focused window to the master slot |
| `C-c w M` | maximize, or give the old size back |
| `C-c w <arrow>` | move the focused window by 10 pixels |
| `C-c w S-<arrow>` | resize it by 10 pixels |

Drag a window by its title bar. Drag its edge to resize it; the new geometry is
written back into the record, so the next command starts from where the window
really is.

## Documentation

- [docs/manual.md](docs/manual.md) — concepts, every command, layout tuning,
  policies, sessions, batch use and troubleshooting.
- [docs/manual.zh-CN.md](docs/manual.zh-CN.md) — the same manual in Chinese.
- The Commentary in `childframe-wm.el` is the authoritative list of public
  functions and variables, with their signatures.

## Development

```sh
make check     # structure, 25 ERT scenarios, public API signatures
make compile   # byte-compile with warnings as errors
make test      # the ERT scenarios alone
```

The tests use the `null` presenter, so they never touch a frame.

## License

GPL-3.0-or-later.
