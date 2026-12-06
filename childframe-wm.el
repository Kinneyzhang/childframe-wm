;;; childframe-wm.el --- Manage floating windows in child frames -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later
;; Author: Kinneyzhang <kinneyzhang666@gmail.com>
;; Version: 0.1.0
;; Package-Requires: ((emacs "30.1"))
;; Keywords: frames, convenience
;; URL: https://github.com/Kinneyzhang/childframe-wm

;;; Commentary:

;; A child-frame window manager for Emacs supporting tiled, split-tree, and
;; floating layouts, per-pane tabs, workspaces, a tab-bar taskbar, a centred
;; minibuffer popup, and transient `display-buffer' popups.
;;
;; Each window is a real child frame that holds an ordinary buffer, so every
;; major mode, key binding, and completion command keeps working inside it.
;; A controller owns the records, the stacking order, the focus history, and
;; the geometry; the frames are only its presentation.
;;
;; No global keyboard shortcuts are bound by default: all operations are
;; exposed as interactive commands (`childframe-wm-*') for users to bind as
;; they prefer, with an optional unbound `childframe-wm-command-map'.
;;
;; Public API
;;
;; Load this package with (require 'childframe-wm).  Only the interfaces listed
;; below are supported for use by other packages; unlisted symbols are internal
;; even without a double hyphen.  This file is the only public API inventory.
;;
;; Function: childframe-wm-create (&key name (workspaces '(main)) (presenter 'frames) (layout childframe-wm-default-layout))
;;;###autoload (autoload 'childframe-wm-create "childframe-wm" nil nil)
;; Create a controller and return it.  NAME defaults to "*childframe-wm*".
;; WORKSPACES is a nonempty list of workspace keys, default `(main)'.  PRESENTER
;; is `frames' (the default) to draw real child frames, or `null' to record
;; operations without creating a frame, which is what batch tests use.  LAYOUT
;; is `tile' (the default), `tree' or `floating', and decides how the windows
;; this controller opens are placed.
;;
;; Function: childframe-wm-open (controller &key title buffer intent close dismiss dedicated workspace (keys t) fit)
;;;###autoload (autoload 'childframe-wm-open "childframe-wm" nil nil)
;; Open BUFFER in a window and return its id, a symbol.  The pane shows the
;; buffer as it is, so anything that draws into one, ETAF included, appears in
;; the pane without being told about it.  TITLE defaults to the
;; buffer name and is the text of the window's title bar.  INTENT is
;; `(rect X Y W H)' in pixels relative to the parent frame, or nil for the
;; default rectangle.  CLOSE is `bury' (default, keep the buffer), `kill' or
;; `stop'.  DISMISS is nil (default, keep the window until closed), `t' (close it
;; when it loses the keyboard) or a number of seconds.  DEDICATED non-nil stops
;; `display-buffer' from replacing the buffer.  WORKSPACE defaults to the
;; controller's active workspace.  KEYS nil makes the window click-through: it
;; never takes the keyboard, which suits a status or preview window.  FIT
;; non-nil sizes the window to its content once it is shown.
;;
;; Function: childframe-wm-close (controller id)
;;;###autoload (autoload 'childframe-wm-close "childframe-wm" nil nil)
;; Close window ID: remove its record, release its frame, apply its CLOSE policy
;; to the content and move focus to the next window in the focus history.  Safe
;; to call twice; it returns nil when ID is already gone.
;;
;; Function: childframe-wm-focus (controller id)
;;;###autoload (autoload 'childframe-wm-focus "childframe-wm" nil nil)
;; Raise and select window ID, and make it the newest entry of the focus
;; history.  Its workspace becomes the active one.  Signals
;; `childframe-wm-error' for an unknown id.
;;
;; Function: childframe-wm-window (controller id)
;;;###autoload (autoload 'childframe-wm-window "childframe-wm" nil nil)
;; Return detached public state for window ID, or nil when it is unknown.  The
;; plist carries :id, :title, :workspace, :rect, :maximized, :visible, :state,
;; :close, :dismiss, :dedicated, :keys, :fit, :buffer, :active-tab and :tabs;
;; :visible is nil for a minimized window and for one in a workspace that is not
;; active.  The caller may retain the result.
;;
;; Function: childframe-wm-windows (controller)
;;;###autoload (autoload 'childframe-wm-windows "childframe-wm" nil nil)
;; Return detached public state plists for every window, newest first.  A caller
;; may retain the result.
;;
;; Function: childframe-wm-state (controller)
;;;###autoload (autoload 'childframe-wm-state "childframe-wm" nil nil)
;; Return a detached plist describing the controller: its workspaces, the
;; active one, the window ids in stacking order and the focused id.
;;
;; Variable: childframe-wm-default-controller
;; The controller the interactive commands use.  Nil means they create one on
;; first use, with a single `main' workspace and the `frames' presenter.
;;
;; Function: childframe-wm-open-buffer (buffer)
;;;###autoload (autoload 'childframe-wm-open-buffer "childframe-wm" t)
;; Interactive: show BUFFER in a new window of the default controller and focus
;; it.  Prompts for a buffer.  Returns the window id.
;;
;; Function: childframe-wm-open-file (file)
;;;###autoload (autoload 'childframe-wm-open-file "childframe-wm" t)
;; Interactive: visit FILE and show it in a new window.  Returns the window id.
;;
;; Function: childframe-wm-cycle (&optional n)
;;;###autoload (autoload 'childframe-wm-cycle "childframe-wm" t)
;; Interactive: focus the next window in the stack, N times.  With no window
;; open it does nothing.  Returns the focused id.
;;
;; Function: childframe-wm-nudge ()
;;;###autoload (autoload 'childframe-wm-nudge "childframe-wm" t)
;; Interactive: one arrow key moves the focused window by
;; `childframe-wm-nudge-step' pixels, Shift plus an arrow resizes it.  The
;; prefix stays armed, so the arrows can be held down.
;;
;; Variable: childframe-wm-nudge-step
;; Pixels one arrow key moves or resizes a window.  Defaults to 10.
;;
;; Function: childframe-wm-close-focused ()
;;;###autoload (autoload 'childframe-wm-close-focused "childframe-wm" t)
;; Interactive: close the focused window of the default controller.  Returns
;; non-nil when it closed one.
;;
;; Function: childframe-wm-minimize (controller id)
;; Hide window ID in CONTROLLER and move the focus to the next live window.  The
;; window keeps its record, its content and its place in the stack, so it can be
;; restored.  Returns the id, or nil when ID is not open.
;;
;; Function: childframe-wm-restore (controller id)
;; Show a minimized window ID again and focus it.  `childframe-wm-focus' on a
;; minimized window restores it too.  Returns the id, or nil when ID is not open.
;;
;; Function: childframe-wm-minimize-focused ()
;;;###autoload (autoload 'childframe-wm-minimize-focused "childframe-wm" t)
;; Interactive: minimize the focused window of the default controller.
;;
;; Function: childframe-wm-restore-window ()
;;;###autoload (autoload 'childframe-wm-restore-window "childframe-wm" t)
;; Interactive: pick a minimized window of the default controller and show it
;; again.  Signals a `user-error' when none is minimized.
;;
;; Function: childframe-wm-dock-mode (&optional arg)
;;;###autoload (autoload 'childframe-wm-dock-mode "childframe-wm" nil t)
;; Show one chip per window of the active workspace at the right end of the tab
;; bar.  A click focuses the window and restores it when it is minimized, the
;; middle button closes it.  The chips give way to the real tabs: they take only
;; the space that is left and are dropped from the oldest one in a narrow frame.
;;
;; Function: childframe-wm-dock-tabs ()
;;;###autoload (autoload 'childframe-wm-dock-tabs "childframe-wm" nil nil)
;; The buttons of the dock as `tab-bar-format' entries: one clickable button per
;; window of the active workspace, right aligned, empty when no window is open.
;; A click brings a window back, including a minimized one; the middle button
;; closes it.  `childframe-wm-dock-mode' wires the dock up for you.
;;
;; Function: childframe-wm-dock-labels ()
;;;###autoload (autoload 'childframe-wm-dock-labels "childframe-wm" nil nil)
;; The dock's button labels as one string, without text properties, in the order
;; they are drawn.  Empty when no window is open.
;;
;; Variable: childframe-wm-tile-style
;; How the `tile' layout arranges windows: `master' (oldest on the left, the
;; rest stacked on the right), `grid', or `columns'.  Defaults to `master'.
;;
;; Variable: childframe-wm-master-count
;; How many windows the `master' style keeps in the master column (1).
;;
;; Variable: childframe-wm-master-size
;; Share of the width the master column takes in the `master' style (0.6).
;;
;; Variable: childframe-wm-default-layout
;; Layout a new controller starts in: `tile' (the default), `tree' or
;; `floating'.  `childframe-wm-create' takes `:layout' to override it per
;; controller, and `childframe-wm-set-layout' changes it later.
;;
;; Variable: childframe-wm-tile-gap
;; Visible width of the gutter between two panes and along the frame edges (8).
;; Each pane paints half of it inside its own frame, so no gap is left open for
;; the buffer behind the panes to show through.
;;

;; Function: childframe-wm-palette (&optional frame)
;; Return the palette FRAME paints with, derived from its own theme.  The plist
;; carries `:dark', `:canvas' (the desk panes sit on), `:surface' (a pane
;; body), `:bar' (the title strip), `:line' (the outline), `:ink', `:ink-muted'
;; (a label that is not the current one), `:chips' and `:accent'.  Every value
;; is a #RRGGBB string, so an application drawing its own component on a pane
;; can use the same colours instead of guessing them.
;;
;; Function: childframe-wm-palette-for (background foreground &optional accent)
;; Return a palette for an explicit BACKGROUND and FOREGROUND, ignoring any
;; frame.  Use it to paint a surface of your own in the same language.
;;
;; Function: childframe-wm-palette-contrast (one other)
;; Return the WCAG contrast ratio of two colours, from 1 to 21.  The palette
;; keeps each label at or above 4.5 and body text at or above 7, and this is
;; the function that measures it.
;;
;; Function: childframe-wm-palette-chip (palette index)
;; Return (COLOUR . INK) for chip INDEX of PALETTE, with the ink chosen to read
;; on that chip in that palette.
;;
;; Function: childframe-wm-palette-chip-index (name count)
;; Return the chip number a pane or tab NAME keeps among COUNT chips, so a
;; colour stays with its name instead of moving when its neighbours change.
;;
;; Function: childframe-wm-set-tile-gap (gap)
;; Set the pane gap to GAP pixels for every controller and place the panes
;; again.  Interactive use asks for the number.  Signals `childframe-wm-error'
;; for a negative or non-integer value.  Returns GAP.
;;
;; Function: childframe-wm-set-layout (controller layout)
;; Switch CONTROLLER to LAYOUT: `floating', `tile' or `tree'.  Returns LAYOUT.
;; Tiling places the windows immediately; switching to `tree' preserves an
;; existing split tree when present; leaving tiling keeps the last geometry.
;; Signals `childframe-wm-error' for an unknown layout.
;;
;; Function: childframe-wm-tree-drop (controller dragged target side)
;; Put DRAGGED on SIDE of TARGET and lay the panes out again.  SIDE is `left',
;; `right', `top' or `bottom' and names the half DRAGGED takes; TARGET keeps the
;; other.  Returns the new tree, or nil when the drop cannot be placed.  This is
;; what a drag calls on release, and what a caller uses to arrange panes from
;; Lisp.
;;
;; Function: childframe-wm-move-workspace (controller id workspace)
;; Move pane ID to WORKSPACE.  Returns WORKSPACE.  Signals
;; `childframe-wm-error' for an unknown pane or an unknown workspace; the pane
;; keeps its tabs.
;;
;; Function: childframe-wm-add-workspace (controller name)
;; Add NAME to CONTROLLER's workspaces when it is new, then switch to it.
;; Returns NAME.  Signals `childframe-wm-error' when NAME is not a symbol.
;;
;; Function: childframe-wm-tab-new ()
;; Add a tab to the focused pane showing the buffer it already shows, the way
;; `tab-new' does for a frame.  Returns the new tab.
;;
;; Function: childframe-wm-tab-new-buffer ()
;; Ask for a buffer and show it as a new tab of the focused pane.
;;
;; Function: childframe-wm-tab-add (controller id buffer &optional title)
;; Show BUFFER as a new tab of pane ID and make it the active one.  Returns the
;; tab.  Signals `childframe-wm-error' for an unknown pane or a dead buffer.
;;
;; Function: childframe-wm-tab-select (controller id tab-id)
;; Show tab TAB-ID of pane ID.  Returns the tab, or nil when it is unknown.
;;
;; Function: childframe-wm-tab-next (controller id &optional n)
;; Move N tabs forward in pane ID, backward when N is negative.  The movement
;; wraps.
;;
;; Function: childframe-wm-tab-move (from-controller from-id tab-id to-controller to-id index)
;; Move tab TAB-ID of pane FROM-ID into pane TO-ID at INDEX.  Returns the tab.
;; A pane left with no tab closes.
;;
;; Function: childframe-wm-tab-close (controller id &optional tab-id)
;; Close TAB-ID of pane ID, or the active one.  Closing the last tab closes the
;; pane, because a pane with nothing to show has no reason to stay.
;;
;; Function: childframe-wm-split (controller id side)
;; Split pane ID along SIDE, showing the same buffer in both halves.  SIDE names
;; where the new pane goes.  Returns the new pane's id.  Signals
;; `childframe-wm-error' for an unknown id.
;;
;; Function: childframe-wm-undo (&optional controller)
;; Put the layout back the way it was before the last change.  CONTROLLER
;; defaults to the one whose pane holds the keyboard.  Signals a `user-error'
;; when there is nothing to undo.
;;
;; Function: childframe-wm-drag-report ()
;;;###autoload (autoload 'childframe-wm-drag-report "childframe-wm" t)
;; Show what the last boundary drags did: the layout, the tiled weights, the
;; panes and their rects, and the pointer samples the drag loop received.  It
;; exists for reporting a drag that does nothing, where there is no error to
;; read.
;;
;; Function: childframe-wm-resize-edge (controller id edge pixels)
;; Move the boundary at EDGE of pane ID by PIXELS, following the layout: in a
;; tree or tile arrangement the pane across the boundary takes the difference,
;; so everything stays tiled; a floating pane just changes size.  EDGE is one of
;; `left', `right', `top', `bottom'.  Returns the pane's new rect.
;;
;; Function: childframe-wm-retile (controller)
;; Recompute the geometry under the current layout and return how many windows
;; were placed.  Does nothing while the layout is `floating'.
;;
;; Variable: cfwm-layout-mode-line-map
;; Key map of the mode line's layout indicator; a left click cycles the layout.
;;
;; Function: cfwm-layout-indicator-on ()
;; Show the current layout in the mode line.  `childframe-wm-mode' turns it on.
;;
;; Function: cfwm-layout-indicator-off ()
;; Stop showing it.
;;
;; Function: childframe-wm-layout-cycle ()
;; Switch the active controller to the next layout, in the order
;; `cfwm-layout-cycle' gives, and return it.
;;
;; Function: cfwm-layout-label (layout)
;; Return the name the user sees for LAYOUT: 平铺, 分割 or 浮动.
;;
;; Function: childframe-wm-toggle-layout ()
;;;###autoload (autoload 'childframe-wm-toggle-layout "childframe-wm" t)
;; Interactive: cycle the active controller through `tree', `tile' and `floating'.
;;
;; Function: childframe-wm-swap-master (controller id)
;; Make window ID the first one the `master' style places, so the next retile
;; brings it forward.  Returns ID.
;;
;; Function: childframe-wm-swap-master-focused ()
;;;###autoload (autoload 'childframe-wm-swap-master-focused "childframe-wm" t)
;; Interactive: bring the focused window of the default controller to the master
;; slot.
;;
;; Function: childframe-wm-set-tile-style (style)
;;;###autoload (autoload 'childframe-wm-set-tile-style "childframe-wm" t)
;; Interactive: set `childframe-wm-tile-style' and retile the default
;; controller.
;;
;; Function: childframe-wm-switch-workspace (controller workspace)
;; Make WORKSPACE active: its windows are shown, the others are hidden, and the
;; newest visible window takes the focus.  Returns WORKSPACE.
;;
;; Function: childframe-wm-move (controller id dx dy)
;; Move window ID by DX and DY pixels and return the new rect.
;;
;; Function: childframe-wm-resize (controller id dw dh)
;; Grow window ID by DW and DH pixels and return the new rect.
;;
;; Function: childframe-wm-fit (controller id)
;; Size window ID to its content within the parent frame and return the new
;; rect.  `childframe-wm-open' does it for you when `:fit' is non-nil.
;;
;; Function: childframe-wm-maximize (controller id)
;; Fill the parent frame with window ID, remembering the rect it had.
;;
;; Function: childframe-wm-unmaximize (controller id)
;; Give window ID back the rect it had before it was maximized.
;;
;; Function: childframe-wm-toggle-maximize (controller id)
;; Maximize window ID, or return it to its previous rect when it is maximized.
;;
;; Function: childframe-wm-session (controller)
;; Return a saved form of CONTROLLER's windows: title, workspace, rect,
;; minimized state and the file behind each buffer.
;;
;; Function: childframe-wm-save-session (controller &optional file)
;; Write CONTROLLER's windows to FILE, `childframe-wm-session-file' by default.
;; The default controller saves itself when Emacs exits.
;;
;; Function: childframe-wm-restore-session (&optional file controller)
;;;###autoload (autoload 'childframe-wm-restore-session "childframe-wm" t)
;; Reopen the windows from FILE and return how many came back.  A buffer comes
;; back from its file; a buffer without a file comes back only while it is still
;; alive in the session.
;;
;; Variable: childframe-wm-status-line
;; Non-nil (the default) echoes the focused window's mode line in the echo area
;; when the focus moves, because a child frame has no mode line of its own.
;;
;; Variable: childframe-wm-session-file
;; Where the default controller is saved on exit.
;;
;; Variable: childframe-wm-mode-map
;; Key map of `childframe-wm-mode' (mouse chrome/border bindings and optional
;; home-return remapping; binds no global keyboard prefix by default).
;;
;; Function: childframe-wm-mode (&optional arg)
;;;###autoload (autoload 'childframe-wm-mode "childframe-wm" nil t)
;; Global minor mode that enables pane mouse chrome handling, the layout
;; indicator in the mode line, and `childframe-wm-mode-map'.  Does not bind
;; any global keyboard shortcuts by default; bind individual `childframe-wm-*'
;; commands or bind `childframe-wm-command-map' to your preferred prefix.
;;
;; Variable: childframe-wm-title-style
;; Controls whether panes draw their `tab-line' title strip: `auto' (default)
;; enables it on any graphical display, `ns' and `w32' force it, and nil hides
;; the title row.  A window without a title bar cannot be dragged by its top strip.
;;
;; Error: childframe-wm-error
;; Signal data for an invalid controller operation: unknown window id, invalid
;; close or dismiss policy, a buffer that is not live, or a presenter that
;; refuses to run.
;;
;; Loading this package does not create a frame, a timer or a controller.  A
;; child frame needs a graphical display or Emacs 31's `tty-child-frames'; the
;; `frames' presenter signals `childframe-wm-error' where neither exists, and
;; the `null' presenter always works.



;;; Public interface, continued

;; Function: childframe-wm-tab-by-number(controller id number)
;; Show the NUMBERth tab of pane ID, counting from one.

;; Function: childframe-wm-tab-previous-focused()
;; Move to the previous tab of the focused pane.

;; Function: childframe-wm-tab-next-focused(&optional n)
;; Move to another tab of the focused pane, N steps forward.

;; Function: childframe-wm-tab-close-focused()
;; Close the active tab of the focused pane.

;; Function: childframe-wm-tab-select-focused(number)
;; Show the NUMBERth tab of the focused pane.

;; Function: childframe-wm-rename-workspace(controller from to)
;; Rename workspace FROM to TO in CONTROLLER, taking its panes with it.

;; Function: childframe-wm-rename-current-workspace(name)
;; Rename the active workspace to NAME.

;; Function: childframe-wm-new-workspace(name)
;; Add workspace NAME and switch to it.

;; Function: childframe-wm-tab-goto(number)
;; Show the NUMBERth tab of the focused pane.

;; Function: childframe-wm-move-focused-to-workspace(workspace)
;; Move the focused pane to WORKSPACE.

;; Function: childframe-wm-split-focused(side)
;; Split the focused pane along SIDE.

;; Function: childframe-wm-split-below()
;; Split the focused pane, putting the new pane below it.

;; Function: childframe-wm-split-right()
;; Split the focused pane, putting the new pane to its right.

;; Function: childframe-wm-focus-direction (direction &optional controller)
;; Focus the pane next to the current one in DIRECTION.

;; Function: childframe-wm-focus-left (&optional controller)
;; Focus the pane to the left of the current one.
;;

;; Function: childframe-wm-focus-right (&optional controller)
;; Focus the pane to the right of the current one.
;;

;; Function: childframe-wm-focus-up (&optional controller)
;; Focus the pane above the current one.
;;

;; Function: childframe-wm-focus-down (&optional controller)
;; Focus the pane below the current one.
;;

;; Function: childframe-wm-focus-main-frame()
;; Give the keyboard back to the frame the panes float over, leaving the panes
;; where they are.
;;
;; Function: childframe-wm-home()
;; Leave the panes for the frame they sit on, or come back to them.  From a pane
;; this hides the panes of the active workspace so the frame looks as it did
;; before any pane was opened, and puts the keyboard there; pressing it again
;; restores exactly those panes.  Nothing is closed.  Returns the ids it put
;; away or brought back.

;; Function: childframe-wm-controller()
;; Return the default controller, creating it on first use.

;; Function: childframe-wm-switch-workspace-interactively()
;; Prompt for a workspace of the default controller and switch to it.

;; Function: childframe-wm-toggle-maximize-focused()
;; Maximize the focused window, or give it back its previous size.

;; Function: childframe-wm-move-focused(dx dy)
;; Move the focused window of the default controller by DX and DY pixels.

;; Function: childframe-wm-resize-focused(dw dh)
;; Resize the focused window of the default controller by DW and DH pixels.

;; Variable: childframe-wm-command-map
;; Optional prefix keymap of interactive `childframe-wm-*' commands, unbound by
;; default so users can bind it to their preferred prefix or bind commands
;; individually.
;;
;; Variable: childframe-wm-pane-padding
;; Inner left and right pixel padding (via fringes) inside every pane frame.
;;
;; Variable: childframe-wm-input-style
;; Where a minibuffer prompt opened from a pane appears: `popup' or `parent'.
;;
;; Variable: childframe-wm-input-width-share
;; Fraction of the parent frame's width the centred input popup takes.
;;
;; Variable: childframe-wm-input-min-width
;; Smallest pixel width of the centred input popup.
;;
;; Variable: childframe-wm-input-max-width
;; Largest pixel width of the centred input popup.
;;
;; Variable: childframe-wm-input-lines
;; Minimum candidate rows shown in the centred input popup.
;;
;; Variable: childframe-wm-layout-labels
;; Alist mapping layout symbols (`tree', `tile', `floating') to display strings.
;;
;; Variable: childframe-wm-display-buffer-action
;; How `childframe-wm-display-buffer-mode' shows special buffers opened from a
;; pane: `floating', `split', `tab', or nil.
;;
;; Variable: childframe-wm-display-buffer-regexp
;; Regexp matching buffer names handled by `childframe-wm-display-buffer-mode'.
;;
;; Function: childframe-wm-input-enable ()
;; Enable the centred input popup lifecycle for pane minibuffer prompts.
;;
;; Function: childframe-wm-input-disable ()
;; Disable the centred input popup lifecycle and hide any open popup.
;;
;; Function: childframe-wm-resize-to (controller id sides position)
;; Place the boundaries at SIDES of pane ID under parent pixel POSITION.
;;
;; Function: childframe-wm-tab-close-others-focused ()
;; Close every tab of the focused pane except the active one.
;;
;; Function: childframe-wm-balance (&optional controller)
;; Rebalance split tree ratios or reset tiled boundary weights to equal shares.
;;
;; Function: childframe-wm-delete-workspace (controller workspace &optional target)
;; Delete WORKSPACE from CONTROLLER, moving any of its panes to TARGET.
;;
;; Function: childframe-wm-delete-current-workspace ()
;; Interactive: delete the active workspace, moving its panes to another one.
;;
;; Function: childframe-wm-display-buffer-mode (&optional arg)
;; Global minor mode that routes special `display-buffer' buffers opened from a
;; pane into a visible popup pane, split pane or tab.
;;
;; Function: childframe-wm-quit-popup-window ()
;; Close a transient `display-buffer' popup pane cleanly and restore focus.

