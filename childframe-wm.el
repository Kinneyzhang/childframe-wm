;;; childframe-wm.el --- Manage floating windows in child frames -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later
;; Author: Kinneyzhang <kinneyzhang666@gmail.com>
;; Version: 0.2.3
;; Package-Requires: ((emacs "30.1"))
;; Keywords: frames, convenience
;; URL: https://github.com/Kinneyzhang/childframe-wm

;;; Commentary:

;; A child-frame window manager for Emacs supporting tiled (unified split tree
;; with master/grid/columns arrange presets) and floating layouts, per-pane
;; floating, per-pane tabs, workspaces, a three-zone tab-bar taskbar, a centred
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
;; is `tiled' (the default) or `floating', and decides how the windows this
;; controller opens are placed.
;;
;; Function: childframe-wm-open (controller &key title buffer intent close dismiss dedicated workspace (keys t) fit floating)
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
;; non-nil sizes the window to its content once it is shown.  FLOATING non-nil
;; floats the pane above the tiled split tree without reflowing tiled panes.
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
;; :close, :dismiss, :dedicated, :keys, :fit, :floating, :popup, :buffer,
;; :active-tab and :tabs; :visible is nil for a minimized window and for one in
;; a workspace that is not active.  The caller may retain the result.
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
;; Global minor mode showing an adaptive three-zone top-bar taskbar in Emacs's
;; `tab-bar' on demand whenever at least one pane is open: numbered accent
;; workspaces left, active panes optically centred with a clickable `+N ▾'
;; overflow menu, and outlined layout/home controls on the right.  Automatically
;; switches to compact right-aligned coexist mode (`1:main ▾ › panes │ controls')
;; when native `tab-bar-mode', custom `tab-bar-format' widgets, or multiple
;; native tabs are in use, and stays completely hidden (never opening an empty
;; `tab-bar') while zero panes exist.
;;
;; Function: childframe-wm-dock-tabs ()
;;;###autoload (autoload 'childframe-wm-dock-tabs "childframe-wm" nil nil)
;; Return the visible taskbar `tab-bar-format' entries for the selected frame,
;; or nil when no controller is active.  `childframe-wm-dock-mode' wires the
;; taskbar into `tab-bar-format' automatically.
;;
;; Function: childframe-wm-dock-labels ()
;;;###autoload (autoload 'childframe-wm-dock-labels "childframe-wm" nil nil)
;; The dock's button labels as one string, without text properties, in the order
;; they are drawn.  Empty when no controller is active.
;;
;; Function: childframe-wm-dock-enabled-p ()
;; Return non-nil when the dock is currently installed in `tab-bar-format'.
;;
;; Variable: childframe-wm-tile-style
;; Default arrangement preset used by `tiled' layout and `childframe-wm-arrange':
;; `master' (oldest on the left, the rest stacked on the right), `grid', or
;; `columns'.  Defaults to `master'.
;;
;; Variable: childframe-wm-master-count
;; How many windows the `master' preset keeps in the master column (1).
;;
;; Variable: childframe-wm-master-size
;; Share of the width the master column takes in the `master' preset (0.6).
;;
;; Variable: childframe-wm-default-layout
;; Layout a new controller starts in: `tiled' (the default) or `floating'.
;; `childframe-wm-create' takes `:layout' to override it per controller, and
;; `childframe-wm-set-layout' changes it later.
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
;; Switch CONTROLLER to LAYOUT: `tiled' or `floating'.  Returns LAYOUT.
;; Tiling places non-floating panes in the workspace's split tree immediately;
;; switching to `floating' keeps every pane's current geometry.  Signals
;; `childframe-wm-error' for an unknown layout.
;;
;; Function: childframe-wm-arrange (style &optional controller)
;;;###autoload (autoload 'childframe-wm-arrange "childframe-wm" t)
;; Rearrange CONTROLLER's tiled panes into preset STYLE (`master', `grid' or
;; `columns') and unlock automatic preset placement until the user splits or
;; drags manually again.
;;
;; Function: childframe-wm-set-floating (controller id floating)
;; Set whether individual pane ID of CONTROLLER floats above the tiled tree.
;;
;; Function: childframe-wm-toggle-float (&optional controller id)
;;;###autoload (autoload 'childframe-wm-toggle-float "childframe-wm" t)
;; Interactive: float the focused pane above tiled panes, or dock it back into
;; the tiled split tree.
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
;; Show what the last boundary drags did: the layout, preset, gap, split tree,
;; panes and their rects, and the pointer samples the drag loop received.  It
;; exists for reporting a drag that does nothing, where there is no error to
;; read.
;;
;; Function: childframe-wm-resize-edge (controller id edge pixels)
;; Move the boundary at EDGE of pane ID by PIXELS, following the layout: in a
;; tiled layout the pane across the boundary takes the difference, so everything
;; stays tiled; a floating pane just changes size.  EDGE is one of `left',
;; `right', `top', `bottom'.  Returns the pane's new rect.
;;
;; Function: childframe-wm-retile (controller)
;; Recompute the geometry under the current layout and return how many windows
;; were placed.  Does nothing while the layout is `floating'.
;;
;; Variable: cfwm-layout-mode-line-map
;; Key map of the mode line's layout indicator; a left click cycles the layout.
;;
;; Function: cfwm-layout-indicator-on ()
;; Show the current layout in the mode line (`childframe-wm-mode' turns it on).
;; Automatically yields to the taskbar while `childframe-wm-dock-mode' is on.
;;
;; Function: cfwm-layout-indicator-off ()
;; Stop showing it.
;;
;; Function: childframe-wm-layout-cycle ()
;; Switch the active controller to the next layout, in the order
;; `cfwm-layout-cycle' gives, and return it.
;;
;; Function: cfwm-layout-label (layout)
;; Return the name the user sees for LAYOUT (`Tiled' or `Floating' by default).
;;
;; Function: childframe-wm-toggle-layout ()
;;;###autoload (autoload 'childframe-wm-toggle-layout "childframe-wm" t)
;; Interactive: toggle the active controller between `tiled' and `floating'.
;;
;; Function: childframe-wm-swap-master (controller id)
;; Promote window ID to the primary (master/first) slot and retile, swapping in
;; place inside custom locked split trees as well.  Returns ID.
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
;; When non-nil (default nil), also echo the focused pane's mode line in the
;; echo area when focus moves without logging to `*Messages*'.  By default the
;; parent frame's bottom mode line directly tracks the focused pane.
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
;; Alist mapping layout symbols (`tiled', `floating') to display strings
;; (default `Tiled' and `Floating').
;;
;; Variable: childframe-wm-home-label
;; Display label shown on the taskbar's home toggle button (default `Home').
;;
;; Variable: childframe-wm-dock-style
;; How `childframe-wm-dock-mode' integrates with `tab-bar': `auto' (default),
;; `standalone' (3-zone bar), or `coexist' (always right-aligned beside user
;; `tab-bar-format' items).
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
;; Rebalance the active workspace's tiled split tree ratios to equal shares.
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
(require 'childframe-wm-tree)
(require 'childframe-wm-theme)
(require 'childframe-wm-present)
(require 'childframe-wm-core)
(require 'childframe-wm-undo)
(require 'childframe-wm-session)
(require 'childframe-wm-commands)
(require 'childframe-wm-title)
(require 'childframe-wm-minibuffer)
(require 'childframe-wm-drag)
(require 'childframe-wm-surface)
(require 'childframe-wm-dock)

;;;; Mode-line layout indicator

(defvar cfwm-layout-mode-line-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-1] #'cfwm--mode-line-layout-click)
    map)
  "Keymap turning a click on the mode-line layout indicator into a layout toggle.")

(defun cfwm--mode-line-layout-click (event)
  "Toggle layout when the mode-line layout indicator receives EVENT."
  (interactive "e")
  (ignore event)
  (childframe-wm-layout-cycle))

(defun cfwm--layout-controller ()
  "Return the controller attached to the current frame for mode-line display."
  (or (frame-parameter (cfwm--top-frame (selected-frame)) 'cfwm-controller)
      (frame-parameter (selected-frame) 'cfwm-controller)
      (and (boundp 'childframe-wm-default-controller)
           childframe-wm-default-controller)))

(defun cfwm--layout-mode-line ()
  "Return the mode-line indicator for the active controller's layout.
Suppressed when no panes are open or while `childframe-wm-dock-mode' is active
because the top bar already shows the layout split button."
  (if (or (bound-and-true-p childframe-wm-dock-mode)
          (and (fboundp 'childframe-wm-dock-enabled-p)
               (childframe-wm-dock-enabled-p)))
      ""
    (if-let* ((controller (cfwm--layout-controller))
              ((> (hash-table-count (cfwm--controller-windows controller)) 0)))
        (propertize
         (format " %s " (cfwm-layout-label (cfwm--controller-layout controller)))
         'face 'mode-line-emphasis
         'mouse-face 'mode-line-highlight
         'help-echo (if-let* ((keys (where-is-internal #'childframe-wm-toggle-layout nil t)))
                        (format "Current layout; click to toggle (%s)" (key-description keys))
                      "Current layout; click to toggle (M-x childframe-wm-toggle-layout)")
         'local-map cfwm-layout-mode-line-map)
      "")))

