# childframe-wm manual

This manual explains how the package behaves, in the order you meet it: a
controller, the windows it owns, where they may go, how they are laid out, and
what you see on screen. Function and variable signatures live in the Commentary
of `childframe-wm.el`; this text is about behavior.

## 1. What a window is

A window is a child frame of one Emacs frame, showing a buffer. Nothing about
the buffer changes: its major mode, its hooks, its local key map and your global
keys all keep working, because the buffer is not being rendered into a picture
of text, it is shown by a real window on a real frame.

A window has no mode line. The echo area carries a compressed mode line of the
window that has the keyboard, which you can turn off with
`childframe-wm-status-line`.

Windows are always sibling frames of the frame they float over. The parent frame
is decided when the controller is created and never follows the current
selection; a window is never a child of another window.

## 2. Concepts

**Controller.** Owns window records, the stacking order, the focus history, the
workspaces, the layout and the parent frame. You talk to a controller, never to
a frame.

**Window record.** Everything the package knows about one window: id, title, the
buffer, the requested policies, the workspace, the rectangle, the pre-maximize
rectangle, the state, the creation order and the frame handle.

**Presenter.** How a controller draws. `frames` creates real child frames.
`null` records the operations and creates nothing, which is what batch tests
use. A presenter object may be passed as well, if you write one.

**Layout.** Either `floating`, where your rectangles are the truth, or `tile`,
where the layout owns the rectangles and recomputes them.

## 3. Creating a controller

```elisp
(setq notes (childframe-wm-create :name "notes" :workspaces '(main writing)))
```

`childframe-wm-create` returns a controller. The interactive commands use
`childframe-wm-default-controller` instead, and create one on first use with a
single `main` workspace.

Give a controller a `null` presenter when you want the model without any frames:

```elisp
(setq model (childframe-wm-create :presenter 'null))
```

That is how the ERT scenarios run: they exercise stacking, focus, layouts,
workspaces and sessions without a display.

## 4. Opening a window

```elisp
(childframe-wm-open notes
                     :buffer (get-buffer "*scratch*")
                     :title "scratch"
                     :intent '(rect 80 120 640 400))
```

`childframe-wm-open` returns the window id, a symbol such as `w1`. The id is
what every other command takes.

`:intent` is `(rect X Y W H)` in pixels, relative to the parent frame's text
area. Omit it and the window gets the default rectangle. Widths and heights must
be positive integers; anything else signals `childframe-wm-error`.

The five policies decide how a window behaves:

| Keyword | Default | Meaning |
| --- | --- | --- |
| `:keys` | `t` | `nil` makes the window click-through: it never takes the keyboard. Use it for status or preview windows. |
| `:close` | `bury` | What happens to the buffer when the window closes: `bury` keeps it, `kill` deletes it, `stop` leaves it alone. |
| `:dismiss` | `nil` | `t` closes the window when it loses the keyboard; a number closes it after that many seconds. |
| `:dedicated` | `nil` | Non-nil stops `display-buffer` from replacing the buffer. |
| `:fit` | `nil` | Size the window to its content once it is shown. |

A click-through window is useful for a HUD: it is visible, it updates, and it
never steals a keystroke. Such a frame is created with `no-accept-focus`, so it
also does not take the focus from the window you are typing in.

## 5. Focus, stacking and minimizing

Opening a window focuses it. So does `childframe-wm-focus`, which also raises the
frame and makes its workspace active.

Clicking a window raises it. Emacs selects the frame you click; the package
watches the selection and raises the selected window above its siblings, which
is what a window manager has to do because selecting a frame does not reorder
anything by itself.

Minimizing keeps the record. The window leaves the screen, the focus moves to
the next visible window, and the stacking order is untouched, so
`childframe-wm-restore`, `childframe-wm-focus` and `childframe-wm-cycle` all
bring it back. Closing a minimized window is still closing it.

`childframe-wm-close` applies the close policy, removes the record, deletes the
frame and moves the focus to the next window in the focus history. Calling it
twice is safe and returns nil the second time.

## 6. Geometry

Every rectangle is in pixels and lives inside the parent frame's text area,
which is the parent's root window minus its tab bar, menu bar, header line and
mode line. The minibuffer sits below that area, so a maximized window never
covers it either. That boundary is why a maximized window never covers the taskbar.

