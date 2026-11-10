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