;;; Code:

;;;###autoload
(eval-and-compile
  (let ((lisp-dir
         (catch 'found
           (dolist (file (list (bound-and-true-p byte-compile-current-file)
                               (and load-file-name
                                    (not (string-suffix-p ".eln" load-file-name))
                                    load-file-name)
                               (locate-library "childframe-wm")
                               buffer-file-name))
             (when (stringp file)
               (let* ((dir (file-name-directory file))
                      (sub (and dir (expand-file-name "lisp" dir))))
                 (when (and sub
                            (file-directory-p sub)
                            (or (file-exists-p (expand-file-name "childframe-wm.el" dir))
                                (file-exists-p (expand-file-name "childframe-wm.elc" dir))))
                   (throw 'found sub))))))))
    (when lisp-dir
      (add-to-list 'load-path lisp-dir))))

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-theme)
(require 'childframe-wm-title)
(require 'childframe-wm-surface)
(require 'childframe-wm-present)
(require 'childframe-wm-tree)

;;;; Controller

(cl-defstruct (cfwm--controller (:constructor cfwm--controller-create))
  name workspaces active presenter windows stack history parent layout serial
  tree tree-locked tile-weights
  workspace-trees workspace-weights workspace-solo undo-stack)

(defvar cfwm--controllers nil
  "Controllers created in this session.
The gap is one setting for all of them, so changing it has to reach every
controller that is currently drawing panes, not only the one in use.")

(defvar cfwm--suppress-undo nil
  "Non-nil while internal restore or undo operations skip recording undo.")

(defvar cfwm--killing-buffer nil
  "Buffer currently inside `kill-buffer-hook', guarded against recursive kill.")

(defvar cfwm-home-state nil
  "Last trip home state:
\(FRAME CONTROLLER IDS TREE LOCK WEIGHTS FOCUSED WORKSPACE).")

(defcustom childframe-wm-default-layout 'tile
  "How a new controller places the windows it opens.
`tile' arranges them for you, `tree' keeps the splits you make, and `floating'
leaves every window where it was put.  A controller created without a `:layout'
argument uses this value; `childframe-wm-set-layout' changes it afterwards."
  :type '(choice (const :tag "Tiled" tile)
                 (const :tag "Tree of splits" tree)
                 (const :tag "Free placement" floating))
  :group 'childframe-wm)

(cl-defun childframe-wm-create (&key name (workspaces '(main)) (presenter 'frames)
                                     (layout childframe-wm-default-layout))
  "Create a controller whose windows are placed by LAYOUT."
  (let ((spaces workspaces))
    (unless (and (listp spaces) spaces (cl-every #'symbolp spaces)
                 (= (length spaces) (length (delete-dups (copy-sequence spaces)))))
      (signal 'childframe-wm-error (list "workspaces must be a nonempty list of unique symbols" spaces)))
    (let ((controller
           (cfwm--controller-create
      :name (or name "*childframe-wm*")
      :workspaces (copy-sequence spaces)
      :active (car spaces)
      :presenter (cfwm-present-resolve presenter)
      :windows (make-hash-table :test #'eq)
      :stack nil
      :history nil
      ;; The frame a window floats over.  Fixed at creation and always the top
      ;; level one: a child frame, possibly a stale one, would make the next
      ;; window its child and shrink everything that is measured against it.
      :parent (cfwm--top-frame (selected-frame))
      :tile-weights nil
      :layout (progn
                (unless (memq layout '(floating tile tree))
                  (signal 'childframe-wm-error (list "unknown layout" layout)))
                layout)
      :tree nil
      :tree-locked nil
      :workspace-trees (make-hash-table :test #'eq)
      :workspace-weights (make-hash-table :test #'eq)
      :workspace-solo (make-hash-table :test #'eq)
      :undo-stack nil
      :serial 0)))
      (push controller cfwm--controllers)
      ;; the frame knows which controller draws on it, so the taskbar and the
      ;; focused commands find it without being told
      (let ((parent (cfwm--controller-parent controller)))
        (when (cfwm--live-frame-p parent)
          (set-frame-parameter parent 'cfwm-controller controller)))
      controller)))

(defun cfwm--save-workspace-state (controller workspace)
  "Persist CONTROLLER's current tree and tile weights under WORKSPACE."
  (when workspace
    (puthash workspace
             (cons (cfwm--controller-tree controller)
                   (cfwm--controller-tree-locked controller))
             (cfwm--controller-workspace-trees controller))
    (puthash workspace
             (cfwm--controller-tile-weights controller)
             (cfwm--controller-workspace-weights controller))))

(defun cfwm--load-workspace-state (controller workspace)
  "Load WORKSPACE's saved tree and tile weights into CONTROLLER."
  (let ((saved-tree (gethash workspace (cfwm--controller-workspace-trees controller)))
        (saved-weights (gethash workspace (cfwm--controller-workspace-weights controller))))
    (setf (cfwm--controller-tree controller) (car-safe saved-tree)
          (cfwm--controller-tree-locked controller) (cdr-safe saved-tree)
          (cfwm--controller-tile-weights controller) saved-weights)))

(defun cfwm--sync-workspace-visibility (controller)
  "Show non-minimized windows in CONTROLLER's active workspace and hide all others."
  (let ((active (cfwm--controller-active controller))
        (presenter (cfwm--controller-presenter controller)))
    (dolist (window (cfwm--controller-window-list controller))
      (let ((frame (cfwm--window-frame window)))
        (when frame
          (if (and (eq (cfwm--window-workspace window) active)
                   (not (eq (cfwm--window-state window) 'minimized)))
              (cfwm-present-show presenter frame)
            (cfwm-present-hide presenter frame)))))))

(defun cfwm--activate-workspace (controller workspace)
  "Switch CONTROLLER's active workspace to WORKSPACE, keeping per-space layouts."
  (let ((old (cfwm--controller-active controller)))
    (unless (eq old workspace)
      (cfwm--save-workspace-state controller old)
      (setf (cfwm--controller-active controller) workspace)
      (cfwm--load-workspace-state controller workspace)
      (cfwm--sync-workspace-visibility controller))))

(defun cfwm--sync-selected-pane (controller id)
  "Move pane ID to the front of CONTROLLER's focus stack after a pointer click."
  (when (and controller id (cfwm--window-record controller id))
    (setf (cfwm--controller-stack controller)
          (cons id (delq id (cfwm--controller-stack controller)))
          (cfwm--controller-history controller)
          (cons id (delq id (cfwm--controller-history controller))))))

(defun childframe-wm-windows (controller)
  "Return detached public state for every window, newest first."
  (delq nil
        (mapcar (lambda (id)
                  (cfwm--public-window
                   (gethash id (cfwm--controller-windows controller))
                   (cfwm--controller-active controller)))
                (cfwm--controller-stack controller))))

(defun childframe-wm-state (controller)
  "Return a detached description of CONTROLLER."
  (list :name (cfwm--controller-name controller)
        :workspaces (copy-sequence (cfwm--controller-workspaces controller))
        :active (cfwm--controller-active controller)
        :stack (copy-sequence (cfwm--controller-stack controller))
        :layout (cfwm--controller-layout controller)
        :focused (cfwm--focused controller)))

(defun cfwm--stable-windows (controller)
  "Return CONTROLLER's windows in the order they were opened.
A taskbar must not reorder itself when the focus moves: a button that jumps
under the pointer is a button the user misses."
  (sort (copy-sequence (cfwm--controller-window-list controller))
        (lambda (a b) (< (cfwm--window-order a) (cfwm--window-order b)))))

;;;; Windows

(cl-defun childframe-wm-open (controller &key title buffer intent close dismiss dedicated workspace (keys t) fit)
  "Open BUFFER as a floating window and return its id."
  (let* ((id (cfwm--fresh-id controller))
         (previous-active (cfwm--controller-active controller))
         (controller (prog1 controller
                       (setf (cfwm--controller-serial controller)
                             (1+ (cfwm--controller-serial controller)))))
         (window (cfwm--make-window id
                                   (cfwm--controller-workspaces controller)
                                   previous-active
                                   (cfwm--controller-serial controller)
                                   :title title :buffer buffer
                                   :intent intent
                                   :close close :dismiss dismiss :dedicated dedicated
                                   :workspace workspace :keys keys :fit fit)))
    (when (and (consp cfwm-home-state) (eq (nth 1 cfwm-home-state) controller))
      (setq cfwm-home-state nil))
    (let ((target-ws (cfwm--window-workspace window)))
      (unless (eq target-ws previous-active)
        (cfwm--activate-workspace controller target-ws)))
    (puthash id window (cfwm--controller-windows controller))
    (setf (cfwm--controller-stack controller)
          (cons id (cfwm--controller-stack controller)))
    (setf (cfwm--controller-history controller)
          (cons id (cfwm--controller-history controller)))
    (condition-case err
        (setf (cfwm--window-frame window)
              (cfwm-present-open (cfwm--controller-presenter controller)
                                window controller))
      (error
       (cfwm--disarm-dismiss window)
       (remhash id (cfwm--controller-windows controller))
       (setf (cfwm--controller-stack controller)
             (delq id (cfwm--controller-stack controller)))
       (setf (cfwm--controller-history controller)
             (delq id (cfwm--controller-history controller)))
       (unless (eq (cfwm--controller-active controller) previous-active)
         (cfwm--activate-workspace controller previous-active))
       (signal (car err) (cdr err))))
    ;; the pane's buffer answers the pane keys from the moment it exists: a
    ;; batch controller has no frame to do it later, and a real one would
    ;; otherwise wait for the first repaint
    (cfwm--pane-buffer-setup (cfwm--window-buffer window) controller id)
    (when (cfwm--window-fit window)
      (childframe-wm-fit controller id))
    (childframe-wm-retile controller)
    ;; Frames opened hidden in `tile'/`tree' layouts become visible only once
    ;; retiled to their final cell, preventing any open/split flash or jump.
    (let ((frame (cfwm--window-frame window)))
      (when (and (cfwm--live-frame-p frame)
                 (not (frame-visible-p frame))
                 (not (eq (cfwm--window-state window) 'minimized))
                 (eq (cfwm--window-workspace window)
                     (cfwm--controller-active controller)))
        (cfwm-present-show (cfwm--controller-presenter controller) frame)
        (cfwm-present-raise (cfwm--controller-presenter controller) frame)
        (cfwm-surface--title-bar frame)))
    (cfwm--arm-dismiss controller window)
    (cfwm--announce-focus controller)
    (cfwm--refresh-dock)
    id))

(defun childframe-wm-window (controller id)
  "Return detached public state for window ID, or nil."
  (let ((window (cfwm--window-record controller id)))
    (and window (cfwm--public-window window (cfwm--controller-active controller)))))

(defun cfwm--window-record (controller id)
  "Return CONTROLLER's internal record for ID, or nil."
  (gethash id (cfwm--controller-windows controller)))

(declare-function cfwm-surface--release-buffer "childframe-wm-surface" (buffer))

(defun childframe-wm-close (controller id)
  "Close window ID in CONTROLLER.  Return non-nil when it existed."
  (let ((window (gethash id (cfwm--controller-windows controller))))
    (when window
      (cfwm--push-undo controller)
      (let ((presenter (cfwm--controller-presenter controller))
            (frame (cfwm--window-frame window))
            (buffers (delete-dups
                      (delq nil (cons (plist-get (cfwm--window-host window) :buffer)
                                      (mapcar #'cfwm--tab-buffer
                                              (cfwm--window-tabs window)))))))
        (remhash id (cfwm--controller-windows controller))
        (setf (cfwm--controller-stack controller)
              (delq id (cfwm--controller-stack controller)))
        (setf (cfwm--controller-history controller)
              (delq id (cfwm--controller-history controller)))
        (cfwm--disarm-dismiss window)
        (when frame (cfwm-present-close presenter frame))
        (cfwm--release-content window)
        (dolist (buffer buffers)
          (cfwm-surface--release-buffer buffer))
        (cfwm--restore-focus controller)
        (childframe-wm-retile controller)
        (cfwm--refresh-dock)
        t))))

(defun childframe-wm-minimize (controller id)
  "Hide window ID in CONTROLLER and move the focus to the next live window.
Return non-nil when ID existed."
  (let ((window (cfwm--window-record controller id)))
    (when window
      (let ((was-focused (eq id (cfwm--next-live-window controller))))
        (unless (eq (cfwm--window-state window) 'minimized)
          (cfwm--push-undo controller)
          (setf (cfwm--window-state window) 'minimized)
          (let ((frame (cfwm--window-frame window)))
            (when frame
              (cfwm-present-hide (cfwm--controller-presenter controller) frame))))
        ;; A minimized window keeps its record and its place in the stack: only
        ;; closing removes it, so it can always be restored.
        (when was-focused
          (let ((next (cfwm--next-live-window controller)))
            (when next (childframe-wm-focus controller next)))))
      ;; the visible panes divide the area among themselves, so hiding one has
      ;; to place the others again or the survivor keeps the slot it shared
      (childframe-wm-retile controller)
      (cfwm--announce-focus controller)
      (cfwm--refresh-dock)
      id)))

(defun cfwm--clear-home-state (controller)
  "Forget any parked home state belonging to CONTROLLER."
  (when (and (consp cfwm-home-state)
             (eq (nth 1 cfwm-home-state) controller))
    (setq cfwm-home-state nil)))

(defun childframe-wm-restore (controller id)
  "Show a minimized window ID again and focus it.  Return non-nil when it existed."
  (let ((window (cfwm--window-record controller id)))
    (when window
      (cfwm--clear-home-state controller)
      (let ((was-minimized (eq (cfwm--window-state window) 'minimized))
            (frame (cfwm--window-frame window)))
        (setf (cfwm--window-state window) 'normal)
        (when (and was-minimized frame)
          (cfwm-present-show (cfwm--controller-presenter controller) frame)))
      (childframe-wm-retile controller)
      (childframe-wm-focus controller id)
      (cfwm--refresh-dock)
      id)))

(defun childframe-wm-switch-workspace (controller workspace)
  "Make WORKSPACE active, hide the windows of the other ones and focus the newest.
Return WORKSPACE.  Signals `childframe-wm-error' for an unknown workspace."
  (unless (memq workspace (cfwm--controller-workspaces controller))
    (signal 'childframe-wm-error (list "unknown workspace" workspace)))
  (cfwm--clear-home-state controller)
  (cfwm--activate-workspace controller workspace)
  (cfwm--sync-workspace-visibility controller)
  (let ((next (cfwm--focused controller)))
    (when next (childframe-wm-focus controller next)))
  (childframe-wm-retile controller)
  (cfwm--refresh-dock)
  workspace)

(defun cfwm--controller-window-list (controller)
  "Return CONTROLLER's records, newest first."
  (delq nil (mapcar (lambda (id) (gethash id (cfwm--controller-windows controller)))
                    (cfwm--controller-stack controller))))

(declare-function cfwm-surface--pane-mode "childframe-wm-surface" (&optional arg))
(declare-function cfwm-surface--sweep "childframe-wm-surface" ())

(defvar cfwm-surface--controller)
(defvar cfwm-surface--pane-id)

(defun cfwm--pane-buffer-setup (buffer controller id)
  "Make BUFFER behave like pane ID of CONTROLLER.
The pane mode, the grip and the edge handles are buffer-local, so every buffer a
pane shows needs them: the one it opened with and every tab after it.  A pane
with no frame, which is what a batch controller has, gets them too, because the
keys are a property of the buffer rather than of the frame."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq cfwm-surface--controller controller
            cfwm-surface--pane-id id)
      (cfwm-surface--pane-mode 1))))

(defun cfwm--save-tab-view (window)
  "Remember the current point and window-start on WINDOW's active tab."
  (let* ((tab (cfwm--window-active window))
         (buf (and tab (cfwm--tab-buffer tab)))
         (frame (cfwm--window-frame window))
         (root (and (cfwm--live-frame-p frame) (cfwm--live-window frame))))
    (when (and tab (buffer-live-p buf))
      (if (and (window-live-p root) (eq (window-buffer root) buf))
          (setf (cfwm--tab-point tab) (window-point root)
                (cfwm--tab-window-start tab) (window-start root))
        (with-current-buffer buf
          (setf (cfwm--tab-point tab) (point)))))))

(defun cfwm--tab-show (window &optional controller)
  "Show the active tab of WINDOW, or the first one that still has a buffer.
Returns the tab it managed to show, or nil."
  (let* ((candidate (or (cfwm--window-active window)
                        (car (cfwm--window-tabs window))))
         (tab (if (and candidate (buffer-live-p (cfwm--tab-buffer candidate)))
                  candidate
                (cl-find-if (lambda (t0) (buffer-live-p (cfwm--tab-buffer t0)))
                            (cfwm--window-tabs window)))))
    (when (and tab (buffer-live-p (cfwm--tab-buffer tab)))
      (let ((frame (cfwm--window-frame window))
            (buf (cfwm--tab-buffer tab))
            (saved-pt (cfwm--tab-point tab))
            (saved-start (cfwm--tab-window-start tab)))
        (unless (eq (cfwm--window-active-tab window) (cfwm--tab-id tab))
          (setf (cfwm--window-active-tab window) (cfwm--tab-id tab)))
        (if (cfwm--live-frame-p frame)
            (let ((root (cfwm--live-window frame)))
              (when (window-live-p root)
                (unless (eq (window-buffer root) buf)
                  (set-window-buffer root buf))
                (when (integerp saved-pt)
                  (let ((max-pt (with-current-buffer buf (point-max))))
                    (set-window-point root (min (max 1 saved-pt) max-pt))
                    (when (integerp saved-start)
                      (set-window-start root (min (max 1 saved-start) max-pt) t))))))
          (when (integerp saved-pt)
            (with-current-buffer buf
              (goto-char (min (max 1 saved-pt) (point-max))))))
        (cfwm--pane-buffer-setup buf
                                 (or controller
                                     (and (cfwm--live-frame-p frame)
                                          (frame-parameter frame 'cfwm-controller)))
                                 (cfwm--window-id window))
        (setf (cfwm--window-title window) (cfwm--tab-title tab))
        (when (cfwm--live-frame-p frame)
          (set-frame-parameter frame 'cfwm-pane-buffer buf)
          (set-frame-parameter frame 'cfwm-pane-buffer-name (buffer-name buf))
          (cfwm-surface--title-bar frame))
        (cfwm--refresh-dock)
        tab))))

(defun childframe-wm-tab-select (controller id tab-id)
  "Show tab TAB-ID of pane ID.  Returns the tab, or nil when it is unknown."
  (let* ((window (cfwm--window-record controller id))
         (target (and window (cfwm--window-tab window tab-id))))
    (when (and window target (buffer-live-p (cfwm--tab-buffer target)))
      (unless (eq (cfwm--window-active-tab window) tab-id)
        (cfwm--save-tab-view window))
      (when (cfwm--tab-select window tab-id)
        (prog1 (cfwm--tab-show window controller)
          (cfwm--announce-focus controller))))))

(defun childframe-wm-tab-next (controller id &optional n)
  "Move to another tab of pane ID, N steps forward (backward when negative).
The movement wraps, so one key walks the whole strip."
  (let* ((window (cfwm--window-record controller id))
         (tabs (and window (cfwm--window-tabs window))))
    (when (and tabs (cdr tabs))
      (let* ((n (or n 1))
             (ids (mapcar #'cfwm--tab-id tabs))
             (index (or (cl-position (cfwm--window-active-tab window) ids) 0))
             (next (nth (mod (+ index n) (length ids)) ids)))
        (childframe-wm-tab-select controller id next)))))

(defun childframe-wm-tab-by-number (controller id number)
  "Show the NUMBERth tab of pane ID, counting from one."
  (when (and (integerp number) (>= number 1))
    (let* ((window (cfwm--window-record controller id))
           (tabs (and window (cfwm--window-tabs window)))
           (tab (and tabs (nth (1- number) tabs))))
      (when tab
        (childframe-wm-tab-select controller id (cfwm--tab-id tab))))))

(defun childframe-wm-tab-add (controller id buffer &optional title)
  "Add BUFFER as a new tab of pane ID, show it, and return the tab."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (unless (buffer-live-p buffer)
      (signal 'childframe-wm-error (list "buffer is not live" buffer)))
    (cfwm--push-undo controller)
    (cfwm--save-tab-view window)
    (let ((tab (cfwm--tab-add window buffer title)))
      (cfwm--tab-show window controller)
      tab)))

(defun childframe-wm-tab-move (from-controller from-id tab-id to-controller to-id index)
  "Move tab TAB-ID out of pane FROM-ID into pane TO-ID at INDEX.
Within the same pane this reorders the strip; across panes the tab leaves the
source pane and receives a fresh non-colliding id in TO-ID.  A source pane left
with no tab closes.  Returns the tab, or nil when the move cannot happen."
  (let* ((source (cfwm--window-record from-controller from-id))
         (target (cfwm--window-record to-controller to-id))
         (tab (and source (cfwm--window-tab source tab-id)))
         (same (and (eq from-controller to-controller) (eq from-id to-id))))
    (cond
     ((not (and tab target)) nil)
     (same
      (let* ((tabs (cfwm--window-tabs source))
             (old-pos (cl-position tab-id tabs :key #'cfwm--tab-id))
             (others (cl-remove tab-id tabs :key #'cfwm--tab-id))
             ;; Removing the tab shifts indices after `old-pos' down by one, so
             ;; dropping at the insertion marker before tab INDEX lands right
             ;; where the visual bar appeared.
             (adj (if (and old-pos (< old-pos index)) (1- index) index))
             (pos (min (max 0 adj) (length others))))
        (cfwm--push-undo from-controller)
        (cfwm--save-tab-view source)
        (setf (cfwm--window-tabs source)
              (append (cl-subseq others 0 pos) (list tab) (cl-subseq others pos))
              (cfwm--window-active-tab source) tab-id
              (cfwm--window-title source) (cfwm--tab-title tab))
        (cfwm--tab-show source from-controller)
        tab))
     (t
      (cfwm--push-undo from-controller)
      (cfwm--save-tab-view source)
      (cfwm--save-tab-view target)
      (let* ((tabs (cfwm--window-tabs target))
             (pos (min (max 0 index) (length tabs)))
             (new-id (cfwm--fresh-tab-id target))
             (moved (cfwm--tab-create :id new-id
                                      :title (cfwm--tab-title tab)
                                      :buffer (cfwm--tab-buffer tab)
                                      :point (cfwm--tab-point tab)
                                      :mark (cfwm--tab-mark tab)
                                      :window-start (cfwm--tab-window-start tab)))
             ;; `cfwm--tab-remove' keeps the last tab, because a pane with
             ;; nothing to show is closed instead; taking the last tab is that
             ;; case, so it is handled here
             (last (null (cdr (cfwm--window-tabs source)))))
        (unless last (cfwm--tab-remove source tab-id))
        (setf (cfwm--window-tabs target)
              (append (cl-subseq tabs 0 pos) (list moved) (cl-subseq tabs pos))
              (cfwm--window-active-tab target) new-id
              (cfwm--window-title target) (cfwm--tab-title moved))
        (cfwm--tab-show target to-controller)
        ;; a pane left with nothing to show closes: moving its only tab means
        ;; the pane itself has no reason to stay
        (if last
            (let ((cfwm--suppress-undo t))
              (ignore-errors (childframe-wm-close from-controller from-id)))
          (cfwm--tab-show source from-controller))
        (childframe-wm-retile to-controller)
        (cfwm--refresh-dock)
        moved)))))

(defun cfwm--on-kill-buffer ()
  "Remove tabs referencing the buffer being killed so no pane holds dead tabs."
  (let* ((buf (current-buffer))
         (cfwm--killing-buffer buf)
         (cfwm--suppress-undo t))
    (dolist (controller cfwm--controllers)
      (when (cfwm--controller-p controller)
        (dolist (window (copy-sequence (cfwm--controller-window-list controller)))
          (let* ((id (cfwm--window-id window))
                 (tabs (cfwm--window-tabs window))
                 (matching (cl-remove-if-not
                            (lambda (tab) (eq (cfwm--tab-buffer tab) buf))
                            tabs))
                 (surviving (cl-remove-if
                             (lambda (tab)
                               (or (eq (cfwm--tab-buffer tab) buf)
                                   (not (buffer-live-p (cfwm--tab-buffer tab)))))
                             tabs)))
            (when matching
              (cond
               (surviving
                (setf (cfwm--window-tabs window) surviving)
                (unless (cl-find (cfwm--window-active-tab window) surviving
                                 :key #'cfwm--tab-id)
                  (let ((next (car surviving)))
                    (setf (cfwm--window-active-tab window) (cfwm--tab-id next)
                          (cfwm--window-title window) (cfwm--tab-title next))))
                (cfwm--tab-show window controller))
               ((and (cfwm--live-frame-p (cfwm--window-frame window))
                     (frame-visible-p (cfwm--window-frame window)))
                ;; Visible GUI pane's sole buffer: Emacs will switch its window
                ;; to another live buffer and `window-buffer-change-functions'
                ;; will adopt it right away.
                nil)
               (t
                ;; Batch or hidden pane with no remaining live tabs: close it.
                (ignore-errors (childframe-wm-close controller id)))))))))))

(add-hook 'kill-buffer-hook #'cfwm--on-kill-buffer)

(defun childframe-wm-tab-close (controller id &optional tab-id)
  "Close tab TAB-ID of pane ID, or the active one.
Closing the last tab closes the pane, which is what a pane with nothing to show
should do."
  (let* ((window (cfwm--window-record controller id))
         (tab-id (or tab-id (and window (cfwm--window-active-tab window))))
         (tab (and window (cfwm--window-tab window tab-id))))
    (when tab
      (cfwm--push-undo controller)
      (let ((buffer (cfwm--tab-buffer tab)))
        (if (cdr (cfwm--window-tabs window))
            (progn
              (cfwm--tab-remove window tab-id)
              (cfwm--tab-show window controller)
              (cfwm-surface--release-buffer buffer)
              (cfwm--refresh-dock))
          (let ((cfwm--suppress-undo t))
            (childframe-wm-close controller id)))
        buffer))))

(defun childframe-wm-tab-new ()
  "Add a tab to the focused pane showing what it shows now.
This is what `tab-new' does for a frame, and a pane answers the same key the
same way: a second view of the same buffer, not a prompt."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (window (and id (cfwm--window-record controller id)))
         (tab (and window (cfwm--window-active window)))
         (buffer (and tab (cfwm--tab-buffer tab))))
    (if (and id (buffer-live-p buffer))
        (childframe-wm-tab-add controller id buffer
                               (cfwm--tab-title tab))
      (user-error "No pane to add a tab to"))))

(defun childframe-wm-tab-new-buffer ()
  "Ask for a buffer and show it as a new tab of the focused pane."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (name (read-buffer "Buffer for the new tab: " nil t))
         (buffer (and name (get-buffer name))))
    (when (and id (buffer-live-p buffer))
      (childframe-wm-tab-add controller id buffer))))

(defun childframe-wm-tab-previous-focused ()
  "Move to the previous tab of the focused pane."
  (interactive)
  (childframe-wm-tab-next-focused -1))

(defun childframe-wm-tab-next-focused (&optional n)
  "Move to another tab of the focused pane, N steps forward."
  (interactive "p")
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (when id
      (childframe-wm-tab-next controller id n))))

(defun childframe-wm-tab-close-others-focused ()
  "Close every tab of the focused pane except the one being shown.
`C-x t 1' means `tab-close-others' in a frame; inside a pane the frame's own
tabs are not what the user is looking at, so it closes the pane's other tabs."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (window (and id (cfwm--window-record controller id))))
    (when (and window (cdr (cfwm--window-tabs window)))
      (cfwm--push-undo controller)
      (let ((active (cfwm--window-active-tab window))
            (removed nil))
        (dolist (tab (copy-sequence (cfwm--window-tabs window)))
          (unless (eq (cfwm--tab-id tab) active)
            (push (cfwm--tab-buffer tab) removed)
            (cfwm--tab-remove window (cfwm--tab-id tab))))
        (cfwm--tab-select window active)
        (dolist (buf removed)
          (cfwm-surface--release-buffer buf))
        (when (cfwm--live-frame-p (cfwm--window-frame window))
          (cfwm-surface--title-bar (cfwm--window-frame window)))
        (cfwm--refresh-dock)))))

(defun childframe-wm-tab-close-focused ()
  "Close the active tab of the focused pane."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (when id
      (childframe-wm-tab-close controller id))))

(defun childframe-wm-tab-select-focused (number)
  "Show the NUMBERth tab of the focused pane."
  (interactive "nTab number: ")
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (when id
      (childframe-wm-tab-by-number controller id number))))

(defun childframe-wm-rename-workspace (controller from to)
  "Rename workspace FROM to TO in CONTROLLER, taking its panes with it.
Returns TO.  Signals `childframe-wm-error' when FROM is unknown, TO is taken,
or TO is not a symbol: a rename that silently merged two workspaces would lose
the arrangement of one of them."
  (unless (symbolp to)
    (signal 'childframe-wm-error (list "workspace name must be a symbol" to)))
  (unless (memq from (cfwm--controller-workspaces controller))
    (signal 'childframe-wm-error (list "unknown workspace" from)))
  (when (and (not (eq from to))
             (memq to (cfwm--controller-workspaces controller)))
    (signal 'childframe-wm-error (list "workspace already exists" to)))
  (unless (eq from to)
    (cfwm--push-undo controller))
  (setf (cfwm--controller-workspaces controller)
        (mapcar (lambda (name) (if (eq name from) to name))
                (cfwm--controller-workspaces controller)))
  (dolist (window (cfwm--controller-window-list controller))
    (when (eq (cfwm--window-workspace window) from)
      (setf (cfwm--window-workspace window) to)))
  (unless (eq from to)
    (let ((trees (cfwm--controller-workspace-trees controller))
          (weights (cfwm--controller-workspace-weights controller))
          (solos (cfwm--controller-workspace-solo controller)))
      (when-let* ((saved (gethash from trees)))
        (remhash from trees)
        (puthash to saved trees))
      (when-let* ((saved (gethash from weights)))
        (remhash from weights)
        (puthash to saved weights))
      (when-let* ((saved (gethash from solos)))
        (remhash from solos)
        (puthash to saved solos))))
  (when (eq (cfwm--controller-active controller) from)
    (setf (cfwm--controller-active controller) to))
  (cfwm--refresh-dock)
  to)

(defun childframe-wm-rename-current-workspace (name)
  "Rename the active workspace to NAME."
  (interactive
   (let* ((raw (string-trim
                (read-string "New workspace name: "
                             (symbol-name (cfwm--controller-active
                                           (cfwm--active-controller)))))))
     (when (string-empty-p raw)
       (user-error "Workspace name cannot be empty"))
     (list (intern raw))))
  (let* ((controller (cfwm--active-controller))
         (from (cfwm--controller-active controller))
         (target (cond
                  ((symbolp name)
                   (when (string-empty-p (string-trim (symbol-name name)))
                     (user-error "Workspace name cannot be empty"))
                   name)
                  ((stringp name)
                   (let ((trimmed (string-trim name)))
                     (when (string-empty-p trimmed)
                       (user-error "Workspace name cannot be empty"))
                     (intern trimmed)))
                  (t (signal 'childframe-wm-error
                             (list "workspace name must be a symbol" name))))))
    (childframe-wm-rename-workspace controller from target)
    (childframe-wm-retile controller)))

(defun childframe-wm-new-workspace (name)
  "Add workspace NAME and switch to it."
  (interactive "sNew workspace name: ")
  (let* ((trimmed (string-trim (if (symbolp name) (symbol-name name) (format "%s" name))))
         (controller (cfwm--active-controller)))
    (when (string-empty-p trimmed)
      (user-error "Workspace name cannot be empty"))
    (childframe-wm-add-workspace controller (intern trimmed))
    (childframe-wm-retile controller)))

(defun childframe-wm-delete-workspace (controller workspace &optional target)
  "Delete WORKSPACE from CONTROLLER, moving any of its panes to TARGET.
TARGET defaults to the first remaining workspace.  Signals `childframe-wm-error'
when WORKSPACE is unknown, TARGET is invalid, or WORKSPACE is the last one."
  (let ((spaces (cfwm--controller-workspaces controller)))
    (unless (memq workspace spaces)
      (signal 'childframe-wm-error (list "unknown workspace" workspace)))
    (let ((remaining (delq workspace (copy-sequence spaces))))
      (unless remaining
        (signal 'childframe-wm-error
                (list "cannot delete the only workspace" workspace)))
      (let ((dest (or target (car remaining))))
        (unless (memq dest remaining)
          (signal 'childframe-wm-error (list "unknown target workspace" dest)))
        (cfwm--push-undo controller)
        (cfwm--clear-home-state controller)
        (let ((cfwm--suppress-undo t))
          (dolist (window (copy-sequence (cfwm--controller-window-list controller)))
            (when (eq (cfwm--window-workspace window) workspace)
              (childframe-wm-move-workspace controller (cfwm--window-id window) dest))))
        (when (eq (cfwm--controller-active controller) workspace)
          (cfwm--activate-workspace controller dest))
        (setf (cfwm--controller-workspaces controller) remaining)
        (remhash workspace (cfwm--controller-workspace-trees controller))
        (remhash workspace (cfwm--controller-workspace-weights controller))
        (remhash workspace (cfwm--controller-workspace-solo controller))
        (cfwm--sync-workspace-visibility controller)
        (childframe-wm-retile controller)
        (let ((next (cfwm--focused controller)))
          (when next (childframe-wm-focus controller next)))
        (cfwm--refresh-dock)
        dest))))

(defun childframe-wm-delete-current-workspace ()
  "Delete the active workspace, migrating any of its panes to another workspace."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (ws (cfwm--controller-active controller))
         (spaces (cfwm--controller-workspaces controller))
         (count (length (seq-filter
                         (lambda (w) (eq (cfwm--window-workspace w) ws))
                         (cfwm--controller-window-list controller)))))
    (unless (cdr spaces)
      (user-error "只有一个工作区，无法删除"))
    (when (or (= count 0)
              (y-or-n-p (format "删除工作区 %s（其中 %d 个窗格将移至相邻工作区）? "
                                ws count)))
      (let ((dest (childframe-wm-delete-workspace controller ws)))
        (message "已删除工作区 %s，当前工作区：%s" ws dest)
        dest))))

(defun childframe-wm-tab-goto (number)
  "Show the NUMBERth tab of the focused pane.
When invoked via a digit key 1..9, jumps directly to that tab without prompting."
  (interactive
   (list (if (and (characterp last-command-event)
                  (<= ?1 last-command-event ?9))
             (- last-command-event ?0)
           (read-number "Tab number: "))))
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id (user-error "No pane is focused"))
    (childframe-wm-tab-by-number controller id number)))

(defun childframe-wm-move-workspace (controller id workspace)
  "Move pane ID to WORKSPACE and lay the rest out again.
A pane that leaves takes its tabs with it; its frame hides when leaving the
active workspace (and shows when entering it), and the layout closes up."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (unless (memq workspace (cfwm--controller-workspaces controller))
      (signal 'childframe-wm-error (list "unknown workspace" workspace)))
    (let ((old-ws (cfwm--window-workspace window)))
      (unless (eq old-ws workspace)
        (cfwm--push-undo controller)
        (setf (cfwm--window-workspace window) workspace)
        (let ((frame (cfwm--window-frame window))
              (active (cfwm--controller-active controller)))
          (when frame
            (cond
             ((and (eq workspace active)
                   (not (eq (cfwm--window-state window) 'minimized)))
              (cfwm-present-show (cfwm--controller-presenter controller) frame))
             ((not (eq workspace active))
              (cfwm-present-hide (cfwm--controller-presenter controller) frame)))))
        (let ((tree (cfwm--controller-tree controller)))
          (when tree
            (let* ((ids (mapcar #'cfwm--window-id (cfwm--layout-windows controller)))
                   (kept (cfwm-tree--keep tree ids)))
              (setf (cfwm--controller-tree controller) kept
                    (cfwm--controller-tree-locked controller) (and kept t)))))
        ;; drop any stale entry for ID from the target workspace's saved tree
        ;; before appending it
        (let* ((trees (cfwm--controller-workspace-trees controller))
               (dest (gethash workspace trees)))
          (when (car-safe dest)
            (let ((cleaned (cfwm-tree--without (car dest) id)))
              (puthash workspace
                       (cons (cfwm-tree--append cleaned id) (cdr dest))
                       trees))))
        (when (eq old-ws (cfwm--controller-active controller))
          (cfwm--restore-focus controller))
        (childframe-wm-retile controller)
        (cfwm--refresh-dock)))
    workspace))

(defun childframe-wm-move-focused-to-workspace (workspace)
  "Move the focused pane to WORKSPACE."
  (interactive
   (list (intern (completing-read "Workspace: "
                                  (mapcar #'symbol-name
                                          (cfwm--controller-workspaces
                                           (cfwm--active-controller)))
                                  nil t))))
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id (user-error "No pane is focused"))
    (childframe-wm-move-workspace controller id workspace)))

(defun childframe-wm-add-workspace (controller name)
  "Add NAME to CONTROLLER's workspaces if it is new, and switch to it.
Returns NAME.  Signals `childframe-wm-error' when NAME is not a symbol, which
is what keeps a typo from silently making a second workspace that looks the
same."
  (unless (symbolp name)
    (signal 'childframe-wm-error (list "workspace name must be a symbol" name)))
  (unless (memq name (cfwm--controller-workspaces controller))
    (setf (cfwm--controller-workspaces controller)
          (append (cfwm--controller-workspaces controller) (list name))))
  (childframe-wm-switch-workspace controller name)
  name)

(defun childframe-wm-move (controller id dx dy)
  "Move window ID in CONTROLLER by DX and DY pixels.  Return its new rect."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let* ((rect (cfwm--window-rect window))
           (area (cfwm--usable-area controller))
           (moved (list (max (nth 0 area) (+ (nth 0 rect) dx))
                        (max (nth 1 area) (+ (nth 1 rect) dy))
                        (nth 2 rect) (nth 3 rect))))
      (setf (cfwm--window-saved window) nil)
      (setf (cfwm--window-rect window) moved)
      (let ((frame (cfwm--window-frame window)))
        (when frame
          (cfwm-present-move (cfwm--controller-presenter controller) frame moved)))
      moved)))

(defun childframe-wm-resize (controller id dw dh)
  "Grow window ID in CONTROLLER by DW and DH pixels.  Return its new rect."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let* ((rect (cfwm--window-rect window))
           (parent (cfwm--parent-frame controller id))
           (min-width (* 12 (frame-char-width parent)))
           (min-height (* 5 (frame-char-height parent)))
           (sized (list (nth 0 rect) (nth 1 rect)
                        (max min-width (+ (nth 2 rect) dw))
                        (max min-height (+ (nth 3 rect) dh)))))
      (setf (cfwm--window-saved window) nil)
      (setf (cfwm--window-rect window) sized)
      (let ((frame (cfwm--window-frame window)))
        (when frame
          (cfwm-present-resize (cfwm--controller-presenter controller) frame sized)))
      sized)))

(defun childframe-wm-maximize (controller id)
  "Fill the parent frame with window ID and remember the previous rect."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (unless (cfwm--window-saved window)
      (cfwm--push-undo controller)
      (let* ((full (cfwm--usable-area controller)))
        (setf (cfwm--window-saved window) (copy-sequence (cfwm--window-rect window)))
        (setf (cfwm--window-rect window) full)
        (let ((frame (cfwm--window-frame window)))
          (when frame
            (cfwm-present-move (cfwm--controller-presenter controller) frame full)))))
    (childframe-wm-focus controller id)))

(defun childframe-wm-unmaximize (controller id)
  "Return window ID to the rect it had before it was maximized."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (when (cfwm--window-saved window)
      (cfwm--push-undo controller)
      (let ((saved (cfwm--window-saved window)))
        (setf (cfwm--window-rect window) saved)
        (setf (cfwm--window-saved window) nil)
        (let ((frame (cfwm--window-frame window)))
          (when frame
            (cfwm-present-move (cfwm--controller-presenter controller) frame saved)))
        (childframe-wm-focus controller id)
        saved))))

(defun childframe-wm-fit (controller id)
  "Size window ID to its content, within the parent frame's usable area.
Return the new rect.  Useful after the buffer grew, or for a window opened with
`:fit' non-nil.  The width follows the longest line (including pane fringe
padding and border) and the height the number of lines, bounded by the usable
area and by a usable minimum."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let* ((frame (cfwm--window-frame window))
           (parent (cfwm--parent-frame controller id))
           (area (cfwm--usable-area controller))
           (max-w (max 80 (nth 2 area)))
           (max-h (max 80 (nth 3 area)))
           (rect (cfwm--window-rect window))
           (buffer (cfwm--window-buffer window)))
      (if (not (buffer-live-p buffer))
          rect
        (let* ((char-width (frame-char-width parent))
               (line-height (frame-char-height parent))
               (padding (+ (* 2 (max 0 childframe-wm-pane-padding)) 2))
               (content (with-current-buffer buffer
                          (save-excursion
                            (goto-char (point-min))
                            (let ((lines 0) (width 0))
                              (while (and (not (eobp)) (< lines 400))
                                (setq width (max width (string-pixel-width
                                                        (buffer-substring
                                                         (line-beginning-position)
                                                         (line-end-position)))))
                                (setq lines (1+ lines))
                                (forward-line 1))
                              (list width lines)))))
               (text-width (car content))
               (text-lines (cadr content))
               (width (max (* 24 char-width)
                           (min max-w
                                (+ text-width padding (* 3 char-width)))))
               (header (let ((win (and (framep frame) (cfwm--live-window frame))))
                         (if (window-live-p win)
                             (+ (window-tab-line-height win)
                                (window-header-line-height win))
                           0)))
               (height (max (* 8 line-height)
                            (min max-h
                                 (+ (* text-lines line-height) header
                                    (* 2 line-height)))))
               (sized (list (nth 0 rect) (nth 1 rect) width height)))
          (setf (cfwm--window-rect window) sized)
          (when (framep frame)
            (cfwm-present-resize (cfwm--controller-presenter controller) frame sized))
          sized)))))

(defun childframe-wm-toggle-maximize (controller id)
  "Maximize window ID, or return it to its previous rect when it is maximized."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (if (cfwm--window-saved window)
        (childframe-wm-unmaximize controller id)
      (childframe-wm-maximize controller id))))

(defun cfwm--top-frame (&optional frame)
  "Return the top level frame above FRAME."
  (let ((frame (or frame (selected-frame))))
    (while (and (cfwm--live-frame-p frame) (frame-parent frame))
      (setq frame (frame-parent frame)))
    (if (cfwm--live-frame-p frame)
        frame
      (or (cl-find-if (lambda (candidate) (null (frame-parent candidate)))
                      (frame-list))
          (selected-frame)))))

(defun cfwm--parent-frame (controller id)
  "Return the frame window ID floats over."
  (ignore id)
  (or (cfwm--controller-parent controller)
      (selected-frame)))


;;;; Layouts

(defcustom childframe-wm-tile-style 'master
  "How the `tile' layout arranges the visible windows.
`master' puts the oldest window in a column on the left and stacks the rest on
the right; `grid' uses a square grid; `columns' splits the frame into equal
columns."
  :type '(choice (const :tag "Master and stack" master)
                 (const :tag "Grid" grid)
                 (const :tag "Columns" columns))
  :group 'childframe-wm)

(defcustom childframe-wm-master-count 1
  "How many windows the `master' tile style keeps in the master column."
  :type 'integer
  :group 'childframe-wm)

(defcustom childframe-wm-master-size 0.6
  "Share of the width the master column takes in the `master' tile style."
  :type 'float
  :group 'childframe-wm)

(defcustom childframe-wm-tile-gap 8
  "Pixels of the parent frame visible between two panes and along its edges.
The number is what a person sees: each pane paints half of it along its own
edges, so the frame behind the panes stays covered and the gap is the same on a
seam and at the edge.  Change it while the window manager runs with
`childframe-wm-set-tile-gap'."
  :type 'integer
  :group 'childframe-wm)

(defun cfwm--usable-area (controller)
  "Return the rectangle child frames may cover on CONTROLLER's parent.
Positions are relative to the frame's inner origin.  The tab bar, the menu bar,
the bottom mode line and the single-line echo area stay outside the usable area.
Transient multi-line echo expansions (such as Eldoc or multi-line messages) are
added back so panes never bounce when moving the cursor or clicking."
  (let* ((parent (cfwm--parent-frame controller nil))
         (root (frame-root-window parent))
         (edges (window-pixel-edges root))
         (root-bottom (nth 3 edges))
         ;; Only reserve the mode-line height of a non-minibuffer window at the
         ;; bottom edge of PARENT; never subtract `header-line' or `tab-line'
         ;; from the bottom height, which would leave an empty band above the
         ;; parent's mode line.
         (bottom-win (or (cl-find-if
                          (lambda (w)
                            (and (window-live-p w)
                                 (not (window-minibuffer-p w))
                                 (= (nth 3 (window-pixel-edges w)) root-bottom)))
                          (window-list parent 'no-minibuf))
                         (car (window-list parent 'no-minibuf))))
         (mb (minibuffer-window parent))
         ;; `(+ (nth 3 edges) (window-pixel-height mb))' is the constant bottom
         ;; of PARENT's window area regardless of whether the echo area shows
         ;; an empty line, a taller CJK message (e.g. "只显示当前窗格") or a
         ;; multi-line ElDoc block, so panes never bounce by even 1 pixel.
         (stable-bottom
          (if (and (window-live-p mb)
                   (eq (window-frame mb) parent))
              (- (+ root-bottom (window-pixel-height mb))
                 (frame-char-height parent))
            root-bottom))
         (bottom-chrome (if (window-live-p bottom-win)
                            (window-mode-line-height bottom-win)
                          0)))
    (list (nth 0 edges)
          (nth 1 edges)
          (- (nth 2 edges) (nth 0 edges))
          (max 80 (- stable-bottom (nth 1 edges) bottom-chrome)))))

(defun cfwm--tile-area (controller)
  "Return the rectangle the tiles may use on CONTROLLER's parent frame."
  (cfwm--usable-area controller))

(defconst cfwm--min-pane 40
  "Smallest width a pane may be dragged down to, in pixels.")

(defconst cfwm--min-row 24
  "Smallest height a pane may be dragged down to, in pixels.")

(defun cfwm--tile-row-counts (style count)
  "Return how many rows each column of a STYLE arrangement of COUNT panes holds.
An empty arrangement has no columns, which is not the same as one empty column:
the caller would otherwise ask for a list of negative length."
  (when (> count 0)
    (pcase style
      ('columns (make-list count 1))
      ('grid (let ((cols (ceiling (sqrt count))))
               (cl-loop for c below cols
                        collect (cl-loop for i below count
                                         when (= (mod i cols) c)
                                         count i))))
      (_ (let ((mcount (max 1 (min (max 1 childframe-wm-master-count)
                                   (max 1 (1- count))))))
           (if (= count 1)
               '(1)
             (list mcount (- count mcount))))))))

(defun cfwm--tile-column-shares (style count)
  "Return the STYLE arrangement's default column widths for COUNT panes."
  (pcase style
    ('columns (make-list count (/ 1.0 (max 1 count))))
    ('grid (let ((cols (ceiling (sqrt (max 1 count)))))
             (make-list cols (/ 1.0 cols))))
    (_ (cond ((= count 1) '(1.0))
             ;; two panes have no master to be smaller than: an even split is
             ;; what a first split should look like
             ((= count 2) '(0.5 0.5))
             (t (let ((share (max 0.1 (min 0.9 (float childframe-wm-master-size)))))
                  (list share (- 1.0 share))))))))

(defun cfwm--cuts (origin total shares)
  "Return the interior cut positions SHARES put in a run of TOTAL at ORIGIN.
The last pane closes the run, so the result has one entry fewer than SHARES: the
outer edges belong to the arrangement, not to a pair of panes."
  (let ((offset origin)
        (out nil))
    (dolist (share (butlast shares))
      (setq offset (+ offset (round (* total share))))
      (push offset out))
    (nreverse out)))

(defun cfwm--tile-shape-derive (style count area)
  "Return the boundaries a fresh STYLE arrangement of COUNT panes has in AREA.
Boundaries are absolute pixels, which is what makes a drag land exactly where
the pointer is: a share is rounded at every step and drifts away from the hand."
  (let* ((left (nth 0 area))
         (top (nth 1 area))
         (width (nth 2 area))
         (height (nth 3 area))
         (rows (cfwm--tile-row-counts style count)))
    (list :style style :area area
          :x (cfwm--cuts left width (cfwm--tile-column-shares style count))
          :y (mapcar (lambda (n) (cfwm--cuts top height (make-list n (/ 1.0 (max 1 n)))))
                     rows))))

(defun cfwm--tile-shape-fits-p (shape style count)
  "Return non-nil when SHAPE describes a STYLE arrangement of COUNT panes."
  (and (listp shape)
       (eq (plist-get shape :style) style)
       ;; a column of N panes has N-1 interior cuts, not N
       (equal (mapcar #'length (plist-get shape :y))
              (mapcar #'1- (cfwm--tile-row-counts style count)))
       (= (length (plist-get shape :x))
          (1- (length (cfwm--tile-column-shares style count))))))

(defun cfwm--tile-shape-scale (shape area)
  "Return SHAPE's boundaries moved to AREA, keeping their proportions.
The frame can be resized while panes are open; the arrangement the user built
then covers the new area instead of staying at the old pixel offsets."
  (let* ((old (plist-get shape :area))
         (old-left (nth 0 old))
         (old-top (nth 1 old))
         (old-width (max 1 (nth 2 old)))
         (old-height (max 1 (nth 3 old)))
         (left (nth 0 area))
         (top (nth 1 area))
         (width (nth 2 area))
         (height (nth 3 area))
         (move-x (lambda (x)
                   (+ left (round (* width (/ (float (- x old-left)) old-width))))))
         (move-y (lambda (y)
                   (+ top (round (* height (/ (float (- y old-top)) old-height)))))))
    (list :style (plist-get shape :style) :area area
          :x (mapcar move-x (plist-get shape :x))
          :y (mapcar (lambda (cuts) (mapcar move-y cuts)) (plist-get shape :y)))))

(defun cfwm--tile-shape (controller count)
  "Return the boundaries of CONTROLLER's tiled arrangement of COUNT panes.
A shape the user has dragged is kept and scaled to the area it sits in; a shape
the current panes no longer fit is derived from the style again."
  (let* ((style (if (eq (cfwm--controller-layout controller) 'tree)
                    'master
                  childframe-wm-tile-style))
         (area (cfwm--tile-area controller))
         (shape (cfwm--controller-tile-weights controller)))
    (if (cfwm--tile-shape-fits-p shape style count)
        (cfwm--tile-shape-scale shape area)
      (cfwm--tile-shape-derive style count area))))

(defun cfwm--cells-from-shape (shape)
  "Return the rectangles SHAPE describes, in pane order."
  (let* ((area (plist-get shape :area))
         (left (nth 0 area))
         (top (nth 1 area))
         (right (+ left (nth 2 area)))
         (bottom (+ top (nth 3 area)))
         (xs (append (plist-get shape :x) (list right)))
         (cuts (plist-get shape :y))
         (cells nil)
         (x0 left))
    (dolist (x xs)
      (let ((y0 top))
        (dolist (y (append (car cuts) (list bottom)))
          (push (list x0 y0 (- x x0) (- y y0)) cells)
          (setq y0 y)))
      (setq x0 x)
      (setq cuts (cdr cuts)))
    (nreverse cells)))

(defun cfwm--tile-boundaries (shape axis)
  "Return the interior boundary positions of SHAPE on AXIS."
  (if (eq axis 'x) (plist-get shape :x) (car (plist-get shape :y))))

(defun cfwm--tile-nearest (positions value tolerance)
  "Return the index of the POSITIONS entry nearest VALUE, or nil if none is near.
TOLERANCE is how far a pane's painted edge may sit from the boundary: the half
gutter it gives up on that side, plus rounding."
  (let ((best nil)
        (closest tolerance))
    (cl-loop for position in positions
             for index from 0
             for distance = (abs (- position value))
             when (< distance closest)
             do (setq closest distance best index))
    best))

(defun cfwm--tile-column-at (shape x)
  "Return the index of the column SHAPE puts X in."
  (let* ((area (plist-get shape :area))
         (left (nth 0 area))
         (right (+ left (nth 2 area)))
         (edges (append (plist-get shape :x) (list right))))
    (cl-loop for c below (length edges)
             for start = (if (= c 0) left (nth (1- c) edges))
             for end = (nth c edges)
             when (and (<= start x) (< x end))
             return c)))

(defun cfwm--tile-set-boundary (shape axis index coordinate &optional column)
  "Return SHAPE with boundary INDEX on AXIS placed at COORDINATE.
When AXIS is `y', COLUMN picks which column's horizontal cuts are adjusted
(defaulting to 0).  The panes either side trade the space they meet over, and
each keeps at least the minimum size, so the arrangement still fills the area."
  (let* ((col (or column 0))
         (all-y (plist-get shape :y))
         (positions (if (eq axis 'x)
                        (copy-sequence (plist-get shape :x))
                      (and (>= col 0) (< col (length all-y))
                           (copy-sequence (nth col all-y)))))
         (area (plist-get shape :area))
         (origin (if (eq axis 'x) (nth 0 area) (nth 1 area)))
         (total (if (eq axis 'x) (nth 2 area) (nth 3 area)))
         (minimum (if (eq axis 'x) cfwm--min-pane cfwm--min-row)))
    (when (and positions (>= index 0) (< index (length positions)))
      (let* ((low (+ (if (> index 0) (nth (1- index) positions) origin) minimum))
             (high (- (if (< (1+ index) (length positions))
                          (nth (1+ index) positions)
                        (+ origin total))
                      minimum)))
        (when (<= low high)
          (let ((value (max low (min high (round coordinate)))))
            (unless (equal value (nth index positions))
              (setf (nth index positions) value)
              (if (eq axis 'x)
                  (setf (plist-get shape :x) positions)
                (let ((updated (copy-sequence all-y)))
                  (setf (nth col updated) positions
                        (plist-get shape :y) updated))))))))
    shape))

(defun cfwm--tile-seam (controller id edge)
  "Return (AXIS INDEX SHAPE COLUMN POSITION) for the boundary at EDGE of pane ID.
An outer edge has no seam: moving it would tear the arrangement away from the
area it fills, so it stays put."
  (let* ((windows (cfwm--layout-windows controller))
         (count (length windows))
         (window (cfwm--window-record controller id))
         (rect (and window (not (cfwm--window-popup window))
                    (cfwm--window-rect window)))
         (shape (cfwm--tile-shape controller count))
         (area (plist-get shape :area))
         (outer (max 0 (- childframe-wm-tile-gap 1)))
         (tolerance (max 6 (+ 3 (/ childframe-wm-tile-gap 2)))))
    (when (and rect (> count 1))
      (let* ((area-left (nth 0 area))
             (area-top (nth 1 area))
             (area-right (+ area-left (nth 2 area)))
             (area-bottom (+ area-top (nth 3 area)))
             (r-left (nth 0 rect))
             (r-top (nth 1 rect))
             (r-right (+ r-left (nth 2 rect)))
             (r-bottom (+ r-top (nth 3 rect)))
             (is-outer (pcase edge
                         ('left (<= (- r-left area-left) (+ outer 2)))
                         ('right (<= (- area-right r-right) (+ outer 2)))
                         ('top (<= (- r-top area-top) (+ outer 2)))
                         ('bottom (<= (- area-bottom r-bottom) (+ outer 2))))))
        (unless is-outer
          (pcase edge
            ((or 'left 'right)
             (let* ((value (if (eq edge 'right) r-right r-left))
                    (index (cfwm--tile-nearest (cfwm--tile-boundaries shape 'x)
                                               value tolerance)))
               (when index
                 (list 'x index shape nil (nth index (plist-get shape :x))))))
            ((or 'top 'bottom)
             (let* ((value (if (eq edge 'bottom) r-bottom r-top))
                    (column (cfwm--tile-column-at shape r-left))
                    (positions (and column (nth column (plist-get shape :y))))
                    (index (and positions
                                (cfwm--tile-nearest positions value tolerance))))
               (when index
                 (list 'y index shape column (nth index positions)))))))))))

(defun cfwm--visible-windows (controller)
  "Return the windows of CONTROLLER that are visible in the active workspace."
  (seq-filter (lambda (window)
                (and (not (eq (cfwm--window-state window) 'minimized))
                     (eq (cfwm--window-workspace window)
                         (cfwm--controller-active controller))))
              (cfwm--stable-windows controller)))

(defun cfwm--layout-windows (controller)
  "Return visible windows participating in `tile'/`tree' layout (excluding popups)."
  (seq-filter (lambda (window) (not (cfwm--window-popup window)))
              (cfwm--visible-windows controller)))

(defun cfwm--inset (cells area)
  "Return CELLS, which tile AREA, moved in so every seam and edge equals the gap.
A seam is shared by two panes, so each gives up half of it less its own border;
an edge belongs to one pane, which gives up the whole gap less that border.
Computing both halves once keeps an odd gap odd instead of losing a pixel on
every seam.  The gaps land on the mat, never on the frame behind the panes."
  (let* ((border 1)
         (inner (max 0 (- childframe-wm-tile-gap (* 2 border))))
         (lo (/ inner 2))
         (hi (- inner lo))
         (outer (max 0 (- childframe-wm-tile-gap border)))
         (left (nth 0 area))
         (top (nth 1 area))
         (right (+ left (nth 2 area)))
         (bottom (+ top (nth 3 area))))
    (mapcar
     (lambda (cell)
       (let* ((x (nth 0 cell))
              (y (nth 1 cell))
              (w (nth 2 cell))
              (h (nth 3 cell))
              (x1 (+ x w))
              (y1 (+ y h))
              (xl (cond ((<= x left) outer) ((< x right) lo) (t 0)))
              (xr (cond ((>= x1 right) outer) ((> x1 left) hi) (t 0)))
              (yt (cond ((<= y top) outer) ((< y bottom) lo) (t 0)))
              (yb (cond ((>= y1 bottom) outer) ((> y1 top) hi) (t 0))))
         ;; a clamped minimum wider than its own cell would make two panes
         ;; overlap, so the cell itself is the only floor
         (list (+ x xl) (+ y yt)
               (max 1 (- w xl xr))
               (max 1 (- h yt yb)))))
     cells)))

(defun cfwm--seam-inset ()
  "Return (LO . HI): the pixels a pane gives up on each side of an inner seam.
Both halves are computed from one number so an odd gap stays odd, the same rule
`cfwm--inset' paints with."
  (let* ((inner (max 0 (- childframe-wm-tile-gap 2)))
         (lo (/ inner 2)))
    (cons lo (- inner lo))))

(defun cfwm--seam-of-edge (edge painted)
  "Return the seam PAINTED, a visible edge at EDGE, really is.
A pane stops short of the seam it shares, so the visible edge and the boundary
the layout stores are a few pixels apart.  A drag reports what the user sees, so
the seam is derived from it: without this every drag would shift the boundary by
that half gutter the moment it started."
  (let ((inset (cfwm--seam-inset)))
    (pcase edge
      ((or 'right 'bottom) (+ painted (cdr inset)))
      (_ (- painted (car inset))))))

(defun cfwm--painted-of-edge (edge seam)
  "Return the visible edge at EDGE for SEAM, the inverse of `cfwm--seam-of-edge'."
  (let ((inset (cfwm--seam-inset)))
    (pcase edge
      ((or 'right 'bottom) (- seam (cdr inset)))
      (_ (+ seam (car inset))))))

(defun cfwm--painted-position (controller id edge)
  "Return where EDGE of pane ID is drawn, in screen pixels.
Tiled and tree panes stop short of the seam they share; a floating pane owns
its own rectangle, so there the drawn edge is the stored one."
  (if (memq (cfwm--controller-layout controller) '(tile tree))
      (cfwm--painted-of-edge edge (cfwm--seam-position controller id edge))
    (cfwm--boundary-position
     (cfwm--window-rect (cfwm--window-record controller id)) edge)))

(defun cfwm--tile-rects (controller windows)
  "Return (ID . RECT) for WINDOWS of CONTROLLER under its layout.
The rectangles tile the area with no space between them: every pane paints
`childframe-wm-tile-gap' of its own surface along its edges, so the gutter is
drawn rather than left open."
  (let* ((area (cfwm--tile-area controller))
         ;; the shape is stored as it is used: the arrangement then knows which
         ;; area it describes, and a later command can tell that the frame grew
         ;; or a dock appeared under it instead of leaving the panes a few pixels
         ;; where they were
         (shape (cfwm--tile-shape controller (length windows)))
         (cells (progn
                  (setf (cfwm--controller-tile-weights controller) shape)
                  (cfwm--inset (cfwm--cells-from-shape shape) area))))
    (cl-loop for window in windows
             for cell in cells
             collect (cons (cfwm--window-id window) cell))))

(defun cfwm--tree-rects (controller windows)
  "Return (ID . RECT) for WINDOWS of CONTROLLER under its split tree.
The leaf IDs returned by `cfwm-tree--rects' are preserved directly so reordering
panes by drag-and-drop always moves the dragged pane into its new slot."
  (let* ((area (cfwm--tile-area controller))
         (left (nth 0 area))
         (top (nth 1 area))
         (ids (mapcar #'cfwm--window-id windows))
         (tree (progn
                 (setf (cfwm--controller-tree controller)
                       (if (and (cfwm--controller-tree-locked controller)
                                (cfwm--controller-tree controller))
                           (cfwm-tree--adjust (cfwm--controller-tree controller) ids)
                         (cfwm-tree--build ids)))
                 (cfwm--controller-tree controller)))
         (raw (cfwm-tree--rects tree left top (nth 2 area) (nth 3 area)))
         (leaf-ids (mapcar #'car raw))
         (cells (cfwm--inset (mapcar #'cdr raw) area)))
    (cl-loop for id in leaf-ids
             for cell in cells
             collect (cons id cell))))

(defun childframe-wm-set-tile-gap (gap)
  "Set the gutter between panes to GAP pixels and place them again.
Each pane paints half of it, so the panes sit edge to edge and the frame behind
them stays covered.  Passing 0 falls back to the smallest padding that still
separates two panes.  Returns GAP."
  (interactive (list (read-number "Pane gap in pixels: " childframe-wm-tile-gap)))
  (unless (and (integerp gap) (>= gap 0))
    (signal 'childframe-wm-error (list "gap must be a whole number of pixels" gap)))
  (setq childframe-wm-tile-gap gap)
  (dolist (controller cfwm--controllers)
    (unless (eq (cfwm--controller-layout controller) 'floating)
      (childframe-wm-retile controller)))
  (message "窗格间隙 %d px" gap)
  gap)

(defun cfwm--present-mat (controller)
  "Give CONTROLLER's panes the surface they sit on, or take it away.
Only a presenter that draws real frames needs it, and only an arrangement of
panes needs it: a floating window is a window on a desktop, a tiled pane is part
of a panel grid whose gaps must show one deliberate colour."
  (when (eq (cfwm--controller-presenter controller) 'frames)
    (let* ((parent (cfwm--controller-parent controller))
           (area (and (memq (cfwm--controller-layout controller) '(tile tree))
                      (cfwm--visible-windows controller)
                      (cfwm--usable-area controller)))
           (shared (cl-find-if
                    (lambda (other)
                      (and (not (eq other controller))
                           (eq (cfwm--controller-parent other) parent)
                           (cfwm--visible-windows other)))
                    cfwm--controllers)))
      ;; another controller drawing on the same frame still needs the surface,
      ;; so an empty one takes the mat away only when it is alone there
      (unless (and (null area) shared)
        (cfwm-surface--mat-fit parent area)))))

(defun cfwm--tree-node-bounds (node target x y width height)
  "Return un-inset (X Y WIDTH HEIGHT) for split TARGET within NODE."
  (cond
   ((null node) nil)
   ((eq node target) (list x y width height))
   ((cfwm-tree--leaf-p node) nil)
   (t
    (let* ((ratio (cfwm-tree--ratio node))
           (h (eq (cfwm-tree--axis node) 'h))
           (length (if h width height))
           (share (max cfwm-tree--minimum
                       (min (- length cfwm-tree--minimum)
                            (round (* length ratio)))))
           (share (if (< (- length cfwm-tree--minimum) cfwm-tree--minimum)
                      (/ length 2)
                    share)))
      (if h
          (or (cfwm--tree-node-bounds (cfwm-tree--first node) target x y share height)
              (cfwm--tree-node-bounds (cfwm-tree--second node) target
                                      (+ x share) y (- width share) height))
        (or (cfwm--tree-node-bounds (cfwm-tree--first node) target x y width share)
            (cfwm--tree-node-bounds (cfwm-tree--second node) target
                                    x (+ y share) width (- height share))))))))

(defun cfwm--tree-set-ratio (node target ratio)
  "Return NODE with TARGET's ratio set to RATIO.
The splits are compared by structure rather than by identity: both children are
unique, so the pair identifies the node."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node) node)
   ((and (equal (cfwm-tree--first node) (cfwm-tree--first target))
         (equal (cfwm-tree--second node) (cfwm-tree--second target)))
    (cfwm-tree--split (cfwm-tree--axis node) ratio
                      (cfwm-tree--first node) (cfwm-tree--second node)))
   (t (cfwm-tree--split
       (cfwm-tree--axis node) (cfwm-tree--ratio node)
       (cfwm--tree-set-ratio (cfwm-tree--first node) target ratio)
       (cfwm--tree-set-ratio (cfwm-tree--second node) target ratio)))))

(defun childframe-wm-drag-report ()
  "Show what the last drags did, for reporting a drag that does nothing.
A drag that neither moves a boundary nor reports an error leaves nothing to
inspect, so every sample of the last drag is kept and shown here."
  (interactive)
  (let ((controller (cfwm--active-controller)))
    (with-current-buffer (get-buffer-create "*childframe-wm drag report*")
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "layout: %s  style: %s  gap: %d\n"
                        (cfwm-layout-label (cfwm--controller-layout controller))
                        childframe-wm-tile-style childframe-wm-tile-gap))
        (insert (format "weights: %S\n" (cfwm--controller-tile-weights controller)))
        (insert (format "panes: %S\n"
                        (mapcar (lambda (w)
                                  (cons (cfwm--window-title w) (cfwm--window-rect w)))
                                (cfwm--visible-windows controller))))
        (insert (format "drag active: %S  trace: %d samples\n"
                        cfwm-drag--active (length cfwm-drag--trace)))
        (dolist (entry (reverse (seq-take cfwm-drag--trace 20)))
          (insert (format "  %S\n" entry))))
      (goto-char (point-min))
      (display-buffer (current-buffer)))))

(defun cfwm--boundary-position (rect edge)
  "Return the screen coordinate of RECT's EDGE on that edge's axis."
  (pcase edge
    ('left (nth 0 rect))
    ('right (+ (nth 0 rect) (nth 2 rect)))
    ('top (nth 1 rect))
    ('bottom (+ (nth 1 rect) (nth 3 rect)))))

(defun cfwm--axis-of (edge)
  "Return `x' for a left or right EDGE, `y' for a top or bottom one."
  (if (memq edge '(left right)) 'x 'y))

(defun cfwm--floating-resized-rect (rect sides x y)
  "Return RECT with the edges in SIDES dragged to X and Y.
A floating pane owns its rectangle, so only the dragged edges move, and the
minimum size keeps the pointer from folding the rectangle over itself."
  (let ((left (nth 0 rect))
        (top (nth 1 rect))
        (right (+ (nth 0 rect) (nth 2 rect)))
        (bottom (+ (nth 1 rect) (nth 3 rect))))
    (when (memq 'left sides)
      (setq left (min (round x) (- right cfwm--min-pane))))
    (when (memq 'right sides)
      (setq right (max (round x) (+ left cfwm--min-pane))))
    (when (memq 'top sides)
      (setq top (min (round y) (- bottom cfwm--min-row))))
    (when (memq 'bottom sides)
      (setq bottom (max (round y) (+ top cfwm--min-row))))
    (list left top (- right left) (- bottom top))))

(defun cfwm--tile-resize-to (controller id sides position)
  "Place the tile boundaries at SIDES of pane ID at POSITION.
Each boundary is set to where the pointer is, so a drag lands exactly there and
the panes either side trade the space; a dropped pointer sample costs nothing,
because the next one states the position again."
  (let* ((windows (cfwm--layout-windows controller))
         (shape (cfwm--tile-shape controller (length windows)))
         (before (copy-tree shape))
         (x (car position))
         (y (cdr position)))
    (dolist (side sides)
      (let ((seam (cfwm--tile-seam controller id side)))
        (when seam
          (cfwm--tile-set-boundary shape (nth 0 seam) (nth 1 seam)
                                   (cfwm--seam-of-edge side
                                                       (if (eq (nth 0 seam) 'x) x y))
                                   (nth 3 seam)))))
    ;; a sample that asks for the boundary it already has must not repaint: the
    ;; window server is the expensive part of a drag, and a slow sample would
    ;; otherwise queue another, and another
    (unless (equal before shape)
      (setf (cfwm--controller-tile-weights controller) shape)
      (childframe-wm-retile controller))
    (cfwm--window-rect (cfwm--window-record controller id))))

(defun cfwm--tree-set-boundary (controller id edge coordinate)
  "Move the tree divider on EDGE of pane ID to seam COORDINATE.
Walks the ancestor chain via `cfwm-tree--edge-split' so outer dividers of
nested layouts (such as the centre seam of a 2x2 grid) move smoothly too.
Returns the new ratio, or nil when EDGE is an outer boundary."
  (let* ((tree (cfwm--controller-tree controller))
         (split (cfwm-tree--edge-split tree id edge))
         (area (and split (cfwm--tile-area controller)))
         (bounds (and split
                      (cfwm--tree-node-bounds tree split
                                              (nth 0 area) (nth 1 area)
                                              (nth 2 area) (nth 3 area)))))
    (when bounds
      (let* ((horizontal (eq (cfwm-tree--axis split) 'h))
             (begin (if horizontal (nth 0 bounds) (nth 1 bounds)))
             (extent (if horizontal (nth 2 bounds) (nth 3 bounds))))
        (when (> extent 0)
          (let ((ratio (max 0.12 (min 0.88 (/ (float (- coordinate begin)) extent)))))
            (unless (equal ratio (cfwm-tree--ratio split))
              (setf (cfwm--controller-tree controller)
                    (cfwm--tree-set-ratio tree split ratio)
                    (cfwm--controller-tree-locked controller) t)
              ratio)))))))

(defun cfwm--tree-resize-to (controller id sides position)
  "Place the split boundaries at SIDES of pane ID at POSITION."
  (let ((before (cfwm--controller-tree controller)))
    (dolist (side sides)
      (cfwm--tree-set-boundary
       controller id side
       (cfwm--seam-of-edge side
                           (if (eq (cfwm--axis-of side) 'x)
                               (car position)
                             (cdr position)))))
    (unless (equal before (cfwm--controller-tree controller))
      (childframe-wm-retile controller)))
  (cfwm--window-rect (cfwm--window-record controller id)))

(defun childframe-wm-resize-to (controller id sides position)
  "Put the boundaries at SIDES of pane ID under POSITION, a screen point.
This is the only resize entry: the pointer says where the boundary belongs and
the layout derives every rectangle from that, so the panes around it always
follow and a drag cannot leave the arrangement with a hole.  SIDES is one edge
or two for a corner.  Returns the pane's rect."
  (let* ((window (cfwm--window-record controller id))
         (sides (if (listp sides) sides (list sides))))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (pcase (if (cfwm--window-popup window)
               'floating
             (cfwm--controller-layout controller))
      ('floating
       (let* ((old (cfwm--window-rect window))
              (rect (cfwm--floating-resized-rect old sides
                                                 (car position) (cdr position)))
              (frame (cfwm--window-frame window)))
         (unless (equal old rect)
           (setf (cfwm--window-saved window) nil
                 (cfwm--window-rect window) rect)
           (when (framep frame)
             (cfwm-present-move (cfwm--controller-presenter controller) frame rect)))
         rect))
      ('tile (cfwm--tile-resize-to controller id sides position))
      (_ (cfwm--tree-resize-to controller id sides position)))))

(defun cfwm--tile-seam-position (controller id edge)
  "Return where the tile boundary at EDGE of pane ID really is, in pixels."
  (or (nth 4 (cfwm--tile-seam controller id edge))
      (cfwm--boundary-position (cfwm--window-rect (cfwm--window-record controller id))
                               edge)))

(defun cfwm--tree-seam-position (controller id edge)
  "Return where the tree boundary at EDGE of pane ID really is, in pixels."
  (let* ((tree (cfwm--controller-tree controller))
         (split (cfwm-tree--edge-split tree id edge))
         (area (and split (cfwm--tile-area controller)))
         (bounds (and split
                      (cfwm--tree-node-bounds tree split
                                              (nth 0 area) (nth 1 area)
                                              (nth 2 area) (nth 3 area)))))
    (when bounds
      (let* ((horizontal (eq (cfwm-tree--axis split) 'h))
             (begin (if horizontal (nth 0 bounds) (nth 1 bounds)))
             (extent (if horizontal (nth 2 bounds) (nth 3 bounds))))
        (+ begin (round (* extent (cfwm-tree--ratio split))))))))

(defun cfwm--has-seam-p (controller id edge)
  "Return non-nil when EDGE of pane ID is a movable interior seam."
  (pcase (cfwm--controller-layout controller)
    ('floating t)
    ('tile (and (cfwm--tile-seam controller id edge) t))
    (_ (and (cfwm-tree--edge-split (cfwm--controller-tree controller) id edge) t))))

(defun cfwm--seam-position (controller id edge)
  "Return where the boundary at EDGE of pane ID really is, in screen pixels.
The painted rectangle stops half a gutter short of the seam, so a keyboard step
measured from the paint would lose that half gutter every time it is pressed."
  (pcase (cfwm--controller-layout controller)
    ('floating (cfwm--boundary-position (cfwm--window-rect
                                         (cfwm--window-record controller id))
                                        edge))
    ('tile (cfwm--tile-seam-position controller id edge))
    (_ (or (cfwm--tree-seam-position controller id edge)
           (cfwm--boundary-position (cfwm--window-rect
                                     (cfwm--window-record controller id))
                                    edge)))))

(defun childframe-wm-resize-edge (controller id edge pixels)
  "Move the boundary at EDGE of pane ID by PIXELS.
The keyboard asks in steps, so the step becomes the position the boundary should
reach and is handed to `childframe-wm-resize-to': one path decides every layout.
Returns the rect the pane ends with."
  (let* ((window (cfwm--window-record controller id))
         (rect (and window (cfwm--window-rect window)))
         ;; the keyboard steps from the visible edge, the same place the pointer
         ;; reports, so both paths move the boundary by the pixels asked for
         (current (and rect (cfwm--painted-position controller id edge)))
         (axis (cfwm--axis-of edge)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (childframe-wm-resize-to controller id (list edge)
                             (cons (if (eq axis 'x) (+ current pixels) (nth 0 rect))
                                   (if (eq axis 'y) (+ current pixels) (nth 1 rect))))))

(defun cfwm--frame-matches-p (frame rect)
  "Return non-nil when FRAME already occupies RECT.
A drag asks for a new size on every pointer sample, and the window server may
coalesce or drop those requests; a retile that trusted its own record would then
leave the pane at its old size while the record claims the new one, which is a
hole in the arrangement that never heals."
  (and (cfwm--live-frame-p frame)
       (equal (frame-position frame) (cons (nth 0 rect) (nth 1 rect)))
       (= (frame-pixel-width frame) (nth 2 rect))
       (= (frame-pixel-height frame) (nth 3 rect))))

(defun childframe-wm-retile (controller)
  "Recompute the geometry of CONTROLLER's windows under its layout.
Does nothing while the layout is `floating'.  Transient popup panes keep their
floating geometry above the tiled arrangement.  Returns the number of windows
it placed."
  (cfwm--present-mat controller)
  (when (memq (cfwm--controller-layout controller) '(tile tree))
    (let* ((tiled (cfwm--layout-windows controller))
           (rects (if (eq (cfwm--controller-layout controller) 'tree)
                      (cfwm--tree-rects controller tiled)
                    (cfwm--tile-rects controller tiled))))
      (dolist (cell rects)
        (let* ((id (car cell))
               (rect (cdr cell))
               (window (cfwm--window-record controller id)))
          (when window
            ;; the record is not the evidence: a pane whose frame fell behind a
            ;; dropped resize still says it is placed, and the arrangement would
            ;; keep a gap where that pane should be
            (unless (and (equal rect (cfwm--window-rect window))
                         (or (not (eq (cfwm--controller-presenter controller) 'frames))
                             (cfwm--frame-matches-p (cfwm--window-frame window) rect)))
              (setf (cfwm--window-rect window) rect)
              (setf (cfwm--window-saved window) nil)
              (let ((frame (cfwm--window-frame window)))
                (when (framep frame)
                  (cfwm-present-move (cfwm--controller-presenter controller)
                                     frame rect)))))))
      (length rects))))

(defun cfwm--ensure-tree-layout (controller)
  "Put CONTROLLER into the tree layout when it is not already.
A split arrangement is what the tree layout is; leaving the controller in
`floating' would accept the drop and then place nothing, because that layout has
no tree to place from."
  (unless (eq (cfwm--controller-layout controller) 'tree)
    (setf (cfwm--controller-layout controller) 'tree)))

(defun cfwm--set-controller-tree (controller tree &optional locked)
  "Store TREE and LOCKED flag on CONTROLLER."
  (setf (cfwm--controller-tree controller) tree
        (cfwm--controller-tree-locked controller) locked))

(defun childframe-wm-tree-drop (controller dragged target side)
  "Release DRAGGED on TARGET's SIDE and lay the panes out again.
Returns the new tree.  TARGET keeps the half the preview left uncovered."
  (let* ((ids (mapcar #'cfwm--window-id (cfwm--layout-windows controller)))
         (tree (or (cfwm--controller-tree controller) (cfwm-tree--build ids)))
         (placed (cfwm-tree--split-at tree target dragged side))
         (axis (if (memq side '(left right)) 'h 'v))
         (placed (when placed (cfwm-tree--balance-axis placed axis))))
    (when placed
      ;; Push undo BEFORE switching layout so `C-c w u' can restore `tile'.
      (cfwm--push-undo controller)
      (cfwm--ensure-tree-layout controller)
      (setf (cfwm--controller-tree controller) placed
            (cfwm--controller-tree-locked controller) t)
      (childframe-wm-retile controller))
    (cfwm--controller-tree controller)))

(defvar cfwm-undo-limit 20
  "How many layout changes the undo history keeps per controller.")

(defun cfwm--copy-hash-table (table)
  "Return a shallow copy of hash table TABLE with copied values."
  (let ((copy (make-hash-table :test (hash-table-test table))))
    (maphash (lambda (k v) (puthash k (copy-tree v) copy)) table)
    copy))

(defun cfwm--push-undo (controller)
  "Remember CONTROLLER's layout, workspaces, panes and tabs before they change.
Snapshots are stored per controller and work in every layout (`tile', `tree'
and `floating')."
  (unless cfwm--suppress-undo
    (let* ((snapshot
            (list :layout (cfwm--controller-layout controller)
                  :tile-style childframe-wm-tile-style
                  :workspaces (copy-sequence (cfwm--controller-workspaces controller))
                  :active (cfwm--controller-active controller)
                  :stack (copy-sequence (cfwm--controller-stack controller))
                  :history (copy-sequence (cfwm--controller-history controller))
                  :focused (cfwm--focused controller)
                  :tree (copy-tree (cfwm--controller-tree controller))
                  :tree-locked (cfwm--controller-tree-locked controller)
                  :tile-weights (copy-tree (cfwm--controller-tile-weights controller))
                  :workspace-trees (cfwm--copy-hash-table
                                    (cfwm--controller-workspace-trees controller))
                  :workspace-weights (cfwm--copy-hash-table
                                      (cfwm--controller-workspace-weights controller))
                  :workspace-solo (cfwm--copy-hash-table
                                   (cfwm--controller-workspace-solo controller))
                  :ids (mapcar #'cfwm--window-id (cfwm--stable-windows controller))
                  :windows
                  (mapcar (lambda (window)
                            (list :id (cfwm--window-id window)
                                  :order (cfwm--window-order window)
                                  :title (cfwm--window-title window)
                                  :workspace (cfwm--window-workspace window)
                                  :rect (copy-sequence (cfwm--window-rect window))
                                  :saved (copy-sequence (cfwm--window-saved window))
                                  :state (cfwm--window-state window)
                                  :close (cfwm--window-close window)
                                  :dismiss (cfwm--window-dismiss window)
                                  :dedicated (cfwm--window-dedicated window)
                                  :keys (cfwm--window-keys window)
                                  :fit (cfwm--window-fit window)
                                  :popup (cfwm--window-popup window)
                                  :active-tab (cfwm--window-active-tab window)
                                  :tabs (mapcar #'copy-cfwm--tab
                                                (cfwm--window-tabs window))))
                          (cfwm--stable-windows controller))))
           (stack (cons snapshot (cfwm--controller-undo-stack controller))))
      (when (> (length stack) cfwm-undo-limit)
        (setq stack (cl-subseq stack 0 cfwm-undo-limit)))
      (setf (cfwm--controller-undo-stack controller) stack))))

(defun childframe-wm-undo (&optional controller)
  "Put the layout back the way it was before the last change.
CONTROLLER defaults to the one whose pane holds the keyboard."
  (interactive)
  (let* ((controller (or controller (cfwm--active-controller)))
         (stack (cfwm--controller-undo-stack controller)))
    (if (null stack)
        (user-error "Nothing to undo")
      (let* ((cfwm--suppress-undo t)
             (snapshot (car stack))
             (known (plist-get snapshot :ids))
             (presenter (cfwm--controller-presenter controller)))
        (setf (cfwm--controller-undo-stack controller) (cdr stack))
        (cfwm--clear-home-state controller)
        (when (plist-get snapshot :workspaces)
          (setf (cfwm--controller-workspaces controller)
                (copy-sequence (plist-get snapshot :workspaces))))
        (when (plist-get snapshot :tile-style)
          (setq childframe-wm-tile-style (plist-get snapshot :tile-style)))
        ;; close any panes added after the snapshot
        (dolist (window (cfwm--controller-window-list controller))
          (unless (memq (cfwm--window-id window) known)
            (ignore-errors (childframe-wm-close controller (cfwm--window-id window)))))
        ;; restore existing panes or reopen panes that were closed (if buffers live)
        (dolist (entry (plist-get snapshot :windows))
          (let* ((id (plist-get entry :id))
                 (window (cfwm--window-record controller id))
                 (live-tabs (cl-remove-if-not
                             (lambda (tab) (buffer-live-p (cfwm--tab-buffer tab)))
                             (plist-get entry :tabs))))
            (cond
             (window
              (let ((prev-state (cfwm--window-state window))
                    (want-state (plist-get entry :state)))
                (setf (cfwm--window-workspace window) (plist-get entry :workspace)
                      (cfwm--window-rect window) (copy-sequence (plist-get entry :rect))
                      (cfwm--window-saved window) (copy-sequence (plist-get entry :saved))
                      (cfwm--window-order window) (plist-get entry :order)
                      (cfwm--window-popup window) (plist-get entry :popup)
                      (cfwm--window-state window) want-state)
                (when live-tabs
                  (let* ((wanted-tab (plist-get entry :active-tab))
                         (active (if (cl-find wanted-tab live-tabs :key #'cfwm--tab-id)
                                     wanted-tab
                                   (cfwm--tab-id (car live-tabs)))))
                    (setf (cfwm--window-tabs window) (mapcar #'copy-cfwm--tab live-tabs)
                          (cfwm--window-active-tab window) active
                          (cfwm--window-title window)
                          (cfwm--tab-title (cfwm--window-active window)))))
                (when (and (cfwm--window-frame window) (not (eq prev-state want-state)))
                  (if (eq want-state 'minimized)
                      (cfwm-present-hide presenter (cfwm--window-frame window))
                    (cfwm-present-show presenter (cfwm--window-frame window))))))
             (live-tabs
              (let* ((first-tab (car live-tabs))
                     (reopened
                      (cfwm--window-create
                       :id id
                       :order (plist-get entry :order)
                       :title (cfwm--tab-title first-tab)
                       :host (list :buffer (cfwm--tab-buffer first-tab))
                       :keys (plist-get entry :keys)
                       :fit (plist-get entry :fit)
                       :popup (plist-get entry :popup)
                       :close (plist-get entry :close)
                       :dismiss (plist-get entry :dismiss)
                       :dedicated (plist-get entry :dedicated)
                       :workspace (plist-get entry :workspace)
                       :rect (copy-sequence (plist-get entry :rect))
                       :saved (copy-sequence (plist-get entry :saved))
                       :state (plist-get entry :state)
                       :tabs (mapcar #'copy-cfwm--tab live-tabs)
                       :active-tab (let ((wanted (plist-get entry :active-tab)))
                                     (if (cl-find wanted live-tabs :key #'cfwm--tab-id)
                                         wanted
                                       (cfwm--tab-id first-tab))))))
                (setf (cfwm--window-title reopened)
                      (cfwm--tab-title (cfwm--window-active reopened)))
                (puthash id reopened (cfwm--controller-windows controller))
                (setf (cfwm--controller-stack controller)
                      (cons id (cfwm--controller-stack controller))
                      (cfwm--controller-history controller)
                      (cons id (cfwm--controller-history controller)))
                (setf (cfwm--window-frame reopened)
                      (cfwm-present-open presenter reopened controller))
                (cfwm--pane-buffer-setup (cfwm--window-buffer reopened) controller id))))))
        ;; Restore focus stack and history order for surviving windows.
        (let ((live-set (cfwm--controller-windows controller)))
          (when (plist-get snapshot :stack)
            (setf (cfwm--controller-stack controller)
                  (cl-remove-if-not (lambda (wid) (gethash wid live-set))
                                    (copy-sequence (plist-get snapshot :stack)))))
          (when (plist-get snapshot :history)
            (setf (cfwm--controller-history controller)
                  (cl-remove-if-not (lambda (wid) (gethash wid live-set))
                                    (copy-sequence (plist-get snapshot :history))))))
        (setf (cfwm--controller-layout controller) (plist-get snapshot :layout)
              (cfwm--controller-active controller) (plist-get snapshot :active)
              (cfwm--controller-workspace-trees controller)
              (cfwm--copy-hash-table (plist-get snapshot :workspace-trees))
              (cfwm--controller-workspace-weights controller)
              (cfwm--copy-hash-table (plist-get snapshot :workspace-weights))
              (cfwm--controller-workspace-solo controller)
              (if (hash-table-p (plist-get snapshot :workspace-solo))
                  (cfwm--copy-hash-table (plist-get snapshot :workspace-solo))
                (make-hash-table :test #'eq))
              (cfwm--controller-tile-weights controller)
              (copy-tree (plist-get snapshot :tile-weights)))
        (let* ((ids (mapcar #'cfwm--window-id (cfwm--layout-windows controller)))
               (kept (cfwm-tree--keep (plist-get snapshot :tree) ids)))
          (setf (cfwm--controller-tree controller) kept
                (cfwm--controller-tree-locked controller)
                (and kept (plist-get snapshot :tree-locked))))
        (cfwm--sync-workspace-visibility controller)
        (dolist (window (cfwm--controller-window-list controller))
          (ignore-errors (cfwm--tab-show window controller))
          (when (and (or (eq (cfwm--controller-layout controller) 'floating)
                         (cfwm--window-popup window))
                     (cfwm--window-frame window))
            (cfwm-present-move presenter (cfwm--window-frame window)
                               (cfwm--window-rect window))))
        (childframe-wm-retile controller)
        (let ((focus-id (or (let ((f (plist-get snapshot :focused)))
                              (and f
                                   (let ((w (cfwm--window-record controller f)))
                                     (and w
                                          (eq (cfwm--window-workspace w)
                                              (cfwm--controller-active controller))
                                          (not (eq (cfwm--window-state w) 'minimized))
                                          f))))
                            (cfwm--focused controller))))
          (when focus-id
            (childframe-wm-focus controller focus-id)))
        (cfwm--refresh-dock)
        (message "Layout undone")))))

(defun childframe-wm-split (controller id side)
  "Split pane ID along SIDE, showing the active tab's buffer in both halves.
SIDE is `left', `right', `top' or `bottom' and names where the new pane goes.
This is what a window split means here: a pane holds exactly one window, so a
split makes a second pane and hands its geometry to the layout."
  (unless (memq side '(left right top bottom))
    (signal 'childframe-wm-error (list "unknown split side" side)))
  (let ((record (cfwm--window-record controller id)))
    (unless record
      (signal 'childframe-wm-error (list "unknown window" id)))
    (cfwm--push-undo controller)
    (let* ((old-ids (mapcar #'cfwm--window-id (cfwm--layout-windows controller)))
           (base-tree (or (cfwm--controller-tree controller)
                          (cfwm-tree--build old-ids)))
           (buf (cfwm--window-buffer record)))
      (cfwm--ensure-tree-layout controller)
      (let* ((new-id (childframe-wm-open controller
                                         :title (cfwm--window-title record)
                                         :buffer buf
                                         :workspace (cfwm--window-workspace record)))
             (placed (cfwm-tree--split-at base-tree id new-id side))
             (axis (if (memq side '(left right)) 'h 'v)))
        (when placed
          (setf (cfwm--controller-tree controller)
                (cfwm-tree--balance-axis placed axis)
                (cfwm--controller-tree-locked controller) t))
        (childframe-wm-retile controller)
        new-id))))

(defun childframe-wm-split-focused (side)
  "Split the focused pane along SIDE."
  (interactive
   (list (intern (completing-read "Side: " '("left" "right" "top" "bottom") nil t))))
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id
      (user-error "No pane to split"))
    (childframe-wm-split controller id side)))

(defun childframe-wm-split-below ()
  "Split the focused pane, putting the new pane below it."
  (interactive)
  (childframe-wm-split-focused 'bottom))

(defun childframe-wm-split-right ()
  "Split the focused pane, putting the new pane to its right."
  (interactive)
  (childframe-wm-split-focused 'right))

(defun cfwm--rect-centre (rect)
  "Return the centre of RECT as a cons."
  (cons (+ (nth 0 rect) (/ (nth 2 rect) 2))
        (+ (nth 1 rect) (/ (nth 3 rect) 2))))

(defun childframe-wm-focus-direction (direction &optional controller)
  "Focus the pane next to the current one in DIRECTION.
DIRECTION is `left', `right', `up' or `down'.  Panes that overlap the current
pane on the perpendicular axis are preferred so navigating in asymmetric
layouts never jumps diagonally into an unrelated column or row; scattered
floating panes fall back to a 45-degree directional cone.  CONTROLLER defaults
to the one the keyboard is in."
  (interactive
   (list (intern (completing-read "Direction: "
                                  '("left" "right" "up" "down") nil t))))
  (let* ((controller (or controller (cfwm--active-controller)))
         (current (cfwm--current-pane controller))
         (record (and current (cfwm--window-record controller current)))
         (rect (and record (cfwm--window-rect record))))
    (unless rect
      (user-error "No pane is focused"))
    (let* ((horizontal (memq direction '(left right)))
           (c-left (nth 0 rect)) (c-top (nth 1 rect))
           (c-right (+ c-left (nth 2 rect))) (c-bottom (+ c-top (nth 3 rect)))
           (centre (cfwm--rect-centre rect))
           (cx (car centre)) (cy (cdr centre))
           (best-overlap nil) (best-overlap-dist most-positive-fixnum)
           (best-cone nil) (best-cone-dist most-positive-fixnum))
      (dolist (window (cfwm--visible-windows controller))
        (when (and (cfwm--window-keys window)
                   (not (eq (cfwm--window-id window) current)))
          (let* ((other (cfwm--window-rect window))
                 (o-left (nth 0 other)) (o-top (nth 1 other))
                 (o-right (+ o-left (nth 2 other))) (o-bottom (+ o-top (nth 3 other)))
                 (oc (cfwm--rect-centre other))
                 (dx (- (car oc) cx))
                 (dy (- (cdr oc) cy))
                 (along (pcase direction
                          ('left (- dx))
                          ('right dx)
                          ('up (- dy))
                          ('down dy)))
                 (across (if horizontal (abs dy) (abs dx)))
                 (cross-overlap (if horizontal
                                    (and (< o-top c-bottom) (> o-bottom c-top))
                                  (and (< o-left c-right) (> o-right c-left))))
                 (edge-gap (pcase direction
                             ('left (- c-left o-right))
                             ('right (- o-left c-right))
                             ('up (- c-top o-bottom))
                             ('down (- o-top c-bottom)))))
            (cond
             ((and (> along 0) cross-overlap (>= edge-gap -4))
              (let ((score (+ (* 2 (max 0 edge-gap)) across)))
                (when (< score best-overlap-dist)
                  (setq best-overlap-dist score
                        best-overlap (cfwm--window-id window)))))
             ((and (> along 0) (> along across))
              (let ((score (+ along (* 2 across))))
                (when (< score best-cone-dist)
                  (setq best-cone-dist score
                        best-cone (cfwm--window-id window)))))))))
      (let ((best (or best-overlap best-cone)))
        (if best
            (childframe-wm-focus controller best)
          (user-error "No pane to the %s" direction))))))

(defun childframe-wm-focus-left (&optional controller)
  "Focus the pane to the left of the current one.
CONTROLLER defaults to the one the keyboard is in."
  (interactive)
  (childframe-wm-focus-direction 'left controller))

(defun childframe-wm-focus-right (&optional controller)
  "Focus the pane to the right of the current one.
CONTROLLER defaults to the one the keyboard is in."
  (interactive)
  (childframe-wm-focus-direction 'right controller))

(defun childframe-wm-focus-up (&optional controller)
  "Focus the pane above the current one.
CONTROLLER defaults to the one the keyboard is in."
  (interactive)
  (childframe-wm-focus-direction 'up controller))

(defun childframe-wm-focus-down (&optional controller)
  "Focus the pane below the current one.
CONTROLLER defaults to the one the keyboard is in."
  (interactive)
  (childframe-wm-focus-direction 'down controller))

(defun childframe-wm-focus-main-frame ()
  "Give the keyboard back to the frame the panes float over."
  (interactive)
  (let ((main (cfwm--top-frame (selected-frame))))
    (when (cfwm--live-frame-p main)
      (select-frame-set-input-focus main))))

(defun childframe-wm-home ()
  "Leave the panes for the frame they sit on, or come back to them.
From a pane this hides the panes of the active workspace and puts the keyboard
on the frame behind them, so the frame looks as it did before any pane was
opened.  Pressing it again restores exactly those panes and their split tree.
Nothing is closed, so a trip home cannot lose work."
  (interactive)
  (let ((frame (selected-frame))
        (cfwm--suppress-undo t))
    (if (and (consp cfwm-home-state)
             (cfwm--live-frame-p (nth 0 cfwm-home-state))
             (eq (cfwm--controller-active (nth 1 cfwm-home-state))
                 (nth 7 cfwm-home-state))
             (or (eq frame (nth 0 cfwm-home-state))
                 (eq frame (cfwm--top-frame (nth 0 cfwm-home-state)))))
        (let* ((main (nth 0 cfwm-home-state))
               (controller (nth 1 cfwm-home-state))
               (ids (nth 2 cfwm-home-state))
               (saved-tree (nth 3 cfwm-home-state))
               (saved-locked (nth 4 cfwm-home-state))
               (saved-weights (nth 5 cfwm-home-state))
               (prev-focused (nth 6 cfwm-home-state))
               (saved-ws (nth 7 cfwm-home-state))
               (presenter (cfwm--controller-presenter controller))
               (live-id nil))
          (setq cfwm-home-state nil)
          (dolist (id ids)
            (let ((window (cfwm--window-record controller id)))
              (when (and window (eq (cfwm--window-workspace window) saved-ws))
                (setq live-id (or live-id id))
                (setf (cfwm--window-state window) 'normal)
                (when (cfwm--window-frame window)
                  (cfwm-present-show presenter (cfwm--window-frame window))))))
          (when saved-tree
            (let* ((vis-ids (mapcar #'cfwm--window-id (cfwm--layout-windows controller)))
                   (kept (cfwm-tree--keep saved-tree vis-ids)))
              (when kept
                (setf (cfwm--controller-tree controller) kept
                      (cfwm--controller-tree-locked controller) saved-locked))))
          (when saved-weights
            (setf (cfwm--controller-tile-weights controller) saved-weights))
          (childframe-wm-retile controller)
          (let ((focus-id (if (and prev-focused
                                   (let ((w (cfwm--window-record controller prev-focused)))
                                     (and w (eq (cfwm--window-workspace w) saved-ws))))
                              prev-focused
                            live-id)))
            (if focus-id
                (childframe-wm-focus controller focus-id)
              (when (cfwm--live-frame-p main)
                (select-frame-set-input-focus main))))
          (cfwm--refresh-dock)
          ids)
      (let* ((controller (cfwm--active-controller))
             (main (cfwm--top-frame frame))
             (presenter (cfwm--controller-presenter controller))
             (active-ws (cfwm--controller-active controller))
             (focused (cfwm--current-pane controller))
             (saved-tree (copy-tree (cfwm--controller-tree controller)))
             (saved-locked (cfwm--controller-tree-locked controller))
             (saved-weights (copy-tree (cfwm--controller-tile-weights controller)))
             (ids (mapcar #'cfwm--window-id (cfwm--visible-windows controller))))
        (setq cfwm-home-state nil)
        (when ids
          (dolist (id ids)
            (let ((window (cfwm--window-record controller id)))
              (when window
                (setf (cfwm--window-state window) 'minimized)
                (when (cfwm--window-frame window)
                  (cfwm-present-hide presenter (cfwm--window-frame window))))))
          (setq cfwm-home-state
                (list main controller ids saved-tree saved-locked saved-weights
                      focused active-ws))
          (cfwm--present-mat controller)
          (cfwm--refresh-dock))
        (when (cfwm--live-frame-p main)
          (select-frame-set-input-focus main))
        ids))))

(defun childframe-wm-set-layout (controller layout)
  "Switch CONTROLLER to LAYOUT: `floating', `tile' or `tree'.
Returns LAYOUT.  Switching to `tile' or `tree' places windows immediately;
switching to `tree' keeps any existing split tree (use `childframe-wm-balance'
to reset ratios); switching to `floating' keeps the current rectangles."
  (unless (memq layout '(floating tile tree))
    (signal 'childframe-wm-error (list "unknown layout" layout)))
  (let ((was (cfwm--controller-layout controller)))
    (unless (eq was layout)
      (cfwm--push-undo controller))
    (setf (cfwm--controller-layout controller) layout)
    (unless (eq layout 'tile)
      (setf (cfwm--controller-tile-weights controller) nil))
    (when (and (eq layout 'tree) (eq was 'tree))
      ;; explicitly asking for `tree' while already in `tree' resets to a clean
      ;; balanced arrangement; cycling across layouts preserves the user's tree
      (setf (cfwm--controller-tree controller) nil
            (cfwm--controller-tree-locked controller) nil))
    (childframe-wm-retile controller)
    (cfwm--refresh-dock)
    layout))

(defun childframe-wm-balance (&optional controller)
  "Rebalance CONTROLLER's split tree ratios or reset tiled seam weights.
CONTROLLER defaults to the active controller."
  (interactive)
  (let* ((controller (or controller (cfwm--active-controller)))
         (layout (cfwm--controller-layout controller)))
    (cfwm--push-undo controller)
    (pcase layout
      ('tree
       (let ((tree (cfwm--controller-tree controller)))
         (when tree
           (setf (cfwm--controller-tree controller) (cfwm-tree--balance tree)))))
      ('tile
       (setf (cfwm--controller-tile-weights controller) nil)))
    (childframe-wm-retile controller)
    (when (called-interactively-p 'any)
      (message "窗格比例已均衡"))
    layout))

(defvar cfwm-layout-mode-line-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-1] #'cfwm--mode-line-layout-click)
    map)
  "Key map that turns a click on the layout indicator into a layout switch.")

(defun cfwm--mode-line-layout-click (event)
  "Switch the layout when the mode line indicator is clicked."
  (interactive "e")
  (ignore event)
  (childframe-wm-layout-cycle))

(defun cfwm--layout-controller ()
  "Return the controller drawn on the frame the mode line belongs to."
  (or (frame-parameter (cfwm--top-frame (selected-frame)) 'cfwm-controller)
      (frame-parameter (selected-frame) 'cfwm-controller)
      (and (boundp 'childframe-wm-default-controller)
           childframe-wm-default-controller)))

(defun cfwm--layout-mode-line ()
  "Return the mode line indicator of the current layout, or an empty string.
The layout decides what a drag, a drop and a split do, so it has to be visible
wherever the user is looking; the mode line is the one bar every frame shows."
  (let ((controller (cfwm--layout-controller)))
    ;; the name is shown even with no pane open: the layout decides what the
    ;; next drop or split will do, so "I am in floating" is worth reading before
    ;; there is anything to drop
    (if controller
        ;; compact 2-char layout label matching the top-right dock badge
        (propertize (format " %s " (cfwm-layout-label
                                    (cfwm--controller-layout controller)))
                    'face 'mode-line-emphasis
                    'mouse-face 'mode-line-highlight
                    'help-echo (let ((keys (where-is-internal
                                            #'childframe-wm-toggle-layout nil t)))
                                 (if keys
                                     (format "当前布局，点一下切换（%s）"
                                             (key-description keys))
                                   "当前布局，点一下切换（M-x childframe-wm-toggle-layout）"))
                    'local-map cfwm-layout-mode-line-map)
      "")))

(defconst cfwm--layout-mode-line-entry '(:eval (cfwm--layout-mode-line))
  "The `global-mode-string' entry that shows the layout.")

(defun cfwm-layout-indicator-on ()
  "Show the layout in the mode line.
The entry is compared by value rather than by identity: reloading the library
makes a fresh one, and the old one is already in `global-mode-string', so an
identity test would add a second copy of the same name."
  (setq global-mode-string
        (append (seq-remove (lambda (entry) (equal entry cfwm--layout-mode-line-entry))
                            global-mode-string)
                (list cfwm--layout-mode-line-entry))))

(defun cfwm-layout-indicator-off ()
  "Stop showing the layout in the mode line."
  (setq global-mode-string
        (seq-remove (lambda (entry) (equal entry cfwm--layout-mode-line-entry))
                    global-mode-string)))

(defconst cfwm-layout-cycle '(tree tile floating)
  "The layouts a user can switch between, in the order the key walks them.")

(defcustom childframe-wm-layout-labels
  '((tree . "分割")
    (tile . "平铺")
    (floating . "浮动"))
  "Alist mapping layout symbols (`tree', `tile', `floating') to display labels."
  :type '(alist :key-type symbol :value-type string)
  :group 'childframe-wm)

(defun cfwm-layout-label (layout)
  "Return the display label for LAYOUT from `childframe-wm-layout-labels'."
  (or (cdr (assq layout childframe-wm-layout-labels))
      (format "%s" layout)))

(defun childframe-wm-layout-cycle ()
  "Switch the active controller to the next layout and say which one it is.
Dropping a pane and splitting one both mean an arrangement, so the tree layout
is what those commands switch to; this command is how a user chooses otherwise."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (current (cfwm--controller-layout controller))
         (index (or (cl-position current cfwm-layout-cycle) 0))
         (next (nth (mod (1+ index) (length cfwm-layout-cycle)) cfwm-layout-cycle)))
    (childframe-wm-set-layout controller next)
    (message "Layout: %s" (cfwm-layout-label next))
    next))

(defun childframe-wm-toggle-layout ()
  "Switch the active controller to its next layout."
  (interactive)
  (childframe-wm-layout-cycle))

(defun childframe-wm-swap-master (controller id)
  "Make window ID the first one the `master' style places.
Tiling order is the order the windows were opened, so this is how a window is
brought forward without dragging it.  Returns ID."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (cfwm--push-undo controller)
    (let ((first (cl-loop for other in (cfwm--controller-window-list controller)
                          minimize (cfwm--window-order other))))
      (setf (cfwm--window-order window) (1- first)))
    (childframe-wm-retile controller)
    (cfwm--refresh-dock)
    id))

(defun childframe-wm-swap-master-focused ()
  "Bring the focused window of the default controller to the master slot."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (and id (childframe-wm-swap-master controller id))))

(defun childframe-wm-set-tile-style (style)
  "Set `childframe-wm-tile-style' to STYLE and retile the active controller.
Switches to `tile' layout when called from another layout so the style takes
effect immediately."
  (interactive
   (list (intern (completing-read "Tile style: " '("master" "grid" "columns") nil t))))
  (let ((controller (cfwm--active-controller)))
    (cfwm--push-undo controller)
    (setq childframe-wm-tile-style style)
    (setf (cfwm--controller-tile-weights controller) nil)
    (unless (eq (cfwm--controller-layout controller) 'tile)
      (setf (cfwm--controller-layout controller) 'tile))
    (childframe-wm-retile controller)
    (cfwm--refresh-dock)
    (when (called-interactively-p 'any)
      (message "平铺样式：%s" style))
    style))

(defun cfwm--current-pane (controller)
  "Return the pane holding the keyboard, or the newest visible one.
`cfwm--focused' answers the newest window, which after a split is the new pane
rather than the one the user is typing in; a direction key has to move from the
pane the keyboard is actually in."
  ;; the selected frame answers first: a split shows one buffer in two panes,
  ;; and a buffer-local value would name whichever pane set it last, which is
  ;; how a command run in the left pane could act on the right one
  (let ((selected (or (frame-parameter (selected-frame) 'cfwm-window-id)
                      (and (boundp 'cfwm-surface--pane-id) cfwm-surface--pane-id))))
    (if (and selected (cfwm--window-record controller selected))
        selected
      (cfwm--focused controller))))

(defun cfwm--focused (controller)
  "Return the newest window of CONTROLLER that is not minimized, or nil."
  (cfwm--next-live-window controller))

(defun cfwm--next-live-window (controller)
  "Return the newest visible window of CONTROLLER, or nil.
A window is visible when it is not minimized and sits in the active workspace."
  (cl-find-if (lambda (id)
                (let ((window (gethash id (cfwm--controller-windows controller))))
                  (and window
                       (not (eq (cfwm--window-state window) 'minimized))
                       (eq (cfwm--window-workspace window)
                           (cfwm--controller-active controller)))))
              (cfwm--controller-stack controller)))

(defun childframe-wm-focus (controller id)
  "Raise and select window ID in CONTROLLER."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let ((target-ws (cfwm--window-workspace window))
          (switched nil))
      (unless (eq target-ws (cfwm--controller-active controller))
        (cfwm--activate-workspace controller target-ws)
        (setq switched t))
      ;; Focusing a hidden window means bring it back; the user asked for it.
      (when (eq (cfwm--window-state window) 'minimized)
        (setf (cfwm--window-state window) 'normal)
        (let ((frame (cfwm--window-frame window)))
          (when frame
            (cfwm-present-show (cfwm--controller-presenter controller) frame))))
      (setf (cfwm--controller-stack controller)
            (cons id (delq id (cfwm--controller-stack controller))))
      (setf (cfwm--controller-history controller)
            (cons id (delq id (cfwm--controller-history controller))))
      (when switched
        (childframe-wm-retile controller))
      (let ((frame (cfwm--window-frame window)))
        (when frame
          (cfwm-present-raise (cfwm--controller-presenter controller) frame)))
      (cfwm--announce-focus controller)
      (cfwm--refresh-dock)
      id)))

;;;; Internals

(defcustom childframe-wm-status-line t
  "Show the focused window's mode line in the echo area when the focus moves."
  :type 'boolean
  :group 'childframe-wm)

(defcustom childframe-wm-session-file
  (expand-file-name "childframe-wm-session.el" user-emacs-directory)
  "Where `childframe-wm-save-session' writes the open windows."
  :type 'file
  :group 'childframe-wm)

(defun cfwm--refresh-dock ()
  "Repaint the tab bar when the dock is showing, so the chips follow the model."
  (when (and (fboundp 'childframe-wm-dock-enabled-p)
             (childframe-wm-dock-enabled-p))
    (force-mode-line-update t)))

(defun cfwm--announce-focus (controller)
  "Echo the focused window's mode line for CONTROLLER.
A child frame has no mode line, so the echo area carries the state of the window
that has the keyboard."
  (when childframe-wm-status-line
    (let* ((id (cfwm--focused controller))
           (window (and id (cfwm--window-record controller id)))
           (frame (and window (cfwm--window-frame window)))
           (win (and (cfwm--live-frame-p frame) (cfwm--live-window frame)))
           (buffer (and window (cfwm--window-buffer window))))
      (when (buffer-live-p buffer)
        (let* ((line (with-current-buffer buffer
                       (string-trim
                        (format-mode-line
                         (or mode-line-format
                             (default-value 'mode-line-format))
                         nil
                         (and (window-live-p win)
                              (eq (window-buffer win) buffer)
                              win)
                         buffer))))
               (line (replace-regexp-in-string "[\r\n]+" " " line))
               (text (concat (cfwm--window-title window)
                             (if (string-empty-p line) "" (concat "  " line))))
               (parent (cfwm--parent-frame controller id))
               (max-w (max 10 (- (frame-width (if (cfwm--live-frame-p parent)
                                                  parent
                                                (selected-frame)))
                                 2))))
          (message "%s" (truncate-string-to-width text max-w nil nil "…")))))))

;;;; Sessions

(defun cfwm--tree-to-index (tree ids)
  "Return TREE with each leaf id replaced by its position in IDS.
A restored session allocates fresh ids, so a tree that named them would point
at the wrong panes.  The index survives: it is the order the panes were saved
in, which is the order they are created again."
  (cond
   ((null tree) nil)
   ((cfwm-tree--leaf-p tree)
    (cfwm-tree--leaf (or (cl-position (cdr tree) ids) 0)))
   (t (cfwm-tree--split (cfwm-tree--axis tree) (cfwm-tree--ratio tree)
                        (cfwm--tree-to-index (cfwm-tree--first tree) ids)
                        (cfwm--tree-to-index (cfwm-tree--second tree) ids)))))

(defun cfwm--tree-from-index (tree ids)
  "Return TREE with each numeric leaf replaced by the id at that index in IDS.
Missing indices (windows that could not be reopened) are pruned cleanly instead
of falling back to another window and creating duplicate leaves."
  (cond
   ((null tree) nil)
   ((cfwm-tree--leaf-p tree)
    (let* ((idx (cdr tree))
           (id (and (integerp idx) (>= idx 0) (nth idx ids))))
      (when id
        (cfwm-tree--leaf id))))
   (t
    (let ((first (cfwm--tree-from-index (cfwm-tree--first tree) ids))
          (second (cfwm--tree-from-index (cfwm-tree--second tree) ids)))
      (cond
       ((null first) second)
       ((null second) first)
       (t (cfwm-tree--split (cfwm-tree--axis tree) (cfwm-tree--ratio tree)
                            first second)))))))

(defun childframe-wm-session (controller)
  "Return a saved form of CONTROLLER's windows."
  (let* ((stable (seq-remove #'cfwm--window-popup (cfwm--stable-windows controller)))
         (stable-ids (mapcar #'cfwm--window-id stable))
         (active (cfwm--controller-active controller))
         (parked-ids (and (consp cfwm-home-state)
                          (eq (nth 1 cfwm-home-state) controller)
                          (nth 2 cfwm-home-state)))
         (focused-id (or (and parked-ids (nth 6 cfwm-home-state))
                         (cfwm--focused controller)))
         (ws-trees
          (delq nil
                (mapcar (lambda (ws)
                          (let ((tr (if (eq ws active)
                                        (or (and parked-ids (nth 3 cfwm-home-state))
                                            (cfwm--controller-tree controller))
                                      (car-safe (gethash ws (cfwm--controller-workspace-trees controller))))))
                            (when tr
                              (cons ws (cfwm--tree-to-index tr stable-ids)))))
                        (cfwm--controller-workspaces controller))))
         (ws-weights
          (delq nil
                (mapcar (lambda (ws)
                          (let ((wt (if (eq ws active)
                                        (or (and parked-ids (nth 5 cfwm-home-state))
                                            (cfwm--controller-tile-weights controller))
                                      (gethash ws (cfwm--controller-workspace-weights controller)))))
                            (when wt
                              (cons ws (copy-tree wt)))))
                        (cfwm--controller-workspaces controller)))))
    (list :version 2
          :active active
          :workspaces (copy-sequence (cfwm--controller-workspaces controller))
          :layout (cfwm--controller-layout controller)
          :tile-style childframe-wm-tile-style
          :focused (and focused-id (cl-position focused-id stable-ids))
          :order stable-ids
          :tree (let ((tree (or (and parked-ids (nth 3 cfwm-home-state))
                                (cfwm--controller-tree controller))))
                  (and tree (cfwm--tree-to-index tree stable-ids)))
          :workspace-trees ws-trees
          :workspace-weights ws-weights
          :windows (mapcar
                    (lambda (window)
                      (cfwm--save-tab-view window)
                      (list :title (cfwm--window-title window)
                            :workspace (cfwm--window-workspace window)
                            :rect (copy-sequence (cfwm--window-rect window))
                            :minimized (and (eq (cfwm--window-state window) 'minimized)
                                            (not (memq (cfwm--window-id window) parked-ids)))
                            :active-tab (cfwm--window-active-tab window)
                            :tabs (mapcar
                                   (lambda (tab)
                                     (let ((buffer (cfwm--tab-buffer tab)))
                                       (list :id (cfwm--tab-id tab)
                                             :title (cfwm--tab-title tab)
                                             :point (or (cfwm--tab-point tab)
                                                        (and (buffer-live-p buffer)
                                                             (with-current-buffer buffer
                                                               (point))))
                                             :window-start (cfwm--tab-window-start tab)
                                             :file (and (buffer-live-p buffer)
                                                        (buffer-file-name buffer))
                                             :buffer (and (buffer-live-p buffer)
                                                          (buffer-name buffer)))))
                                   (cfwm--window-tabs window))))
                    stable))))

(defun childframe-wm-save-session (controller &optional file)
  "Write CONTROLLER's windows to FILE."
  (let ((file (or file childframe-wm-session-file)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file
      (insert ";;; -*- lexical-binding: t; -*-
")
      (insert ";; Written by childframe-wm-save-session.
")
      (let ((print-length nil) (print-level nil))
        (pp (childframe-wm-session controller) (current-buffer))))
    file))

(defun childframe-wm-restore-session (&optional file controller)
  "Reopen the windows saved by `childframe-wm-save-session'.
FILE defaults to `childframe-wm-session-file', CONTROLLER to the one whose pane
holds the keyboard.  Panes that are open in CONTROLLER are closed first: a
session is the arrangement the user left, so restoring it replaces what is
there instead of adding a second copy.  Returns the number of windows reopened."
  (interactive)
  (let* ((file (or file childframe-wm-session-file))
         (controller (or controller (cfwm--active-controller)))
         (cfwm--suppress-undo t))
    (unless (file-readable-p file)
      (user-error "没有保存的会话：%s" file))
    (with-temp-buffer
      (insert-file-contents file)
      (goto-char (point-min))
      (let* ((saved (read (current-buffer)))
             (saved-layout (plist-get saved :layout))
             (saved-style (plist-get saved :tile-style))
             (saved-active (plist-get saved :active))
             (saved-focused (plist-get saved :focused))
             (saved-spaces (plist-get saved :workspaces))
             (count 0)
             (created nil))
        (cfwm--clear-home-state controller)
        ;; the arrangement that comes back has to be the saved one, so what is
        ;; open now goes first instead of standing next to it
        (dolist (pane (cfwm--controller-window-list controller))
          (childframe-wm-close controller (cfwm--window-id pane)))
        (clrhash (cfwm--controller-workspace-trees controller))
        (clrhash (cfwm--controller-workspace-weights controller))
        (clrhash (cfwm--controller-workspace-solo controller))
        (setf (cfwm--controller-tree controller) nil
              (cfwm--controller-tree-locked controller) nil
              (cfwm--controller-tile-weights controller) nil)
        ;; Rebuild workspaces cleanly from the saved session.
        (let ((spaces nil))
          (dolist (ws (append saved-spaces
                              (mapcar (lambda (e) (plist-get e :workspace))
                                      (plist-get saved :windows))))
            (when (and (symbolp ws) ws (not (memq ws spaces)))
              (setq spaces (append spaces (list ws)))))
          (when spaces
            (setf (cfwm--controller-workspaces controller) spaces
                  (cfwm--controller-active controller) (car spaces))))
        (when (memq saved-style '(master grid columns))
          (setq childframe-wm-tile-style saved-style))
        ;; temporarily float while reopening so saved rectangles stay intact
        (when (memq saved-layout '(floating tile tree))
          (setf (cfwm--controller-layout controller) 'floating))
        (dolist (entry (plist-get saved :windows))
          (let* ((tabs (or (plist-get entry :tabs) (list entry)))
                 (opened nil)
                 (tab-id-map nil))
            (dolist (tab tabs)
              (let* ((fpath (plist-get tab :file))
                     (buffer (or (and (stringp fpath)
                                      (file-exists-p fpath)
                                      (ignore-errors (find-file-noselect fpath)))
                                 (and (stringp (plist-get tab :buffer))
                                      (get-buffer (plist-get tab :buffer))))))
                (when (buffer-live-p buffer)
                  (let* ((new-tab
                          (if (null opened)
                              (let ((id (childframe-wm-open
                                         controller
                                         :buffer buffer
                                         :title (plist-get tab :title)
                                         :workspace (plist-get entry :workspace)
                                         :intent (cons 'rect (plist-get entry :rect)))))
                                (setq opened id)
                                (cfwm--window-active (cfwm--window-record controller id)))
                            (childframe-wm-tab-add controller opened buffer
                                                   (plist-get tab :title)))))
                    (when new-tab
                      (when (plist-get tab :id)
                        (push (cons (plist-get tab :id) (cfwm--tab-id new-tab))
                              tab-id-map))
                      (when (integerp (plist-get tab :point))
                        (setf (cfwm--tab-point new-tab) (plist-get tab :point)))
                      (when (integerp (plist-get tab :window-start))
                        (setf (cfwm--tab-window-start new-tab) (plist-get tab :window-start))))
                    (when (and (integerp (plist-get tab :point)) (buffer-live-p buffer))
                      (with-current-buffer buffer
                        (goto-char (min (max 1 (plist-get tab :point)) (point-max)))))))))
            ;; Preserve 1-to-1 alignment with saved window indices (nil when skipped).
            (push opened created)
            (when opened
              (let* ((wanted (plist-get entry :active-tab))
                     (mapped (or (cdr (assq wanted tab-id-map)) wanted)))
                (when mapped
                  (ignore-errors (childframe-wm-tab-select controller opened mapped))))
              (when (plist-get entry :minimized)
                (childframe-wm-minimize controller opened))
              (setq count (1+ count)))))
        ;; translate saved trees and weights to fresh ids without index drift
        (let* ((fresh (nreverse created))
               (ws-trees (plist-get saved :workspace-trees))
               (ws-weights (plist-get saved :workspace-weights))
               (fallback-tree (let ((saved-tree (plist-get saved :tree)))
                                (and saved-tree fresh
                                     (cfwm--tree-from-index saved-tree fresh)))))
          (dolist (pair ws-trees)
            (when (and (symbolp (car pair)) (cdr pair) fresh)
              (let ((translated (cfwm--tree-from-index (cdr pair) fresh)))
                (when translated
                  (puthash (car pair)
                           (cons translated t)
                           (cfwm--controller-workspace-trees controller))))))
          (dolist (pair ws-weights)
            (when (and (symbolp (car pair)) (cdr pair))
              (puthash (car pair) (copy-tree (cdr pair))
                       (cfwm--controller-workspace-weights controller))))
          (when (and saved-active (memq saved-active (cfwm--controller-workspaces controller)))
            (childframe-wm-switch-workspace controller saved-active))
          (let ((active-tree (or (car-safe (gethash (cfwm--controller-active controller)
                                                    (cfwm--controller-workspace-trees controller)))
                                 fallback-tree))
                (active-wt (gethash (cfwm--controller-active controller)
                                    (cfwm--controller-workspace-weights controller))))
            (when (memq saved-layout '(floating tile tree))
              (setf (cfwm--controller-layout controller) saved-layout))
            (when (and active-tree (eq (cfwm--controller-layout controller) 'tree))
              (setf (cfwm--controller-tree controller) active-tree
                    (cfwm--controller-tree-locked controller) t))
            (when (and active-wt (eq (cfwm--controller-layout controller) 'tile))
              (setf (cfwm--controller-tile-weights controller) active-wt))
            (childframe-wm-retile controller))
          (let ((focus-id (and (integerp saved-focused)
                               (>= saved-focused 0)
                               (nth saved-focused fresh))))
            (when (and focus-id (cfwm--window-record controller focus-id)
                       (not (eq (cfwm--window-state
                                 (cfwm--window-record controller focus-id))
                                'minimized)))
              (childframe-wm-focus controller focus-id))))
        (cfwm--refresh-dock)
        count))))

(defun cfwm--save-default-session ()
  "Save the default controller's windows when Emacs exits."
  (when (and (boundp 'childframe-wm-default-controller)
             childframe-wm-default-controller
             (cfwm--controller-window-list childframe-wm-default-controller))
    (ignore-errors
      (childframe-wm-save-session childframe-wm-default-controller))))

(add-hook 'kill-emacs-hook #'cfwm--save-default-session)

(defun cfwm--fresh-id (controller)
  "Return an unused window id for CONTROLLER."
  (let ((n 0) id)
    (while (progn (setq n (1+ n)
                        id (intern (format "w%d" n)))
                  (gethash id (cfwm--controller-windows controller))))
    id))

(defun cfwm--release-content (window)
  "Apply WINDOW's close policy to everything it shows.
A pane can hold several tabs, so every tab's buffer takes the policy; otherwise
closing a pane would leave the buffers of its other tabs exactly as they were
while the pane they belonged to is gone."
  (let ((buffers (delq nil (cons (plist-get (cfwm--window-host window) :buffer)
                                 (mapcar #'cfwm--tab-buffer
                                         (cfwm--window-tabs window))))))
    (dolist (buffer (delete-dups buffers))
      (pcase (cfwm--window-close window)
        ('kill (when (and (buffer-live-p buffer)
                          (not (eq buffer cfwm--killing-buffer)))
                 (kill-buffer buffer)))
        ('bury (when (and (buffer-live-p buffer)
                          (not (eq buffer cfwm--killing-buffer)))
                 (bury-buffer buffer)))
        (_ nil)))))

(defun cfwm--arm-dismiss (controller window)
  "Close WINDOW after its DISMISS delay, when DISMISS is a number of seconds."
  (let ((delay (cfwm--window-dismiss window)))
    (when (numberp delay)
      (setf (cfwm--window-timer window)
            (run-with-timer delay nil
                            (lambda (controller id)
                              (when (gethash id (cfwm--controller-windows controller))
                                (childframe-wm-close controller id)))
                            controller (cfwm--window-id window))))))

(defun cfwm--disarm-dismiss (window)
  "Cancel the pending DISMISS timer of WINDOW."
  (let ((timer (cfwm--window-timer window)))
    (when (timerp timer) (cancel-timer timer))
    (setf (cfwm--window-timer window) nil)))

(defun cfwm--restore-focus (controller)
  "Focus the newest focusable live window in CONTROLLER's active workspace."
  (let* ((active (cfwm--controller-active controller))
         (next (cl-find-if
                (lambda (id)
                  (let ((window (gethash id (cfwm--controller-windows controller))))
                    (and window
                         (cfwm--window-keys window)
                         (eq (cfwm--window-workspace window) active)
                         (not (eq (cfwm--window-state window) 'minimized)))))
                (cfwm--controller-history controller))))
    (when next (childframe-wm-focus controller next))))

(declare-function cfwm-dock-tabs "childframe-wm-dock" ())
(declare-function cfwm-dock-labels "childframe-wm-dock" ())
(declare-function childframe-wm-dock-enabled-p "childframe-wm-dock" ())
(declare-function childframe-wm-dock-enable "childframe-wm-dock" ())
(declare-function childframe-wm-dock-disable "childframe-wm-dock" ())
(defvar childframe-wm-dock-mode-map)

;;;; Interactive entry

(defvar childframe-wm-default-controller nil
  "The controller the interactive commands use.
Nil means they create one on first use, with a single `main' workspace and the
`frames' presenter.")

(defconst childframe-wm--cascade-step 24
  "Offset in pixels between two windows opened by the interactive commands.")

(defun cfwm--frame-controller (frame)
  "Return the controller FRAME names, when that controller really owns the pane.
A frame outlives a reload, and the controller it names is then a different
object: answering with it would send every command to a controller that has no
record of the pane, so the command would do nothing at all."
  (let ((controller (frame-parameter frame 'cfwm-controller))
        (id (frame-parameter frame 'cfwm-window-id)))
    (and (cfwm--live-frame-p frame) controller id
         (cfwm--window-record controller id)
         controller)))

(defun cfwm--top-frame-controller (frame)
  "Return the live controller attached to top-level FRAME, or nil."
  (let* ((top (cfwm--top-frame frame))
         (controller (and (cfwm--live-frame-p top)
                          (frame-parameter top 'cfwm-controller))))
    (and (cfwm--controller-p controller)
         (memq controller cfwm--controllers)
         controller)))

(defun cfwm--active-controller ()
  "Return the controller of the pane holding the keyboard.
The selected frame answers first, then the buffer the command runs in, then the
top-level parent frame's attached controller, and finally the default
controller."
  (or (cfwm--frame-controller (selected-frame))
      (and (boundp 'cfwm-surface--controller) cfwm-surface--controller
           (cfwm--controller-p cfwm-surface--controller)
           (> (hash-table-count (cfwm--controller-windows cfwm-surface--controller)) 0)
           cfwm-surface--controller)
      (cfwm--top-frame-controller (selected-frame))
      (childframe-wm-controller)))

(defun childframe-wm-controller ()
  "Return the default controller, creating it on first use."
  (or childframe-wm-default-controller
      (setq childframe-wm-default-controller (childframe-wm-create))))

(defun cfwm--next-rect (controller)
  "Return a cascaded rectangle for the next window of CONTROLLER."
  (let* ((count (length (cfwm--controller-stack controller)))
         (area (cfwm--usable-area controller))
         (offset (* childframe-wm--cascade-step (mod count 8))))
    (list 'rect (+ (nth 0 area) 40 offset)
          (+ (nth 1 area) 40 offset) 640 360)))

(defun childframe-wm-open-buffer (buffer)
  "Show BUFFER in a new window of the default controller and focus it.
BUFFER is a buffer or its name, which is what the interactive spec reads."
  (interactive "bBuffer: ")
  (let* ((buffer (or (get-buffer buffer)
                     (user-error "No buffer named %s" buffer)))
         (controller (cfwm--active-controller))
         (sole-floating (and (eq (cfwm--controller-layout controller) 'floating)
                             (null (cfwm--visible-windows controller))))
         ;; the first pane a command opens fills the desk: a floating window the
         ;; size of a postage stamp is not an answer to "open this buffer", and
         ;; the cascade starts from the second one
         (intent (if sole-floating
                     (cons 'rect (cfwm--usable-area controller))
                   (cfwm--next-rect controller)))
         (id (childframe-wm-open controller
                                 :buffer buffer
                                 :title (buffer-name buffer)
                                 :intent intent)))
    (childframe-wm-focus controller id)
    id))

(defun childframe-wm-open-file (file)
  "Visit FILE and show it in a new window of the default controller."
  (interactive "fFile: ")
  (childframe-wm-open-buffer (find-file-noselect file)))

(defun childframe-wm-cycle (&optional n)
  "Focus the next visible focusable pane of the active workspace, N steps forward.
Walks panes in stable open order so cycling visits every pane instead of
oscillating between the two most recently focused, skipping click-through
`:keys nil' panes.  When every pane in the active workspace is minimized,
restores the most recently minimized one."
  (interactive "p")
  (let* ((controller (cfwm--active-controller))
         (visible (mapcar #'cfwm--window-id
                          (seq-filter #'cfwm--window-keys
                                      (cfwm--visible-windows controller))))
         (steps (or n 1)))
    (cond
     (visible
      (let* ((current (cfwm--current-pane controller))
             (index (or (cl-position current visible) -1))
             (target (nth (mod (+ index steps) (length visible)) visible)))
        (childframe-wm-focus controller target)
        target))
     (t
      (let* ((active (cfwm--controller-active controller))
             (minimized (cl-find-if
                         (lambda (id)
                           (let ((w (cfwm--window-record controller id)))
                             (and w (cfwm--window-keys w)
                                  (eq (cfwm--window-workspace w) active))))
                         (cfwm--controller-stack controller))))
        (when minimized
          (childframe-wm-focus controller minimized)
          minimized))))))

(defun childframe-wm-minimize-focused ()
  "Minimize the focused window of the default controller."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (and id (childframe-wm-minimize controller id))))

(defun childframe-wm-restore-window ()
  "Pick a minimized window of the default controller and show it again."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (minimized (cl-remove-if-not
                     (lambda (id)
                       (let ((window (cfwm--window-record controller id)))
                         (and window (eq (cfwm--window-state window) 'minimized))))
                     (cfwm--controller-stack controller))))
    (unless minimized
      (user-error "没有最小化的浮窗"))
    (let* ((id (if (cdr minimized)
                   (let* ((choices
                           (mapcar (lambda (wid)
                                     (let ((w (cfwm--window-record controller wid)))
                                       (cons (format "%s [%s] (%s)"
                                                     (cfwm--window-title w)
                                                     (cfwm--window-workspace w)
                                                     wid)
                                             wid)))
                                   minimized))
                          (picked (completing-read "Restore pane: "
                                                   (mapcar #'car choices) nil t)))
                     (cdr (assoc picked choices)))
                 (car minimized))))
      (when id
        (childframe-wm-restore controller id)))))

(defun childframe-wm-switch-workspace-interactively ()
  "Prompt for a workspace of the default controller and switch to it."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (workspaces (cfwm--controller-workspaces controller))
         (name (completing-read "Workspace: " (mapcar #'symbol-name workspaces)
                                nil t nil nil
                                (symbol-name (cfwm--controller-active controller)))))
    (childframe-wm-switch-workspace controller (intern name))))

(defun childframe-wm-toggle-maximize-focused ()
  "Give the focused pane the whole area, or give the other panes back.
In `floating' layout this maximizes and restores the focused pane's own rect.
In `tile' and `tree' layouts it hides the other currently visible panes and
remembers both those ids and the split tree/weights per workspace so pressing
it again restores the exact layout without unminimizing unrelated minimized
panes."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id
      (user-error "No pane is focused"))
    (if (eq (cfwm--controller-layout controller) 'floating)
        (childframe-wm-toggle-maximize controller id)
      (let* ((workspace (cfwm--controller-active controller))
             (presenter (cfwm--controller-presenter controller))
             (visible (cfwm--layout-windows controller))
             (solos (cfwm--controller-workspace-solo controller))
             (saved (gethash workspace solos))
             (saved-ids (and (consp saved) (nth 0 saved)))
             (saved-tree (and (consp saved) (nth 1 saved)))
             (saved-locked (and (consp saved) (nth 2 saved)))
             (saved-weights (and (consp saved) (nth 3 saved)))
             (restore-ids (cl-remove-if-not
                           (lambda (wid)
                             (let ((w (cfwm--window-record controller wid)))
                               (and w
                                    (eq (cfwm--window-workspace w) workspace)
                                    (eq (cfwm--window-state w) 'minimized))))
                           saved-ids)))
        (cond
         ((and (= 1 (length visible)) restore-ids)
          (let ((cfwm--suppress-undo t))
            (remhash workspace solos)
            (dolist (wid restore-ids)
              (let ((w (cfwm--window-record controller wid)))
                (when w
                  (setf (cfwm--window-state w) 'normal)
                  (when (cfwm--window-frame w)
                    (cfwm-present-show presenter (cfwm--window-frame w))))))
            (when saved-tree
              (let* ((vis-ids (mapcar #'cfwm--window-id (cfwm--layout-windows controller)))
                     (kept (cfwm-tree--keep saved-tree vis-ids)))
                (when kept
                  (setf (cfwm--controller-tree controller) kept
                        (cfwm--controller-tree-locked controller) saved-locked))))
            (when saved-weights
              (setf (cfwm--controller-tile-weights controller) saved-weights))
            (childframe-wm-retile controller)
            (childframe-wm-focus controller id)
            (cfwm--refresh-dock))
          (message "窗格已恢复"))
         ((cdr visible)
          (cfwm--push-undo controller)
          (let ((cfwm--suppress-undo t)
                (saved-t (copy-tree (cfwm--controller-tree controller)))
                (saved-l (cfwm--controller-tree-locked controller))
                (saved-w (copy-tree (cfwm--controller-tile-weights controller)))
                (hidden nil))
            (dolist (window visible)
              (let ((wid (cfwm--window-id window)))
                (unless (eq wid id)
                  (push wid hidden)
                  (setf (cfwm--window-state window) 'minimized)
                  (when (cfwm--window-frame window)
                    (cfwm-present-hide presenter (cfwm--window-frame window))))))
            (puthash workspace (list (nreverse hidden) saved-t saved-l saved-w) solos)
            (childframe-wm-retile controller)
            (childframe-wm-focus controller id)
            (cfwm--refresh-dock))
          (message "只显示当前窗格"))
         (t
          (childframe-wm-focus controller id)))))))

(defun childframe-wm-move-focused (dx dy)
  "Move the focused window of the default controller by DX and DY pixels."
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (and id (childframe-wm-move controller id dx dy))))

(defun childframe-wm-resize-focused (dw dh)
  "Change the focused pane's size by DW and DH pixels.
In `floating' layout only this pane changes.  In `tile' and `tree' layouts the
command picks the pane's movable interior seam on each axis (`right' else
`left'; `bottom' else `top') and moves it by the signed delta so opposing arrow
keys always step cleanly back and forth."
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (when id
      (if (eq (cfwm--controller-layout controller) 'floating)
          (childframe-wm-resize controller id dw dh)
        (progn
          (unless (zerop dw)
            (let ((edge (cond ((cfwm--has-seam-p controller id 'right) 'right)
                              ((cfwm--has-seam-p controller id 'left) 'left))))
              (when edge
                (childframe-wm-resize-edge controller id edge dw))))
          (unless (zerop dh)
            (let ((edge (cond ((cfwm--has-seam-p controller id 'bottom) 'bottom)
                              ((cfwm--has-seam-p controller id 'top) 'top))))
              (when edge
                (childframe-wm-resize-edge controller id edge dh))))
          (cfwm--window-rect (cfwm--window-record controller id)))))))

(declare-function cfwm--window-fit "childframe-wm-record" (window))

(defvar childframe-wm-command-map)

(defconst childframe-wm-nudge-step 10
  "Pixels one arrow key moves or resizes a window.")

(defvar-keymap cfwm--nudge-map
  :doc "Transient arrow keymap kept active after `childframe-wm-nudge'."
  "<left>" #'childframe-wm-nudge
  "<right>" #'childframe-wm-nudge
  "<up>" #'childframe-wm-nudge
  "<down>" #'childframe-wm-nudge
  "S-<left>" #'childframe-wm-nudge
  "S-<right>" #'childframe-wm-nudge
  "S-<up>" #'childframe-wm-nudge
  "S-<down>" #'childframe-wm-nudge)

(defun childframe-wm-nudge ()
  "Move the focused window by an arrow key, or resize it with Shift held.
Arrow keys stay active transiently afterwards so they can be pressed repeatedly."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (key (event-basic-type last-command-event))
         (resize (and (memq 'shift (event-modifiers last-command-event)) t))
         (dx (pcase key ('left (- childframe-wm-nudge-step))
                  ('right childframe-wm-nudge-step) (_ 0)))
         (dy (pcase key ('up (- childframe-wm-nudge-step))
                  ('down childframe-wm-nudge-step) (_ 0))))
    (unless (eq last-command 'childframe-wm-nudge)
      (cfwm--push-undo controller))
    (if resize
        (childframe-wm-resize-focused dx dy)
      (childframe-wm-move-focused dx dy))
    (set-transient-map cfwm--nudge-map)))

(defun childframe-wm-close-focused ()
  "Close the focused window of the default controller."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (and id (childframe-wm-close controller id))))

;;;; Special `display-buffer' integration for panes

(defcustom childframe-wm-display-buffer-action 'floating
  "How `childframe-wm-display-buffer-mode' displays special buffers from a pane.
- `floating' (default): open as a fitted transient popup pane centred over the
  parent frame without reflowing tiled panes; pressing `q' closes the popup.
- `split': open by splitting beside the focused pane.
- `tab': open as a new tab inside the focused pane.
- nil: leave `display-buffer' untouched."
  :type '(choice (const :tag "Transient floating popup" floating)
                 (const :tag "Split beside focused pane" split)
                 (const :tag "New tab in focused pane" tab)
                 (const :tag "Disabled" nil))
  :group 'childframe-wm)

(defcustom childframe-wm-display-buffer-regexp
  "\\`\\*\\(?:Help\\|Completions\\|Apropos\\|Occur\\|grep\\|compilation\\|Warnings\\|Backtrace\\|Messages\\|xref\\|Flymake\\|eldoc\\|info\\|Man \\|Async Shell Command\\|Shell Command Output\\)"
  "Regexp of buffer names routed by `childframe-wm-display-buffer-mode'."
  :type 'regexp
  :group 'childframe-wm)

(defun childframe-wm-quit-popup-window ()
  "Close the focused transient popup pane and restore focus to the previous pane."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (win (and id (cfwm--window-record controller id))))
    (if (and win (cfwm--window-popup win))
        (childframe-wm-close controller id)
      (quit-window))))

(defun cfwm--popup-rect (controller)
  "Return a centred `(rect X Y W H)' for a transient popup over CONTROLLER."
  (let* ((area (cfwm--usable-area controller))
         (ax (nth 0 area)) (ay (nth 1 area))
         (aw (nth 2 area)) (ah (nth 3 area))
         (w (max 320 (min 960 (round (* aw 0.7)))))
         (h (max 200 (min 640 (round (* ah 0.55)))))
         (w (min w (max 80 (- aw 24))))
         (h (min h (max 80 (- ah 24))))
         (x (+ ax (max 0 (/ (- aw w) 2))))
         (y (+ ay (max 0 (/ (- ah h) 2)))))
    (list 'rect x y w h)))

(defun cfwm--display-buffer-condition (buffer-name _action)
  "Return non-nil when BUFFER-NAME should be routed to a pane."
  (and childframe-wm-display-buffer-action
       (stringp buffer-name)
       (string-match-p childframe-wm-display-buffer-regexp buffer-name)
       (or (frame-parameter (selected-frame) 'cfwm-window-id)
           (and (bound-and-true-p cfwm-surface--pane-mode)
                (bound-and-true-p cfwm-surface--controller)
                (cfwm--controller-p cfwm-surface--controller)
                (not (eq (cfwm--controller-presenter cfwm-surface--controller) 'frames))))))

(defun cfwm--display-buffer-in-pane (buffer _alist)
  "Display BUFFER in a pane per `childframe-wm-display-buffer-action'."
  (when (and childframe-wm-display-buffer-action (buffer-live-p buffer))
    (let* ((controller (cfwm--active-controller))
           (current (cfwm--current-pane controller))
           (existing (cl-find-if
                      (lambda (w)
                        (and (cfwm--window-popup w)
                             (eq (cfwm--window-workspace w)
                                 (cfwm--controller-active controller))
                             (eq (cfwm--window-buffer w) buffer)))
                      (cfwm--controller-window-list controller)))
           (pane-id
            (cond
             (existing
              (childframe-wm-restore controller (cfwm--window-id existing))
              (cfwm--window-id existing))
             ((eq childframe-wm-display-buffer-action 'tab)
              (when current
                (childframe-wm-tab-add controller current buffer (buffer-name buffer))
                current))
             ((eq childframe-wm-display-buffer-action 'split)
              (when current
                (let ((new-id (childframe-wm-split controller current 'right)))
                  (when new-id
                    (let* ((rec (cfwm--window-record controller new-id))
                           (tab (and rec (cfwm--window-active rec))))
                      (when tab
                        (setf (cfwm--tab-buffer tab) buffer
                              (cfwm--tab-title tab) (buffer-name buffer)
                              (cfwm--window-title rec) (buffer-name buffer))
                        (cfwm--tab-show rec controller)))
                    (childframe-wm-focus controller new-id)
                    new-id))))
             ((eq childframe-wm-display-buffer-action 'floating)
              (let* ((cfwm--suppress-undo t)
                     (id (childframe-wm-open controller
                                             :buffer buffer
                                             :title (buffer-name buffer)
                                             :close 'bury
                                             :intent (cfwm--popup-rect controller)))
                     (rec (cfwm--window-record controller id)))
                (when rec
                  (setf (cfwm--window-popup rec) t)
                  (let ((rect (cdr (cfwm--popup-rect controller))))
                    (setf (cfwm--window-rect rec) rect)
                    (when (cfwm--live-frame-p (cfwm--window-frame rec))
                      (cfwm-present-move (cfwm--controller-presenter controller)
                                         (cfwm--window-frame rec) rect)))
                  (childframe-wm-retile controller)
                  (childframe-wm-focus controller id))
                id)))))
      (when pane-id
        (let* ((rec (cfwm--window-record controller pane-id))
               (frame (and rec (cfwm--window-frame rec))))
          (if (cfwm--live-frame-p frame)
              (cfwm--live-window frame)
            (selected-window)))))))

(defconst cfwm--display-buffer-rule
  (cons #'cfwm--display-buffer-condition '((cfwm--display-buffer-in-pane)))
  "Rule added to `display-buffer-alist' by `childframe-wm-display-buffer-mode'.")

;;;###autoload
(define-minor-mode childframe-wm-display-buffer-mode
  "Route special `display-buffer' popups opened from a pane into visible panes.
Prevents `*Help*', `*Completions*', `*grep*', `*compilation*', etc. from being
buried behind the tiled mat on the parent frame or deleted by single-window
merging."
  :global t
  :lighter nil
  :group 'childframe-wm
  (setq display-buffer-alist
        (cl-remove #'cfwm--display-buffer-condition display-buffer-alist :key #'car))
  (when childframe-wm-display-buffer-mode
    (push cfwm--display-buffer-rule display-buffer-alist)))

(defvar-keymap childframe-wm-command-map
  :doc "Optional prefix map of `childframe-wm' commands (unbound by default).
Bind this map to a prefix key of your choice, e.g.
  (keymap-global-set \"C-c w\" childframe-wm-command-map)
or bind individual `childframe-wm-*' commands directly."
  "f" #'childframe-wm-open-file
  "b" #'childframe-wm-open-buffer
  "n" #'childframe-wm-cycle
  "c" #'childframe-wm-close-focused
  "r" #'childframe-wm-restore-window
  "m" #'childframe-wm-minimize-focused
  "w" #'childframe-wm-switch-workspace-interactively
  "M" #'childframe-wm-toggle-maximize-focused
  "L" #'childframe-wm-toggle-layout
  "y" #'childframe-wm-set-tile-style
  "=" #'childframe-wm-balance
  "g" #'childframe-wm-set-tile-gap
  "x" #'childframe-wm-swap-master-focused
  "<left>" #'childframe-wm-nudge
  "<right>" #'childframe-wm-nudge
  "<up>" #'childframe-wm-nudge
  "<down>" #'childframe-wm-nudge
  "S-<left>" #'childframe-wm-nudge
  "S-<right>" #'childframe-wm-nudge
  "S-<up>" #'childframe-wm-nudge
  "S-<down>" #'childframe-wm-nudge
  "u" #'childframe-wm-undo
  "o" #'childframe-wm-home
  "h" #'childframe-wm-focus-left
  "j" #'childframe-wm-focus-down
  "k" #'childframe-wm-focus-up
  "l" #'childframe-wm-focus-right
  "t" #'childframe-wm-tab-new-buffer
  "T" #'childframe-wm-tab-close-focused
  "]" #'childframe-wm-tab-next-focused
  "[" #'childframe-wm-tab-previous-focused
  ;; splitting keeps its familiar keys, which the pane mode remaps
  "s" #'childframe-wm-split-below
  "v" #'childframe-wm-split-right
  "V" #'childframe-wm-move-focused-to-workspace
  "S" #'childframe-wm-new-workspace
  "R" #'childframe-wm-rename-current-workspace
  "D" #'childframe-wm-delete-current-workspace
  "1" #'childframe-wm-tab-goto
  "2" #'childframe-wm-tab-goto
  "3" #'childframe-wm-tab-goto
  "4" #'childframe-wm-tab-goto
  "5" #'childframe-wm-tab-goto
  "6" #'childframe-wm-tab-goto
  "7" #'childframe-wm-tab-goto
  "8" #'childframe-wm-tab-goto
  "9" #'childframe-wm-tab-goto)

(defun cfwm--home-return-filter (cmd)
  "Return CMD when `childframe-wm-home' parked panes for the selected frame."
  (when (and (consp cfwm-home-state)
             (eq (selected-frame) (nth 0 cfwm-home-state))
             (eq (cfwm--controller-active (nth 1 cfwm-home-state))
                 (nth 7 cfwm-home-state)))
    cmd))

(defvar childframe-wm-mode-map
  (let ((map (make-sparse-keymap)))
    ;; No global keyboard prefix is bound by default; users bind individual
    ;; `childframe-wm-*' commands or `childframe-wm-command-map' as they wish.
    (define-key map [remap other-frame]
                `(menu-item "" ,#'childframe-wm-home
                            :filter cfwm--home-return-filter))
    ;; intercept child-frame chrome (`tab-line'), fringes and outer edges/corners
    ;; even when the main frame holds focus; clicks on non-pane frames fall
    ;; straight through via `cfwm-drag--fallback-mouse'
    (define-key map [tab-line down-mouse-1] #'cfwm-drag--press)
    (define-key map [tab-line down-mouse-2] #'cfwm-drag--press)
    (define-key map [tab-line mouse-1] #'cfwm-drag--tab-line-up)
    (define-key map [tab-line mouse-2] #'cfwm-drag--mouse-2-up)
    (define-key map [left-fringe down-mouse-1] #'cfwm-drag--press)
    (define-key map [right-fringe down-mouse-1] #'cfwm-drag--press)
    (define-key map [left-edge down-mouse-1] #'cfwm-drag--press)
    (define-key map [right-edge down-mouse-1] #'cfwm-drag--press)
    (define-key map [top-edge down-mouse-1] #'cfwm-drag--press)
    (define-key map [bottom-edge down-mouse-1] #'cfwm-drag--press)
    (define-key map [top-left-corner down-mouse-1] #'cfwm-drag--press)
    (define-key map [top-right-corner down-mouse-1] #'cfwm-drag--press)
    (define-key map [bottom-left-corner down-mouse-1] #'cfwm-drag--press)
    (define-key map [bottom-right-corner down-mouse-1] #'cfwm-drag--press)
    map)
  "Key map of `childframe-wm-mode'.")

(defgroup childframe-wm nil
  "Floating windows in child frames."
  :group 'frames
  :prefix "childframe-wm-")

(defun childframe-wm-dock-labels ()
  "Return the dock's button labels as one string, without text properties."
  (require 'childframe-wm-dock)
  (cfwm-dock-labels))

(defun childframe-wm-dock-tabs ()
  "Return the dock of the selected frame's tab bar as a string."
  (require 'childframe-wm-dock)
  (cfwm-dock-tabs))

;;;###autoload
(define-minor-mode childframe-wm-dock-mode
  "Show the windows of the active workspace in the tab bar."
  :global t
  :lighter nil
  :group 'childframe-wm
  :keymap (progn (require 'childframe-wm-dock) childframe-wm-dock-mode-map)
  (require 'childframe-wm-dock)
  (if childframe-wm-dock-mode
      (childframe-wm-dock-enable)
    (childframe-wm-dock-disable)))

;;;###autoload
(define-minor-mode childframe-wm-mode
  "Enable pane chrome mouse handling and the mode-line layout indicator.
Binds no global keyboard prefix by default; bind `childframe-wm-*' commands
directly or bind `childframe-wm-command-map' to your preferred prefix."
  :global t
  :group 'childframe-wm
  :keymap childframe-wm-mode-map
  (if childframe-wm-mode
      (progn
        (cfwm-layout-indicator-on)
        (cfwm-surface--sweep))
    (cfwm-layout-indicator-off)))

(provide 'childframe-wm)
;;; childframe-wm.el ends here