| Command | Effect |
| --- | --- |
| `childframe-wm-move` | Move by DX and DY; the window cannot leave the text area. |
| `childframe-wm-resize` | Grow by DW and DH, down to a usable minimum. |
| `childframe-wm-maximize` | Fill the text area and remember the previous rectangle. |
| `childframe-wm-unmaximize` | Return to the remembered rectangle. |
| `childframe-wm-toggle-maximize` | One of the two above, depending on the state. |
| `childframe-wm-fit` | Size to the content: longest line for the width, line count for the height. |

Dragging the title bar, dragging the frame edge and the window manager's own
resize gestures all end up in the record: the package listens to
`move-frame-functions` and `window-size-change-functions` and copies the real
frame geometry back, so the next command starts from the truth and not from a
stale rectangle. A hidden frame reports a collapsed geometry, so that sync is
skipped while a window is minimized and the record is applied again when it
comes back.

## 7. Layouts

```elisp
(childframe-wm-set-layout notes 'tile)
(childframe-wm-set-layout notes 'floating)
```

`childframe-wm-toggle-layout` (`C-c w l`) switches the default controller. The
active layout is part of `childframe-wm-state`.

In `tile`, the controller recomputes the rectangles of every visible window of
the active workspace. It does that after opening, closing, minimizing,
restoring, switching workspace and after the parent frame changes size. Leaving
`tile` keeps the last tiled rectangles, so `floating` starts from what you see
rather than from where the windows were minutes ago.

Three tile styles, chosen by `childframe-wm-tile-style`:

| Style | Arrangement |
| --- | --- |
| `master` | `childframe-wm-master-count` windows in a column on the left, the rest stacked on the right. The master column takes `childframe-wm-master-size` of the width. |
| `grid` | A square grid, columns = ceil(sqrt n). |
| `columns` | Equal columns, one per window. |

`childframe-wm-tile-gap` separates two neighbouring tiles. The tiles themselves
reach the edges of the text area: a margin there would show the parent frame's
own buffer in the seam, and the text area already stops below the tab bar and
above the mode line, so the taskbar and your mode line stay visible.
`childframe-wm-swap-master` (`C-c w x`) moves a window to the front of the
tiling order, which is how it reaches the master slot; `childframe-wm-retile`
recomputes everything on demand.

Tiling order is the order the windows were opened, the same order the taskbar
uses. A tile therefore never jumps because you clicked somewhere.

While the layout is `tile`, the layout owns the geometry: dragging a tile is
undone once the pointer settles, and the record is not overwritten by the drag.

### Working in each layout

Floating is for windows you place yourself; tiled is for windows you want to
see at once.

| Gesture | Floating | Tiled |
| --- | --- | --- |
| Drag the title bar | moves the window; the record follows | undone when the pointer settles |
| Drag the frame edge | resizes it | undone the same way |
| `C-c w <arrow>` / `S-<arrow>` | moves / resizes by 10 px | ignored until you go back to floating |
| `C-c w M` | maximize / restore | maximize is refused, the layout owns the size |
| `C-c w m` then `C-c w r` | hides, then brings back | a hidden window leaves the layout and the rest retile |
| `C-c w x` | nothing to reorder | moves the window into the master slot |
| Clicking a window | raises it and focuses it | same |
| Taskbar button | focus or restore | same |

A quick check of both, from a fresh Emacs:

```elisp
(dolist (pair '(("笔记" . "*scratch*") ("代码" . "*Messages*")
                ("文档" . "*scratch*") ("目录" . "*Messages*")))
  (childframe-wm-open-buffer (get-buffer (cdr pair))))

C-c w l        ; tile: four windows fill the frame, master on the left
C-c w x        ; send the focused one to the master slot
C-c w m        ; it leaves the layout, the other three retile
C-c w r        ; it comes back and the layout closes the gap
C-c w l        ; floating: the four keep the tiled rectangles
```

What to look for: no gap between a tile and the tab bar, the parent's mode line
still visible at the bottom, the taskbar button of the focused window drawn with
the active face, and a minimized one dimmed with `◦`.

## 8. The taskbar

`childframe-wm-dock-mode` shows the windows of the active workspace as buttons
at the right end of the frame's tab bar.

- A click focuses the window, and restores it when it is minimized.
- The middle button closes it.
- A focused window is drawn with the tab bar's active face, a minimized one
  dimmed, and every button keeps the width of `•` plus the title, so the row
  never jumps.
- The buttons come after the real tabs and the add button. A narrow frame drops
  the oldest buttons first; a window never widens the tab bar.