(defconst cfwm--layout-mode-line-entry '(:eval (cfwm--layout-mode-line))
  "The `global-mode-string' entry displaying the active layout.")

(defun cfwm-layout-indicator-on ()
  "Show the layout indicator in `global-mode-string'."
  (setq global-mode-string
        (append (seq-remove (lambda (entry) (equal entry cfwm--layout-mode-line-entry))
                            global-mode-string)
                (list cfwm--layout-mode-line-entry))))

(defun cfwm-layout-indicator-off ()
  "Remove the layout indicator from `global-mode-string'."
  (setq global-mode-string
        (seq-remove (lambda (entry) (equal entry cfwm--layout-mode-line-entry))
                    global-mode-string)))

;;;; Special `display-buffer' routing for panes

(defcustom childframe-wm-display-buffer-action 'floating
  "How `childframe-wm-display-buffer-mode' shows special buffers from a pane:
`floating' (default), `split', `tab', or nil."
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

(defun cfwm--popup-rect (controller)
  "Return a centred `(rect X Y W H)' for a transient popup over CONTROLLER."
  (let* ((area (cfwm--usable-area controller))
         (ax (nth 0 area)) (ay (nth 1 area))
         (aw (nth 2 area)) (ah (nth 3 area))
         (w (min (max 320 (min 960 (round (* aw 0.7)))) (max 80 (- aw 24))))
         (h (min (max 200 (min 640 (round (* ah 0.55)))) (max 80 (- ah 24)))))
    (list 'rect (+ ax (max 0 (/ (- aw w) 2))) (+ ay (max 0 (/ (- ah h) 2))) w h)))

(defun cfwm--display-buffer-condition (buffer-name _action)
  "Return non-nil when BUFFER-NAME opened from a pane should be routed."
  (and childframe-wm-display-buffer-action
       (stringp buffer-name)
       (string-match-p childframe-wm-display-buffer-regexp buffer-name)
       (or (frame-parameter (selected-frame) 'cfwm-window-id)
           (and (bound-and-true-p cfwm-surface--pane-mode)
                (bound-and-true-p cfwm--pane-controller)
                (cfwm--controller-p cfwm--pane-controller)
                (not (eq (cfwm--controller-presenter cfwm--pane-controller) 'frames))))))

(defun cfwm--display-buffer-split (controller current buffer)
  "Open BUFFER by splitting CURRENT pane in CONTROLLER to the right."
  (when-let* ((new-id (and current (childframe-wm-split controller current 'right))))
    (when-let* ((rec (cfwm--window-record controller new-id))
                (tab (cfwm--window-active rec)))
      (setf (cfwm--tab-buffer tab) buffer
            (cfwm--tab-title tab) (buffer-name buffer)
            (cfwm--window-title rec) (buffer-name buffer))
      (cfwm--tab-show rec controller))
    (childframe-wm-focus controller new-id)
    new-id))

(defun cfwm--display-buffer-popup (controller buffer)
  "Open BUFFER in a centred transient floating popup pane on CONTROLLER."
  (let* ((cfwm--suppress-undo t)
         (rect-spec (cfwm--popup-rect controller))
         (id (childframe-wm-open controller
                                 :buffer buffer
                                 :title (buffer-name buffer)
                                 :close 'bury
                                 :floating t
                                 :intent rect-spec))
         (rec (cfwm--window-record controller id)))
    (when rec
      (setf (cfwm--window-popup rec) t
            (cfwm--window-rect rec) (cdr rect-spec))
      (cfwm--sync-frame-z-group controller rec)
      (when (cfwm--live-frame-p (cfwm--window-frame rec))
        (cfwm-present-move (cfwm--controller-presenter controller)
                           (cfwm--window-frame rec) (cdr rect-spec)))
      (childframe-wm-focus controller id))
    id))

(defun cfwm--display-buffer-in-pane (buffer _alist)
  "Display BUFFER in a pane according to `childframe-wm-display-buffer-action'."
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
              (cfwm--display-buffer-split controller current buffer))
             ((eq childframe-wm-display-buffer-action 'floating)
              (cfwm--display-buffer-popup controller buffer)))))
      (when pane-id
        (let* ((rec (cfwm--window-record controller pane-id))
               (frame (and rec (cfwm--window-frame rec))))
          (if (cfwm--live-frame-p frame)
              (cfwm--live-window frame)
            (selected-window)))))))

(defconst cfwm--display-buffer-rule
  (cons #'cfwm--display-buffer-condition '((cfwm--display-buffer-in-pane)))
  "Entry added to `display-buffer-alist' by `childframe-wm-display-buffer-mode'.")

;;;###autoload
(define-minor-mode childframe-wm-display-buffer-mode
  "Route special `display-buffer' buffers opened from a pane into visible panes."
  :global t
  :lighter nil
  :group 'childframe-wm
  (setq display-buffer-alist
        (cl-remove #'cfwm--display-buffer-condition display-buffer-alist :key #'car))
  (when childframe-wm-display-buffer-mode
    (push cfwm--display-buffer-rule display-buffer-alist)))

;;;; Optional command map and global minor modes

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
  "F" #'childframe-wm-toggle-float
  "a" #'childframe-wm-arrange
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
             (cfwm--home-active-p (nth 1 cfwm-home-state)))
    cmd))

(defvar childframe-wm-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map [remap other-frame]
                `(menu-item "" ,#'childframe-wm-home
                            :filter cfwm--home-return-filter))
    (cfwm-drag--bind-chrome-mouse map))
  "Keymap of `childframe-wm-mode' (binds no global keyboard prefix by default).")

;;;###autoload
(define-minor-mode childframe-wm-dock-mode
  "Show the three-zone workspace and pane taskbar in the tab bar."
  :global t
  :lighter nil
  :group 'childframe-wm
  :keymap childframe-wm-dock-mode-map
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
