# childframe-wm

Floating windows for Emacs. Each window is a real child frame holding an
ordinary buffer, so isearch, major modes, completion and every key binding keep
working inside it. A controller owns the records, the stacking order, the focus
history and the geometry; the frames are only its presentation.

Requires Emacs 30.1 or newer. A window needs a graphical display, or Emacs 31's
`tty-child-frames`; the `null` presenter runs anywhere, which is how the tests
exercise the model in batch.

## Minimal example

```elisp
(add-to-list 'load-path "/path/to/childframe-wm")
(add-to-list 'load-path "/path/to/childframe-wm/lisp")
(require 'childframe-wm)

(setq wm (childframe-wm-create :workspaces '(main work)))

(childframe-wm-open wm
  :buffer (find-file-noselect "~/notes.org")
  :title "notes.org"
  :intent '(rect 40 60 640 360))

(childframe-wm-focus wm (car (plist-get (childframe-wm-state wm) :stack)))
```

## Commands

`childframe-wm-mode` installs the `C-c w` prefix and `childframe-wm-dock-mode`
puts one chip per window on the right of the tab bar.

| Key | Command | What it does |
| --- | --- | --- |
| `C-c w f` | `childframe-wm-open-file` | open a file in a window |
| `C-c w b` | `childframe-wm-open-buffer` | open a buffer in a window |
| `C-c w n` | `childframe-wm-cycle` | focus the next window, restoring it if minimized |
| `C-c w c` | `childframe-wm-close-focused` | close the focused window |
| `C-c w m` | `childframe-wm-minimize-focused` | hide it, keeping the record |
| `C-c w r` | `childframe-wm-restore-window` | pick a minimized window and show it |
| `C-c w M` | `childframe-wm-toggle-maximize-focused` | fill the frame, or go back |
| `C-c w s` | `childframe-wm-switch-workspace-interactively` | switch workspace |
| `C-c w <arrow>` | `childframe-wm-nudge` | move the window by 10px, repeatable |
| `C-c w S-<arrow>` | `childframe-wm-nudge` | resize it, repeatable |

Dragging the title bar moves a window and dragging its edge resizes it; the new
geometry is written back into the record, so the next command starts from where
the window really is.

## Dock, workspaces and sessions

The dock shows the windows of the active workspace. A click focuses a window and
brings it back when it is minimized, the middle button closes it. The real tabs
are drawn first, so the chips take only the space that is left and are dropped
from the oldest one in a narrow frame.

A window belongs to one workspace (`:workspace` at open time). Switching a
workspace hides the windows of the others and focuses the newest one of the new
workspace.

`childframe-wm-save-session` writes the open windows, their geometry and their
workspace to `childframe-wm-session-file`; the default controller does that on
exit, and `M-x childframe-wm-restore-session` reopens them. A buffer comes back
from its file; a buffer with no file only comes back within the same session.

## Layouts

`childframe-wm-set-layout` switches a controller between `floating` and `tile`
(`C-c w l` toggles).  Tiling follows `childframe-wm-tile-style`: `master` keeps
`childframe-wm-master-count` windows in a column of `childframe-wm-master-size`
share of the width and stacks the rest, `grid` and `columns` split evenly.
`C-c w x` brings the focused window to the master slot.  Both layouts stay
inside the parent frame's text area, so a maximized window never covers the tab
bar.

## Window policies

`childframe-wm-open` takes the five policies that decide how a window behaves:

| Keyword | Default | Meaning |
| --- | --- | --- |
| `:keys` | `t` | `nil` makes the window click-through: it never takes the keyboard, which suits a status or preview window |
| `:close` | `bury` | `bury` keeps the buffer, `kill` deletes it, `stop` leaves it alone |
| `:dismiss` | `nil` | a number closes the window after that many seconds, `t` closes it when it loses the focus |
| `:dedicated` | `nil` | `display-buffer` may not replace the buffer |
| `:fit` | `nil` | size the window to its content once it is shown; `childframe-wm-fit` refits later |

## Chrome

A window draws one header line as its title bar and nothing else, so the buffer
keeps its own mode line. The layout follows the window system:

| | macOS | Windows |
| --- | --- | --- |
| Controls | three round buttons at the left | caption buttons at the right |
| Title | centred | left-aligned |
| Unfocused | controls go grey | unchanged |

`childframe-wm-title-style` pins a layout instead of deriving it.

## Checks

Run `make check`. The tests use the `null` presenter, so they need no display.