- Button order is the order the windows were opened, not the stacking order.

The tab bar is the only row Emacs reserves for this kind of furniture, so
enabling the dock turns the tab bar on. Turning the dock off turns it off again
when the dock was the one that turned it on, and leaves your setting alone
otherwise.

`childframe-wm-dock-tabs` returns the entries if you want to place the dock
yourself, and `childframe-wm-dock-labels` returns the labels as plain text.

## 9. Workspaces

Windows belong to a workspace, named by a symbol. A controller declares its
workspaces when it is created; opening a window in a workspace makes that
workspace active.

```elisp
(childframe-wm-open notes :buffer buf :workspace 'writing)
(childframe-wm-switch-workspace notes 'main)
```

Switching hides the windows of the other workspaces, shows the ones of the new
workspace, and focuses its newest visible window. The taskbar lists the active
workspace only, and tiling considers the active workspace only.

## 10. Sessions

```elisp
(childframe-wm-save-session notes "/tmp/notes-session.el")
(childframe-wm-restore-session "/tmp/notes-session.el")
```

A session records the active workspace, the workspace list and, for every
window, its title, workspace, rectangle, minimized state, file and buffer name.
Restoring reopens the windows and minimizes the ones that were minimized.

A buffer with a file comes back from the file. A buffer without one comes back
only while it is still alive in the same Emacs session. The default controller
saves itself to `childframe-wm-session-file` on exit, so a restart brings your
windows back.

## 11. The title bar

The title bar is the window's header line, not a part of the buffer, so no
buffer content or text property is touched.

The layout follows the window system:

- `ns` (macOS): three round controls on the left, the title centred. The controls
  are coloured while the window has the keyboard and grey otherwise, and each
  one always carries its symbol, `×`, `−` and `+`.
- `w32` (Windows): the title on the left, `－ □ ✕` on the right, the close
  button turns red under the pointer.
- `tty`: the title centred, no controls.

`childframe-wm-title-style` overrides the choice, which is useful for a
screenshot or for a terminal that draws child frames.

The round controls are small SVG images drawn at `childframe-wm-dot-scale` of
the row's line height (0.62 by default, so 10 pixels in a 16 pixel row). The dot
and its symbol are one image, so the symbol never changes the size of anything;
a font cannot do that, because in most fonts the filled dot and the symbols have
different widths.

The controls are images, so a click cannot reach a command through a text
property. The package instead binds the header line's click and asks the layout
which control the pixel belongs to, then runs the same controller command the
keyboard would.

## 12. The echo area

With `childframe-wm-status-line` on, moving the focus echoes the title and a
compressed mode line of the focused window, because the window itself has no
mode line. Set it to nil if you would rather keep the echo area quiet.

## 13. Batch use

The `null` presenter records every operation in a log and creates no frame, so
the whole model, layouts included, can be tested in batch:

```elisp
(let ((controller (childframe-wm-create :presenter 'null)))
  (childframe-wm-open controller :buffer (get-buffer-create "*x*") :title "x")
  (childframe-wm-set-layout controller 'tile)
  (childframe-wm-state controller))
```

The package never creates a frame, a timer or a controller when it is loaded;
all of that starts with the first controller you create.

## 14. Errors

Problems signal `childframe-wm-error` with a message list: an unknown window id,
an unknown workspace, an unknown layout, a rectangle whose width or height is not
positive, a buffer that is not live, or a display that cannot show child frames.
Interactive commands that cannot do anything useful signal `user-error` instead,
so they do not fill the debugger.

## 15. Troubleshooting

**A window does not take the keyboard.** It was opened with `:keys nil`, or it is
a leftover from before the default changed. Check `:keys` in
`childframe-wm-window`; close and reopen it.

**The title bar does not follow a resize.** The row is rebuilt on the window
size change hook and on focus changes, and the rebuild is delayed to idle
because the hook runs before the window tree takes the new size. If a frame
looks stale, run `childframe-wm-retile` or move the window one pixel.

**A window is bigger than the frame.** Maximize and tiling use the parent's text
area; a floating window you dragged yourself is clamped when you move it again.
`childframe-wm-maximize` followed by `childframe-wm-unmaximize` resets it.

**Nothing appears in the taskbar.** Check `childframe-wm-dock-mode`, then
`childframe-wm-dock-labels`: it is empty when the controller has no window and
when no controller exists yet. The buttons sit at the right end of the tab bar;
a frame too narrow for them shows none.
