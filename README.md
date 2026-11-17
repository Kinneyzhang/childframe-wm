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
  │ * [X]   the taskbar and its buttons          │
  │   - [X] floating and tiled layouts           │
  │   - [X] remember where windows were          │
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
terminal. Nothing else is required: a pane shows an ordinary buffer, so a package
that draws into one (ETAF, for instance) appears in a pane without being asked.
Everything else, including the controller and the layouts, runs in batch with the
`null` presenter.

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
| `C-c w f` | open a file in a pane |
| `C-c w b` | open a buffer in a pane |
| `C-c w n` | next pane (`C-x o` does the same inside a pane) |
| `C-c w c` | close the focused pane (`C-x 0`) |
| `C-c w m` / `r` | minimize it, or bring a minimized pane back |
| `C-c w h` `j` `k` `l` | focus the pane in that direction |
| `C-c w s` / `v` | split the focused pane below or right (`C-x 2` / `C-x 3`) |
| `C-c w L` | cycle the layout: tree, tile, floating |
| `C-c w g` | set the gap between panes |
| `C-c w u` | undo the last layout or tab change |
| `C-c w o` | back to the parent frame (`C-x 5 o`) |
| `C-c w T` / `]` / `[` | close, next or previous tab |
| `C-c w <arrow>` | move the pane by 10 pixels; with Shift, resize it |

The manual lists every command and every variable.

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
