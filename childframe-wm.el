;;; childframe-wm.el --- Manage floating windows in child frames -*- lexical-binding: t; -*-

;; Copyright (C) 2026 childframe-wm contributors
;; SPDX-License-Identifier: GPL-3.0-or-later
;; Author: childframe-wm contributors
;; Version: 0.1.0
;; Package-Requires: ((emacs "30.1"))
;; Keywords: frames, convenience
;; URL: https://forgejo.vhkd.top/geekinney/childframe-wm

;;; Commentary:

;; Public API
;;
;; Put a window anywhere on top of your Emacs session: each window is a real
;; child frame that holds an ordinary buffer, so every major mode, key binding
;; and completion command keeps working inside it.  A controller owns the
;; records, the stacking order, the focus history and the geometry; the frames
;; are only its presentation.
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
;; :close, :dismiss and :dedicated; :visible is nil for a minimized window and
;; for one in a workspace that is not active.  The caller may retain the result.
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
;; Switch CONTROLLER to LAYOUT, `floating' or `tile'.  Returns LAYOUT.  Tiling
;; places the windows immediately; leaving it keeps the last tiled geometry.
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
;; Interactive: switch the default controller between `floating' and `tile'.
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
;; Key map of `childframe-wm-mode', with the prefix `C-c w'.
;;
;; Function: childframe-wm-mode (&optional arg)
;;;###autoload (autoload 'childframe-wm-mode "childframe-wm" nil t)
;; Global minor mode that installs `childframe-wm-mode-map'.  Its prefix `C-c w'
;; carries `f' open a file, `b' open a buffer, `n' the next window, `c' close the
;; focused one, `m' minimize it, `r' restore a minimized window, `L' the layout
;; and `g' the gap between panes.
;;
;; Variable: childframe-wm-title-style
;; Which title-bar layout to draw: `auto' (default) derives it from the window
;; system, `ns' puts round controls on the left with a centred title, `w32' puts
;; caption buttons on the right with a left-aligned title.  Nil draws no title
;; bar.  A window without a title bar cannot be dragged.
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

;; Function: childframe-wm-focus-direction (directory &optional controller)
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
;; Key map.

;;; Code:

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
  tree tree-locked tile-weights)

(defvar cfwm--controllers nil
  "Controllers created in this session.
The gap is one setting for all of them, so changing it has to reach every
controller that is currently drawing panes, not only the one in use.")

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
     :workspaces spaces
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
     :serial 0)))
      (push controller cfwm--controllers)
      ;; the frame knows which controller draws on it, so the taskbar and the
      ;; focused commands find it without being told
      (let ((parent (cfwm--controller-parent controller)))
        (when (cfwm--live-frame-p parent)
          (set-frame-parameter parent 'cfwm-controller controller)))
      controller)))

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
         (controller (prog1 controller
                       (setf (cfwm--controller-serial controller)
                             (1+ (cfwm--controller-serial controller)))))
         (window (cfwm--make-window id
                                   (cfwm--controller-workspaces controller)
                                   (cfwm--controller-active controller)
                                   (cfwm--controller-serial controller)
                                   :title title :buffer buffer
                                   :intent intent
                                   :close close :dismiss dismiss :dedicated dedicated
                                   :workspace workspace :keys keys :fit fit)))
    (puthash id window (cfwm--controller-windows controller))
    (setf (cfwm--controller-stack controller)
          (cons id (cfwm--controller-stack controller)))
    (setf (cfwm--controller-history controller)
          (cons id (cfwm--controller-history controller)))
    (setf (cfwm--controller-active controller) (cfwm--window-workspace window))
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
       (signal (car err) (cdr err))))
    ;; the pane's buffer answers the pane keys from the moment it exists: a
    ;; batch controller has no frame to do it later, and a real one would
    ;; otherwise wait for the first repaint
    (cfwm--pane-buffer-setup (plist-get (cfwm--window-host window) :buffer)
                             controller id)
    (when (cfwm--window-fit window)
      (childframe-wm-fit controller id))
    (childframe-wm-retile controller)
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

(defun childframe-wm-close (controller id)
  "Close window ID in CONTROLLER.  Return non-nil when it existed."
  (let ((window (gethash id (cfwm--controller-windows controller))))
    (when window
      (let ((presenter (cfwm--controller-presenter controller))
            (frame (cfwm--window-frame window)))
        (remhash id (cfwm--controller-windows controller))
        (setf (cfwm--controller-stack controller)
              (delq id (cfwm--controller-stack controller)))
        (setf (cfwm--controller-history controller)
              (delq id (cfwm--controller-history controller)))
        (cfwm--disarm-dismiss window)
        (when frame (cfwm-present-close presenter frame))
        (cfwm--release-content window)
        (cfwm--restore-focus controller)
        (childframe-wm-retile controller)
        (cfwm--refresh-dock)
        t))))

(defun childframe-wm-minimize (controller id)
  "Hide window ID in CONTROLLER and move the focus to the next live window.
Return non-nil when ID existed."
  (let ((window (cfwm--window-record controller id)))
    (when window
      (unless (eq (cfwm--window-state window) 'minimized)
        (setf (cfwm--window-state window) 'minimized)
        (let ((frame (cfwm--window-frame window)))
          (when frame
            (cfwm-present-hide (cfwm--controller-presenter controller) frame))))
      ;; A minimized window keeps its record and its place in the stack: only
      ;; closing removes it, so it can always be restored.
      (when (eq id (cfwm--next-live-window controller))
        (let ((next (cfwm--next-live-window controller)))
          (when next (childframe-wm-focus controller next))))
      ;; the visible panes divide the area among themselves, so hiding one has
      ;; to place the others again or the survivor keeps the slot it shared
      (childframe-wm-retile controller)
      (cfwm--announce-focus controller)
      (cfwm--refresh-dock)
      id)))

(defun childframe-wm-restore (controller id)
  "Show a minimized window ID again and focus it.  Return non-nil when it existed."
  (let ((window (cfwm--window-record controller id)))
    (when window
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
  (setf (cfwm--controller-active controller) workspace)
  (dolist (window (cfwm--controller-window-list controller))
    (let ((frame (cfwm--window-frame window)))
      (when frame
        (if (and (eq (cfwm--window-workspace window) workspace)
                 (not (eq (cfwm--window-state window) 'minimized)))
            (cfwm-present-show (cfwm--controller-presenter controller) frame)
          (cfwm-present-hide (cfwm--controller-presenter controller) frame)))))
  (let ((next (cfwm--focused controller)))
    (when next (childframe-wm-focus controller next)))
  (childframe-wm-retile controller)
  (cfwm--refresh-dock)
  workspace)

(defun cfwm--controller-window-list (controller)
  "Return CONTROLLER's records, newest first."
  (delq nil (mapcar (lambda (id) (gethash id (cfwm--controller-windows controller)))
                    (cfwm--controller-stack controller))))

(declare-function cfwm-surface--hide-mode-line "childframe-wm-surface" (buffer))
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
      (cfwm-surface--hide-mode-line buffer)
      (setq cfwm-surface--controller controller
            cfwm-surface--pane-id id)
      (cfwm-surface--pane-mode 1))
    (cfwm-drag-bind-pane buffer)))

(defun cfwm--tab-show (window &optional controller)
  "Show the active tab of WINDOW, or the first one that still has a buffer.
Returns the tab it managed to show, or nil."
  (let ((tab (or (cfwm--window-active window)
                 (car (cfwm--window-tabs window)))))
    (when (and tab (buffer-live-p (cfwm--tab-buffer tab)))
      (let ((frame (cfwm--window-frame window)))
        (when (cfwm--live-frame-p frame)
          (let ((root (frame-root-window frame)))
            (unless (eq (window-buffer root) (cfwm--tab-buffer tab))
              (set-window-buffer root (cfwm--tab-buffer tab)))))
        ;; the tab that becomes visible has to answer the pane keys, the grip
        ;; and the edges, whichever buffer it shows.  The buffer the pane was
        ;; opened with is set up there too: the frame's own path cannot do it,
        ;; because a batch controller has no frame
        (cfwm--pane-buffer-setup (cfwm--tab-buffer tab)
                                 (or controller
                                     (and (cfwm--live-frame-p frame)
                                          (frame-parameter frame 'cfwm-controller)))
                                 (cfwm--window-id window))
        (setf (cfwm--window-title window) (cfwm--tab-title tab))
        (when (cfwm--live-frame-p (cfwm--window-frame window))
          (cfwm-surface--title-bar (cfwm--window-frame window)))
        tab))))

(defun childframe-wm-tab-select (controller id tab-id)
  "Show tab TAB-ID of pane ID.  Returns the tab, or nil when it is unknown."
  (let ((window (cfwm--window-record controller id)))
    (when (and window (cfwm--tab-select window tab-id))
      (cfwm--tab-show window controller))))

(defun childframe-wm-tab-next (controller id &optional n)
  "Move to another tab of pane ID, N steps forward (backward when negative).
The movement wraps, so one key walks the whole strip."
  (let* ((window (cfwm--window-record controller id))
         (tabs (and window (cfwm--window-tabs window))))
    (when (and tabs (cdr tabs))
      (let* ((n (or n 1))
             (ids (mapcar #'cfwm--tab-id tabs))
             (index (cl-position (cfwm--window-active-tab window) ids))
             (next (nth (mod (+ index n) (length ids)) ids)))
        (childframe-wm-tab-select controller id next)))))

(defun childframe-wm-tab-by-number (controller id number)
  "Show the NUMBERth tab of pane ID, counting from one."
  (let* ((window (cfwm--window-record controller id))
         (tabs (and window (cfwm--window-tabs window)))
         (tab (and tabs (nth (1- number) tabs))))
    (when tab
      (childframe-wm-tab-select controller id (cfwm--tab-id tab)))))

(defun childframe-wm-tab-add (controller id buffer &optional title)
  "Add BUFFER as a new tab of pane ID, show it, and return the tab."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (unless (buffer-live-p buffer)
      (signal 'childframe-wm-error (list "buffer is not live" buffer)))
    (cfwm--push-undo controller)
    (let ((tab (cfwm--tab-add window buffer title)))
      (cfwm--tab-show window controller)
      tab)))

(defun childframe-wm-tab-move (from-controller from-id tab-id to-controller to-id index)
  "Move tab TAB-ID out of pane FROM-ID into pane TO-ID at INDEX.
The tab leaves the source pane; a pane that would be left with no tab at all
closes, which is what moving the only thing it shows has to mean.  Returns the
tab, or nil when the move cannot happen."
  (let* ((source (cfwm--window-record from-controller from-id))
         (target (cfwm--window-record to-controller to-id))
         (tab (and source (cfwm--window-tab source tab-id)))
         (same (and (eq from-controller to-controller) (eq from-id to-id))))
    (when (and tab target (not same))
      (cfwm--push-undo from-controller)
      (let* ((tabs (cfwm--window-tabs target))
             (index (min (max 0 index) (length tabs)))
             ;; `cfwm--tab-remove' keeps the last tab, because a pane with
             ;; nothing to show is closed instead; taking the last tab is that
             ;; case, so it is handled here
             (last (null (cdr (cfwm--window-tabs source)))))
        (unless last (cfwm--tab-remove source tab-id))
        (setf (cfwm--window-tabs target)
              (append (cl-subseq tabs 0 index) (list tab)
                      (cl-subseq tabs index))
              (cfwm--window-active-tab target) tab-id
              (cfwm--window-title target) (cfwm--tab-title tab))
        (cfwm--tab-show target to-controller)
        ;; a pane left with nothing to show closes: moving its only tab means
        ;; the pane itself has no reason to stay
        (if last
            (ignore-errors (childframe-wm-close from-controller from-id))
          (cfwm--tab-show source from-controller))
        (childframe-wm-retile to-controller)
        tab))))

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
              (cfwm--tab-show window controller))
          (childframe-wm-close controller id))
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
         (buffer (read-buffer "Buffer for the new tab: " nil t)))
    (when (and id buffer)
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
    (when window
      (let ((active (cfwm--window-active-tab window)))
        (dolist (tab (cfwm--window-tabs window))
          (unless (eq (cfwm--tab-id tab) active)
            (cfwm--tab-remove window (cfwm--tab-id tab))))
        (cfwm--tab-select window active)
        (cfwm-surface--title-bar (cfwm--window-frame window))))))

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
  (setf (cfwm--controller-workspaces controller)
        (mapcar (lambda (name) (if (eq name from) to name))
                (cfwm--controller-workspaces controller)))
  (dolist (window (cfwm--controller-window-list controller))
    (when (eq (cfwm--window-workspace window) from)
      (setf (cfwm--window-workspace window) to)))
  (when (eq (cfwm--controller-active controller) from)
    (setf (cfwm--controller-active controller) to))
  to)

(defun childframe-wm-rename-current-workspace (name)
  "Rename the active workspace to NAME."
  (interactive
   (list (intern (read-string "New workspace name: "
                              (symbol-name (cfwm--controller-active
                                            (cfwm--active-controller)))))))
  (let* ((controller (cfwm--active-controller))
         (from (cfwm--controller-active controller)))
    (childframe-wm-rename-workspace controller from name)
    (childframe-wm-retile controller)))

(defun childframe-wm-new-workspace (name)
  "Add workspace NAME and switch to it."
  (interactive "sNew workspace name: ")
  (let ((controller (cfwm--active-controller)))
    (childframe-wm-add-workspace controller (intern name))
    (childframe-wm-retile controller)))

(defun childframe-wm-tab-goto (number)
  "Show the NUMBERth tab of the focused pane."
  (interactive "nTab number: ")
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id (user-error "No pane is focused"))
    (childframe-wm-tab-by-number controller id number)))

(defun childframe-wm-move-workspace (controller id workspace)
  "Move pane ID to WORKSPACE and lay the rest out again.
A pane that leaves takes its tabs with it; the layout it left behind closes up
because the tree no longer holds it."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (unless (memq workspace (cfwm--controller-workspaces controller))
      (signal 'childframe-wm-error (list "unknown workspace" workspace)))
    (cfwm--push-undo controller)
    (setf (cfwm--window-workspace window) workspace)
    (let ((tree (cfwm--controller-tree controller)))
      (when tree
        (let* ((ids (mapcar #'cfwm--window-id (cfwm--visible-windows controller)))
               (kept (cfwm-tree--keep tree ids)))
          (setf (cfwm--controller-tree controller) (and kept (cfwm-tree--balance kept))
                (cfwm--controller-tree-locked controller) (and kept t)))))
    (childframe-wm-retile controller)
    workspace))

(defun childframe-wm-move-focused-to-workspace (workspace)
  "Move the focused pane to WORKSPACE."
  (interactive
   (list (intern (completing-read "Workspace: "
                                  (mapcar #'symbol-name
                                          (cfwm--controller-workspaces
                                           (cfwm--active-controller)))))))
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
      (let ((saved (cfwm--window-saved window)))
        (setf (cfwm--window-rect window) saved)
        (setf (cfwm--window-saved window) nil)
        (let ((frame (cfwm--window-frame window)))
          (when frame
            (cfwm-present-move (cfwm--controller-presenter controller) frame saved)))
        (childframe-wm-focus controller id)
        saved))))

(defun childframe-wm-fit (controller id)
  "Size window ID to its content, within the parent frame.
Return the new rect.  Useful after the buffer grew, or for a window opened with
`:fit' non-nil.  The width follows the longest line and the height the number of
lines, bounded by the parent frame and by a usable minimum."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let* ((frame (cfwm--window-frame window))
           (parent (cfwm--parent-frame controller id))
           (rect (cfwm--window-rect window))
           (buffer (plist-get (cfwm--window-host window) :buffer)))
      (if (not (buffer-live-p buffer))
          rect
        (let* ((char-width (frame-char-width parent))
               (line-height (frame-char-height parent))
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
                           (min (frame-inner-width parent)
                                (+ text-width (* 3 char-width)))))
               (header (if (framep frame)
                           (window-header-line-height (frame-root-window frame))
                         0))
               (height (max (* 8 line-height)
                            (min (frame-inner-height parent)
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
the mode line and the minibuffer all live inside the frame, so the area stops
below the tab bar and above the mode line: a maximized or tiled window then
leaves both visible."
  (let* ((parent (cfwm--parent-frame controller nil))
         (root (frame-root-window parent))
         ;; the root window is an internal window: `window-pixel-edges' answers
         ;; for it, but every height query rejects it as not live.  A live
         ;; window of the same frame carries the same chrome metrics.
         (window (or (frame-selected-window parent)
                     (car (window-list parent))))
         (edges (window-pixel-edges root))
         (chrome (if (window-live-p window)
                     (+ (window-mode-line-height window)
                        (window-header-line-height window)
                        (window-tab-line-height window))
                   0)))
    (list (nth 0 edges)
          (nth 1 edges)
          (- (nth 2 edges) (nth 0 edges))
          (max 80 (- (nth 3 edges) (nth 1 edges) chrome)))))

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
      (_ (let ((mcount (min childframe-wm-master-count
                            (max 1 (1- count)))))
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
             (t (list childframe-wm-master-size
                      (- 1.0 childframe-wm-master-size)))))))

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

(defun cfwm--tile-cells (controller area count)
  "Return COUNT rectangles tiling AREA for CONTROLLER's tile style."
  (let ((shape (cfwm--tile-shape controller count)))
    (unless (equal (plist-get shape :area) area)
      (setq shape (cfwm--tile-shape-scale shape area)))
    (cfwm--cells-from-shape shape)))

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

(defun cfwm--tile-set-boundary (shape axis index coordinate)
  "Return SHAPE with boundary INDEX on AXIS placed at COORDINATE.
The panes either side trade the space they meet over, and each keeps at least
the minimum size, so the arrangement still fills the area after the move."
  (let* ((positions (if (eq axis 'x)
                        (copy-sequence (plist-get shape :x))
                      (copy-sequence (car (plist-get shape :y)))))
         (area (plist-get shape :area))
         (origin (if (eq axis 'x) (nth 0 area) (nth 1 area)))
         (total (if (eq axis 'x) (nth 2 area) (nth 3 area)))
         (minimum (if (eq axis 'x) cfwm--min-pane cfwm--min-row))
         (low (+ (if (> index 0) (nth (1- index) positions) origin) minimum))
         (high (- (if (< (1+ index) (length positions))
                     (nth (1+ index) positions)
                   (+ origin total))
                  minimum)))
    (when (and (>= index 0) (< index (length positions)) (<= low high))
      (let ((value (max low (min high (round coordinate)))))
        (unless (equal value (nth index positions))
          (setf (nth index positions) value)
          (if (eq axis 'x)
              (setf (plist-get shape :x) positions)
            (setf (plist-get shape :y)
                  (cons positions (cdr (plist-get shape :y))))))))
    shape))

(defun cfwm--tile-seam (controller id edge)
  "Return (AXIS INDEX SHAPE COLUMN POSITION) for the boundary at EDGE of pane ID.
An outer edge has no seam: moving it would tear the arrangement away from the
area it fills, so it stays put."
  (let* ((windows (cfwm--visible-windows controller))
         (count (length windows))
         (window (cfwm--window-record controller id))
         (rect (and window (cfwm--window-rect window)))
         (shape (cfwm--tile-shape controller count))
         (tolerance (max 10 (* 2 childframe-wm-tile-gap))))
    (when (and rect (> count 1))
      (pcase edge
        ((or 'left 'right)
         (let* ((value (if (eq edge 'right)
                           (+ (nth 0 rect) (nth 2 rect))
                         (nth 0 rect)))
                (index (cfwm--tile-nearest (cfwm--tile-boundaries shape 'x)
                                           value tolerance)))
           (when index
             (list 'x index shape nil (nth index (plist-get shape :x))))))
        ((or 'top 'bottom)
         (let* ((value (if (eq edge 'bottom)
                           (+ (nth 1 rect) (nth 3 rect))
                         (nth 1 rect)))
                (column (cfwm--tile-column-at shape (nth 0 rect)))
                (positions (and column (nth column (plist-get shape :y))))
                (index (and positions
                            (cfwm--tile-nearest positions value tolerance))))
           (when index
             (list 'y index shape column (nth index positions)))))))))

(defun cfwm--split-area (area count style)
  "Split AREA into COUNT rectangles using STYLE, with equal shares."
  (cfwm--cells-from-shape (cfwm--tile-shape-derive style count area)))

(defun cfwm--visible-windows (controller)
  "Return the windows of CONTROLLER that are visible in the active workspace."
  (seq-filter (lambda (window)
                (and (not (eq (cfwm--window-state window) 'minimized))
                     (eq (cfwm--window-workspace window)
                         (cfwm--controller-active controller))))
              (cfwm--stable-windows controller)))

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
A tiled pane stops short of the boundary it shares; a pane in another layout
owns its own rectangle, so there the drawn edge is the stored one.  The keyboard
steps from what the user can see, so the layouts are told apart here rather than
in `childframe-wm-resize-to', which speaks seams."
  (if (eq (cfwm--controller-layout controller) 'tile)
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
The tree decides the proportions, and the panes paint the gutter, so a drop and
a split share one set of seams."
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
         (cells (cfwm--inset
                 (mapcar (lambda (cell)
                           (list (nth 1 cell) (nth 2 cell) (nth 3 cell) (nth 4 cell)))
                         (cfwm-tree--rects tree left top
                                           (nth 2 area) (nth 3 area)))
                 area)))
    (cl-loop for id in ids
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

(defun cfwm--leaf-parent (node id)
  "Return the split whose child is the leaf of ID, or nil."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node) nil)
   ((or (cfwm-tree--child-leaf-p (cfwm-tree--first node) id)
        (cfwm-tree--child-leaf-p (cfwm-tree--second node) id))
    node)
   (t (or (cfwm--leaf-parent (cfwm-tree--first node) id)
          (cfwm--leaf-parent (cfwm-tree--second node) id)))))

(defun cfwm--split-extent (controller parent)
  "Return the pixel length of PARENT along its own axis, as CONTROLLER placed it.
The split's length is measured from the panes themselves rather than from the
tree: a nested split covers less than the whole area, and only the placed
rectangles know how much less."
  (let* ((ids (cfwm-tree--leaves parent))
         (rects (delq nil (mapcar (lambda (id)
                                    (let ((window (cfwm--window-record controller id)))
                                      (and window (cfwm--window-rect window))))
                                  ids))))
    (when rects
      (if (eq (cfwm-tree--axis parent) 'h)
          (- (apply #'max (mapcar (lambda (r) (+ (nth 0 r) (nth 2 r))) rects))
             (apply #'min (mapcar #'car rects)))
        (- (apply #'max (mapcar (lambda (r) (+ (nth 1 r) (nth 3 r))) rects))
           (apply #'min (mapcar (lambda (r) (nth 1 r)) rects)))))))

(defun cfwm--tree-resize-edge (controller id edge pixels)
  "Move the tree boundary at EDGE of pane ID by PIXELS.
Only the edge a split actually divides can move: a leaf's shared edge is the
one on the far side of its parent split from the leaf itself.  Returning nil
means the edge belongs to the grid, and the caller leaves the layout alone.
Returns the new ratio, or nil."
  (let* ((tree (cfwm--controller-tree controller))
         (parent (cfwm--leaf-parent tree id))
         (axis (and parent (cfwm-tree--axis parent)))
         (firstp (and parent (cfwm-tree--child-leaf-p (cfwm-tree--first parent) id)))
         (secondp (and parent (cfwm-tree--child-leaf-p (cfwm-tree--second parent) id)))
         ;; the shared edge of the first child sits on its right or bottom, and
         ;; the same edge belongs to the second child as its left or top
         (shared (pcase edge
                   ('right (and firstp (eq axis 'h)))
                   ('left (and secondp (eq axis 'h)))
                   ('bottom (and firstp (eq axis 'v)))
                   ('top (and secondp (eq axis 'v)))))
         (length (and parent (cfwm--split-extent controller parent))))
    (when (and shared (> (or length 0) 0))
      (let* ((delta (/ (float pixels) length))
             (ratio (if (memq edge '(right bottom))
                        (+ (cfwm-tree--ratio parent) delta)
                      (- (cfwm-tree--ratio parent) delta)))
             (new (max 0.12 (min 0.88 ratio))))
        (setf (cfwm--controller-tree controller)
              (cfwm--tree-set-ratio tree parent new))
        ;; the user has just decided the proportions, so a later rebuild must
        ;; keep them instead of dividing the area evenly again
        (setf (cfwm--controller-tree-locked controller) t)
        new))))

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
  (let* ((windows (cfwm--visible-windows controller))
         (shape (cfwm--tile-shape controller (length windows)))
         (before (copy-sequence shape))
         (x (car position))
         (y (cdr position)))
    (dolist (side sides)
      (let ((seam (cfwm--tile-seam controller id side)))
        (when seam
          (cfwm--tile-set-boundary shape (nth 0 seam) (nth 1 seam)
                                   (cfwm--seam-of-edge side
                                                       (if (eq (nth 0 seam) 'x) x y))))))
    ;; a sample that asks for the boundary it already has must not repaint: the
    ;; window server is the expensive part of a drag, and a slow sample would
    ;; otherwise queue another, and another
    (unless (equal before shape)
      (setf (cfwm--controller-tile-weights controller) shape)
      (childframe-wm-retile controller))
    (cfwm--window-rect (cfwm--window-record controller id))))

(defun cfwm--tree-set-boundary (controller id edge coordinate)
  "Move the tree boundary shared by pane ID toward COORDINATE on EDGE's axis.
Returns the new ratio, or nil when that edge is not a split the pane owns."
  (let* ((tree (cfwm--controller-tree controller))
         (parent (cfwm--leaf-parent tree id))
         (axis (and parent (cfwm-tree--axis parent)))
         (firstp (and parent (cfwm-tree--child-leaf-p (cfwm-tree--first parent) id)))
         (secondp (and parent (cfwm-tree--child-leaf-p (cfwm-tree--second parent) id)))
         (shared (pcase edge
                   ('right (and firstp (eq axis 'h)))
                   ('left (and secondp (eq axis 'h)))
                   ('bottom (and firstp (eq axis 'v)))
                   ('top (and secondp (eq axis 'v)))))
         (extent (and shared (cfwm--split-extent controller parent))))
    (when (and extent (> extent 0))
      (let* ((ids (cfwm-tree--leaves parent))
             (rects (delq nil (mapcar (lambda (leaf)
                                        (let ((window (cfwm--window-record controller leaf)))
                                          (and window (cfwm--window-rect window))))
                                      ids)))
             (begin (if (eq axis 'h)
                        (apply #'min (mapcar (lambda (r) (nth 0 r)) rects))
                      (apply #'min (mapcar (lambda (r) (nth 1 r)) rects))))
             (ratio (max 0.12 (min 0.88 (/ (float (- coordinate begin)) extent)))))
        (setf (cfwm--controller-tree controller)
              (cfwm--tree-set-ratio tree parent ratio)
              (cfwm--controller-tree-locked controller) t)
        ratio))))

(defun cfwm--tree-resize-to (controller id sides position)
  "Place the split boundaries at SIDES of pane ID at POSITION."
  (dolist (side sides)
    (cfwm--tree-set-boundary controller id side
                             (if (eq (cfwm--axis-of side) 'x)
                                 (car position)
                               (cdr position))))
  (childframe-wm-retile controller)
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
    (pcase (cfwm--controller-layout controller)
      ('floating
       (let* ((old (cfwm--window-rect window))
              (rect (cfwm--floating-resized-rect old sides
                                                 (car position) (cdr position)))
              (frame (cfwm--window-frame window)))
         (unless (equal old rect)
           (setf (cfwm--window-rect window) rect)
           (when (framep frame)
             (cfwm-present-move (cfwm--controller-presenter controller) frame rect)))
         rect))
      ('tile (cfwm--tile-resize-to controller id sides position))
      (_ (cfwm--tree-resize-to controller id sides position)))))

(defun cfwm--tile-seam-position (controller id edge)
  "Return where the tile boundary at EDGE of pane ID really is, in screen pixels."
  (or (nth 4 (cfwm--tile-seam controller id edge))
      (cfwm--boundary-position (cfwm--window-rect (cfwm--window-record controller id))
                               edge)))

(defun cfwm--tree-seam-position (controller id edge)
  "Return where the tree boundary at EDGE of pane ID really is, in screen pixels."
  (let* ((tree (cfwm--controller-tree controller))
         (parent (cfwm--leaf-parent tree id))
         (axis (and parent (cfwm-tree--axis parent)))
         (ids (and parent (cfwm-tree--leaves parent)))
         (rects (delq nil (mapcar (lambda (leaf)
                                    (let ((window (cfwm--window-record controller leaf)))
                                      (and window (cfwm--window-rect window))))
                                  ids)))
         (firstp (and parent (cfwm-tree--child-leaf-p (cfwm-tree--first parent) id)))
         (secondp (and parent (cfwm-tree--child-leaf-p (cfwm-tree--second parent) id)))
         (shared (pcase edge
                   ('right (and firstp (eq axis 'h)))
                   ('left (and secondp (eq axis 'h)))
                   ('bottom (and firstp (eq axis 'v)))
                   ('top (and secondp (eq axis 'v))))))
    (when (and shared rects)
      (let* ((horizontal (eq axis 'h))
             (begin (if horizontal
                        (apply #'min (mapcar (lambda (r) (nth 0 r)) rects))
                      (apply #'min (mapcar (lambda (r) (nth 1 r)) rects))))
             (end (if horizontal
                      (apply #'max (mapcar (lambda (r) (+ (nth 0 r) (nth 2 r))) rects))
                    (apply #'max (mapcar (lambda (r) (+ (nth 1 r) (nth 3 r))) rects)))))
        (+ begin (round (* (- end begin) (cfwm-tree--ratio parent))))))))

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
Does nothing while the layout is `floating'.  Returns the number of windows it
placed."
  (cfwm--present-mat controller)
  (when (memq (cfwm--controller-layout controller) '(tile tree))
    (let ((rects (if (eq (cfwm--controller-layout controller) 'tree)
                     (cfwm--tree-rects controller (cfwm--visible-windows controller))
                   (cfwm--tile-rects controller (cfwm--visible-windows controller)))))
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

(defun childframe-wm-tree-drop (controller dragged target side)
  "Release DRAGGED on TARGET's SIDE and lay the panes out again.
Returns the new tree.  TARGET keeps the half the preview left uncovered."
  (cfwm--ensure-tree-layout controller)
  (let* ((ids (mapcar #'cfwm--window-id (cfwm--visible-windows controller)))
         (tree (or (cfwm--controller-tree controller) (cfwm-tree--build ids)))
         (placed (cfwm-tree--split-at tree target dragged side))
         (placed (when placed (cfwm-tree--balance placed))))
    (when placed
      (cfwm--push-undo controller)
      (setf (cfwm--controller-tree controller) placed
            (cfwm--controller-tree-locked controller) t)
      (childframe-wm-retile controller))
    (cfwm--controller-tree controller)))

(defvar cfwm-undo-limit 20
  "How many layout changes the undo history keeps.")

(defvar cfwm--undo-stack nil
  "Snapshots of the layout, newest first.
A snapshot is the split tree: the arrangement is what a user means to take
back, and the buffers a pane shows are not something an undo should touch.")

(defun cfwm--push-undo (controller)
  "Remember CONTROLLER's layout and tabs before they change.
The tabs are kept as the records themselves: undoing a closed tab has to bring
the tab back, and a list of ids would only describe tabs that already exist."
  (when (cfwm--controller-tree controller)
    (push (list :tree (cfwm--controller-tree controller)
                :ids (mapcar #'cfwm--window-id (cfwm--visible-windows controller))
                :tabs (mapcar (lambda (window)
                                (cons (cfwm--window-id window)
                                      (list (copy-sequence (cfwm--window-tabs window))
                                            (cfwm--window-active-tab window))))
                              (cfwm--controller-window-list controller)))
          cfwm--undo-stack)
    (when (> (length cfwm--undo-stack) cfwm-undo-limit)
      (setq cfwm--undo-stack (cl-subseq cfwm--undo-stack 0 cfwm-undo-limit)))))

(defun childframe-wm-undo (&optional controller)
  "Put the layout back the way it was before the last change.
CONTROLLER defaults to the one whose pane holds the keyboard."
  (interactive)
  (let ((controller (or controller (cfwm--active-controller))))
    (if (null cfwm--undo-stack)
        (user-error "Nothing to undo")
      (let* ((snapshot (pop cfwm--undo-stack))
             (tree (plist-get snapshot :tree))
             (known (plist-get snapshot :ids))
             (now (mapcar #'cfwm--window-id (cfwm--visible-windows controller))))
        ;; a pane the snapshot never knew came from the change being undone
        (dolist (id now)
          (unless (memq id known)
            (ignore-errors (childframe-wm-close controller id))))
        ;; the tabs come back as they were, including a tab that was closed
        (dolist (entry (plist-get snapshot :tabs))
          (let ((window (cfwm--window-record controller (car entry))))
            (when window
              (setf (cfwm--window-tabs window) (copy-sequence (nth 0 (cdr entry)))
                    (cfwm--window-active-tab window) (nth 1 (cdr entry))))))
        (let* ((ids (mapcar #'cfwm--window-id (cfwm--visible-windows controller)))
               (kept (cfwm-tree--keep tree ids)))
          (setf (cfwm--controller-tree controller) kept
                (cfwm--controller-tree-locked controller) (and kept t))
          (dolist (window (cfwm--controller-window-list controller))
            (ignore-errors (cfwm--tab-show window controller)))
          (childframe-wm-retile controller)
          (message "Layout undone"))))))

(defun childframe-wm-split (controller id side)
  "Split pane ID along SIDE, showing the same buffer in both halves.
SIDE is `left', `right', `top' or `bottom' and names where the new pane goes.
This is what a window split means here: a pane holds exactly one window, so a
split makes a second pane and hands its geometry to the layout."
  (let ((record (cfwm--window-record controller id)))
    (unless record
      (signal 'childframe-wm-error (list "unknown window" id)))
    (cfwm--ensure-tree-layout controller)
    (cfwm--push-undo controller)
    (let* ((host (cfwm--window-host record))
           (new-id (childframe-wm-open controller
                                       :title (cfwm--window-title record)
                                       :buffer (plist-get host :buffer)
                                       :workspace (cfwm--window-workspace record)))
           (ids (mapcar #'cfwm--window-id (cfwm--visible-windows controller)))
           (tree (or (cfwm--controller-tree controller) (cfwm-tree--build ids)))
           (placed (cfwm-tree--split-at tree id new-id side)))
      (when placed
        (setf (cfwm--controller-tree controller) (cfwm-tree--balance placed)
              (cfwm--controller-tree-locked controller) t))
      (childframe-wm-retile controller)
      new-id)))

(defun childframe-wm-split-focused (side)
  "Split the focused pane along SIDE."
  (interactive
   (list (intern (completing-read "Side: " '("left" "right" "top" "bottom")))))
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

(defun childframe-wm-focus-direction (directory &optional controller)
  "Focus the pane next to the current one in DIRECTION.
DIRECTION is `left', `right', `up' or `down'.  The nearest pane whose centre
lies that way wins, so a pane beside the cursor is chosen even when the two are
not the same size.  CONTROLLER defaults to the one the keyboard is in."
  (interactive
   (list (intern (completing-read "Direction: "
                                  '("left" "right" "up" "down")))))
  (let* ((controller (or controller (cfwm--active-controller)))
         (current (cfwm--current-pane controller))
         (record (and current (cfwm--window-record controller current)))
         (rect (and record (cfwm--window-rect record))))
    (unless rect
      (user-error "No pane is focused"))
    (let* ((centre (cfwm--rect-centre rect))
           (cx (car centre))
           (cy (cdr centre))
           (best nil)
           (best-distance most-positive-fixnum))
      (dolist (window (cfwm--visible-windows controller))
        (unless (eq (cfwm--window-id window) current)
          (let* ((other (cfwm--window-rect window))
                 (oc (cfwm--rect-centre other))
                 (dx (- (car oc) cx))
                 (dy (- (cdr oc) cy))
                 (along (pcase directory
                          ('left (- dx))
                          ('right dx)
                          ('up (- dy))
                          ('down dy)))
                 (across (if (memq directory '(left right)) (abs dy) (abs dx))))
            (when (and (> along 0) (< (+ along across) best-distance))
              (setq best-distance (+ along across)
                    best (cfwm--window-id window))))))
      (if best
          (childframe-wm-focus controller best)
        (user-error "No pane to the %s" directory)))))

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

(defvar cfwm-home-state nil
  "What the last trip home put away: (FRAME CONTROLLER IDS).")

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
opened.  Pressing it again brings the same panes back.  Nothing is closed, so a
trip home cannot lose work."
  (interactive)
  (let ((frame (selected-frame)))
    (if (and (consp cfwm-home-state)
             (cfwm--live-frame-p (nth 0 cfwm-home-state))
             (or (eq frame (nth 0 cfwm-home-state))
                 (eq frame (cfwm--top-frame (nth 0 cfwm-home-state)))))
        (let* ((main (nth 0 cfwm-home-state))
               (controller (nth 1 cfwm-home-state))
               (ids (nth 2 cfwm-home-state))
               (first nil))
          (setq cfwm-home-state nil)
          (dolist (id ids)
            (ignore-errors (childframe-wm-restore controller id))
            (setq first (or first
                            (let ((window (cfwm--window-record controller id)))
                              (and window (cfwm--window-frame window))))))
          (childframe-wm-retile controller)
          (let ((frame (or (and (cfwm--live-frame-p first) first) main)))
            (when (cfwm--live-frame-p frame)
              (select-frame-set-input-focus frame)))
          ids)
      (let* ((controller (cfwm--active-controller))
             (main (cfwm--top-frame frame))
             (ids (mapcar #'cfwm--window-id (cfwm--visible-windows controller))))
        (when ids
          (dolist (id ids) (ignore-errors (childframe-wm-minimize controller id)))
          (setq cfwm-home-state (list main controller ids)))
        (when (cfwm--live-frame-p main)
          (select-frame-set-input-focus main))
        ids))))

(defun childframe-wm-set-layout (controller layout)
  "Switch CONTROLLER to LAYOUT, either `floating' or `tile'.
Returns LAYOUT.  Switching to `tile' places the windows right away; switching
back to `floating' leaves them where the tiling put them, so the user can carry
on from there."
  (unless (memq layout '(floating tile tree))
    (signal 'childframe-wm-error (list "unknown layout" layout)))
  (setf (cfwm--controller-layout controller) layout)
  (unless (eq layout 'tile)
    (setf (cfwm--controller-tile-weights controller) nil))
  (when (eq layout 'tree)
    ;; asking for the tree layout again is how a user gets a clean, balanced
    ;; arrangement back; keeping the lock would rebuild the arrangement they
    ;; are asking to be rid of
    (setf (cfwm--controller-tree controller) nil
          (cfwm--controller-tree-locked controller) nil))
  (childframe-wm-retile controller)
  (cfwm--refresh-dock)
  layout)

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
        ;; plain text: a symbol glyph has no face in every font and renders as
        ;; a box, which reads as a broken indicator rather than a layout name
        (propertize (format " 布局 %s " (cfwm-layout-label
                                          (cfwm--controller-layout controller)))
                    'face 'mode-line-emphasis
                    'mouse-face 'mode-line-highlight
                    'help-echo "当前布局，点一下切换（C-c w L）"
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

(defun cfwm-layout-label (layout)
  "Return the name of LAYOUT as the user sees it.
There are three answers, not five: `tile' is tiling with an arrangement the
program chooses, `tree' is tiling shaped by the user's own splits, and
`floating' is free placement.  How the tiled arrangement divides space is a
setting (`childframe-wm-tile-style'), not a fourth layout name."
  (pcase layout
    ('tree "分割")
    ('tile "平铺")
    ('floating "浮动")
    (_ (format "%s" layout))))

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
    (let ((first (cl-loop for other in (cfwm--controller-window-list controller)
                          minimize (cfwm--window-order other))))
      (setf (cfwm--window-order window) (1- first)))
    (childframe-wm-retile controller)
    id))

(defun childframe-wm-swap-master-focused ()
  "Bring the focused window of the default controller to the master slot."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--focused controller)))
    (and id (childframe-wm-swap-master controller id))))

(defun childframe-wm-set-tile-style (style)
  "Set `childframe-wm-tile-style' to STYLE and retile the default controller."
  (interactive
   (list (intern (completing-read "Tile style: " '("master" "grid" "columns") nil t))))
  (setq childframe-wm-tile-style style)
  (childframe-wm-retile (cfwm--active-controller))
  style)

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
    (setf (cfwm--controller-active controller) (cfwm--window-workspace window))
    (let ((frame (cfwm--window-frame window)))
      (when frame
        (cfwm-present-raise (cfwm--controller-presenter controller) frame)))
    (cfwm--announce-focus controller)
    id))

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
           (buffer (and window (plist-get (cfwm--window-host window) :buffer))))
      (when (buffer-live-p buffer)
        (let* ((line (with-current-buffer buffer (format-mode-line mode-line-format)))
               (text (concat (cfwm--window-title window)
                             (if (string-empty-p line) "" (concat "  " line)))))
          (message "%s" (truncate-string-to-width
                         text (frame-width (selected-frame)) nil nil "…")))))))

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
  "Return TREE with each numeric leaf replaced by the id at that index in IDS."
  (cond
   ((null tree) nil)
   ((cfwm-tree--leaf-p tree)
    (cfwm-tree--leaf (or (nth (cdr tree) ids) (car ids))))
   (t (cfwm-tree--split (cfwm-tree--axis tree) (cfwm-tree--ratio tree)
                        (cfwm--tree-from-index (cfwm-tree--first tree) ids)
                        (cfwm--tree-from-index (cfwm-tree--second tree) ids)))))

(defun childframe-wm-session (controller)
  "Return a saved form of CONTROLLER's windows."
  (list :version 2
        :active (cfwm--controller-active controller)
        :workspaces (copy-sequence (cfwm--controller-workspaces controller))
        :layout (cfwm--controller-layout controller)
        ;; the tree is the arrangement; the rectangles are only a fallback for
        ;; the floating layout, which has no tree
        ;; the tree was built from the order the panes were opened in, so the
        ;; indices have to be counted in that order: the hash order the records
        ;; happen to sit in would name a different pane for every leaf
        :order (mapcar #'cfwm--window-id (cfwm--stable-windows controller))
        :tree (let ((tree (cfwm--controller-tree controller)))
                (and tree
                     (cfwm--tree-to-index
                      tree
                      (mapcar #'cfwm--window-id
                              (cfwm--stable-windows controller)))))
        :windows (mapcar
                  (lambda (window)
                    (list :title (cfwm--window-title window)
                          :workspace (cfwm--window-workspace window)
                          :rect (copy-sequence (cfwm--window-rect window))
                          :minimized (eq (cfwm--window-state window) 'minimized)
                          :active-tab (cfwm--window-active-tab window)
                          :tabs (mapcar
                                 (lambda (tab)
                                   (let ((buffer (cfwm--tab-buffer tab)))
                                     (list :id (cfwm--tab-id tab)
                                           :title (cfwm--tab-title tab)
                                           :point (and (buffer-live-p buffer)
                                                       (with-current-buffer buffer
                                                         (point)))
                                           :file (and (buffer-live-p buffer)
                                                      (buffer-file-name buffer))
                                           :buffer (and (buffer-live-p buffer)
                                                        (buffer-name buffer)))))
                                 (cfwm--window-tabs window))))
                  ;; the same order as `:order', so a saved index means the
                  ;; pane it was computed from
                  (cfwm--stable-windows controller))))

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
         (controller (or controller (cfwm--active-controller))))
    (unless (file-readable-p file)
      (user-error "没有保存的会话：%s" file))
    (with-temp-buffer
      (insert-file-contents file)
      (goto-char (point-min))
      (let* ((saved (read (current-buffer)))
             (count 0)
             (created nil))
        ;; the arrangement that comes back has to be the saved one, so what is
        ;; open now goes first instead of standing next to it
        (dolist (pane (cfwm--controller-window-list controller))
          (childframe-wm-close controller (cfwm--window-id pane)))
        (dolist (entry (plist-get saved :windows))
          (let* ((tabs (or (plist-get entry :tabs) (list entry)))
                 (opened nil))
            (dolist (tab tabs)
              (let ((buffer (or (and (plist-get tab :file)
                                     (find-file-noselect (plist-get tab :file)))
                                (get-buffer (plist-get tab :buffer)))))
                (when buffer
                  (let ((id (if (null opened)
                                (childframe-wm-open
                                 controller
                                 :buffer buffer
                                 :title (plist-get tab :title)
                                 :workspace (plist-get entry :workspace)
                                 :intent (cons 'rect (plist-get entry :rect)))
                              (childframe-wm-tab-add controller opened buffer
                                                     (plist-get tab :title)))))
                    (unless opened
                      (setq opened id)
                      ;; the saved tree names panes by the order they were
                      ;; saved in, so the order they are made in is what the
                      ;; indices have to be translated against
                      (push id created))
                    (when (and (plist-get tab :point) (buffer-live-p buffer))
                      (with-current-buffer buffer
                        (goto-char (min (plist-get tab :point) (point-max)))))))))
            (when opened
              (let ((wanted (plist-get entry :active-tab)))
                (when wanted
                  (ignore-errors (childframe-wm-tab-select controller opened wanted))))
              (when (plist-get entry :minimized)
                (childframe-wm-minimize controller opened))
              (setq count (1+ count)))))
        ;; the arrangement is restored as a whole: reopening panes builds a
        ;; fresh balanced tree, which is not the one the user left.  The saved
        ;; tree names panes by their saved position, so it is translated to the
        ;; ids the reopening just handed out.
        (let* ((fresh (nreverse created))
               (tree (let ((saved-tree (plist-get saved :tree)))
                       (and saved-tree (cfwm--tree-from-index saved-tree fresh)))))
          (when tree
            (setf (cfwm--controller-tree controller) tree
                  (cfwm--controller-tree-locked controller) t))
          (when (memq (plist-get saved :layout) '(tile tree))
            (childframe-wm-set-layout controller (plist-get saved :layout))
            (when tree
              ;; set-layout clears the tree it was just given; put it back
              (setf (cfwm--controller-tree controller) tree
                    (cfwm--controller-tree-locked controller) t)
              (childframe-wm-retile controller))))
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
        ('kill (when (buffer-live-p buffer) (kill-buffer buffer)))
        ('bury (when (buffer-live-p buffer) (bury-buffer buffer)))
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
  "Focus the newest live window in CONTROLLER, if any."
  (let ((next (cl-find-if
               (lambda (id)
                 (let ((window (gethash id (cfwm--controller-windows controller))))
                   (and window (not (eq (cfwm--window-state window) 'minimized)))))
               (cfwm--controller-history controller))))
    (when next (childframe-wm-focus controller next))))

(declare-function cfwm-dock-tabs "childframe-wm-dock" ())
(declare-function cfwm-dock-labels "childframe-wm-dock" ())
(declare-function childframe-wm-dock-enabled-p "childframe-wm-dock" ())
(declare-function childframe-wm-dock-enable "childframe-wm-dock" ())
(declare-function childframe-wm-dock-disable "childframe-wm-dock" ())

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

(defun cfwm--active-controller ()
  "Return the controller of the pane holding the keyboard.
The selected frame answers first, then the buffer the command runs in: a command
started from the parent frame has no pane frame selected, and a buffer shown in
two panes carries only the last pane's name.  A pane whose controller has no
record of it is a leftover from before a reload, so it is skipped rather than
answered: commands sent there would silently do nothing.  The default controller
is the last resort."
  (or (cfwm--frame-controller (selected-frame))
      (and (boundp 'cfwm-surface--controller) cfwm-surface--controller
           (> (hash-table-count (cfwm--controller-windows cfwm-surface--controller)) 0)
           cfwm-surface--controller)
      (cfwm--frame-controller (cfwm--top-frame (selected-frame)))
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
    (list 'rect (+ (nth 0 area) 40 (- offset))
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
  "Focus the next window in the stack, N times."
  (interactive "p")
  (let* ((controller (cfwm--active-controller))
         (stack (cfwm--controller-stack controller)))
    (when stack
      (let* ((steps (or n 1))
             (id (nth (mod steps (length stack)) stack)))
        (childframe-wm-focus controller id)
        id))))

(defun childframe-wm-minimize-focused ()
  "Minimize the focused window of the default controller."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--focused controller)))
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
    (let ((id (if (cdr minimized)
                  (intern (completing-read "Restore: "
                                           (mapcar (lambda (window)
                                                     (symbol-name (cfwm--window-id window)))
                                                   (mapcar (lambda (w) (cfwm--window-record controller w))
                                                           minimized))))
                (car minimized))))
      (childframe-wm-restore controller id))))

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
`C-x 1' means `delete-other-windows', and in a layout of panes the arrangement
is what other windows are: hiding them leaves the focused pane as the only one
to place.  Hiding is not closing, so pressing it again brings them back."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (workspace (cfwm--controller-active controller))
         (visible (cfwm--visible-windows controller))
         (hidden (cl-remove-if-not
                  (lambda (window)
                    (and (eq (cfwm--window-workspace window) workspace)
                         (eq (cfwm--window-state window) 'minimized)))
                  (cfwm--controller-window-list controller))))
    (cond
     ((and id (= 1 (length visible)) hidden)
      (dolist (window hidden)
        (childframe-wm-restore controller (cfwm--window-id window)))
      (childframe-wm-focus controller id)
      (message "窗格已恢复"))
     (id
      (dolist (window visible)
        (unless (eq (cfwm--window-id window) id)
          (childframe-wm-minimize controller (cfwm--window-id window))))
      (childframe-wm-focus controller id)
      (message "只显示当前窗格"))
     (t (user-error "No pane is focused")))))

(defun childframe-wm-move-focused (dx dy)
  "Move the focused window of the default controller by DX and DY pixels."
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--focused controller)))
    (and id (childframe-wm-move controller id dx dy))))

(defun childframe-wm-resize-focused (dw dh)
  "Change the focused pane's size by DW and DH pixels.
The keyboard follows the same rule as the mouse: in an arrangement the
neighbour across the boundary gives up the space, so the layout stays tiled, and
in a floating one only this pane changes."
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--focused controller)))
    (when id
      (if (eq (cfwm--controller-layout controller) 'floating)
          (childframe-wm-resize controller id dw dh)
        (progn
          (unless (zerop dw)
            (childframe-wm-resize-edge controller id (if (> dw 0) 'right 'left)
                                       (abs dw)))
          (unless (zerop dh)
            (childframe-wm-resize-edge controller id (if (> dh 0) 'bottom 'top)
                                       (abs dh)))
          (cfwm--window-rect (cfwm--window-record controller id)))))))

(declare-function cfwm--window-fit "childframe-wm-record" (window))

(defvar childframe-wm-command-map)

(defconst childframe-wm-nudge-step 10
  "Pixels one arrow key moves or resizes a window.")

(defun childframe-wm-nudge ()
  "Move the focused window by an arrow key, or resize it with Shift held.
The prefix stays armed afterwards, so the arrows can be held down."
  (interactive)
  (let* ((key (event-basic-type last-command-event))
         (resize (and (memq 'shift (event-modifiers last-command-event)) t))
         (dx (pcase key ('left (- childframe-wm-nudge-step))
                  ('right childframe-wm-nudge-step) (_ 0)))
         (dy (pcase key ('up (- childframe-wm-nudge-step))
                  ('down childframe-wm-nudge-step) (_ 0))))
    (if resize
        (childframe-wm-resize-focused dx dy)
      (childframe-wm-move-focused dx dy))
    (set-transient-map childframe-wm-command-map)))

(defun childframe-wm-close-focused ()
  "Close the focused window of the default controller."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--focused controller)))
    (and id (childframe-wm-close controller id))))

(defvar-keymap childframe-wm-command-map
  :doc "Prefix map of `childframe-wm-mode'."
  "f" #'childframe-wm-open-file
  "b" #'childframe-wm-open-buffer
  "n" #'childframe-wm-cycle
  "c" #'childframe-wm-close-focused
  "r" #'childframe-wm-restore-window
  "m" #'childframe-wm-minimize-focused
  "w" #'childframe-wm-switch-workspace-interactively
  "M" #'childframe-wm-toggle-maximize-focused
  "L" #'childframe-wm-toggle-layout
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
  "1" #'childframe-wm-tab-goto
  "2" #'childframe-wm-tab-goto
  "3" #'childframe-wm-tab-goto
  "4" #'childframe-wm-tab-goto
  "5" #'childframe-wm-tab-goto
  "6" #'childframe-wm-tab-goto
  "7" #'childframe-wm-tab-goto
  "8" #'childframe-wm-tab-goto
  "9" #'childframe-wm-tab-goto)

(defvar-keymap childframe-wm-mode-map
  :doc "Key map of `childframe-wm-mode'."
  "C-c w" childframe-wm-command-map)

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

(define-minor-mode childframe-wm-dock-mode
  "Show the windows of the active workspace in the tab bar."
  :global t
  :lighter nil
  :group 'childframe-wm
  (require 'childframe-wm-dock)
  (if childframe-wm-dock-mode
      (childframe-wm-dock-enable)
    (childframe-wm-dock-disable)))

(define-minor-mode childframe-wm-mode
  "Install the window manager's key map and its layout indicator."
  :global t
  :group 'childframe-wm
  :keymap childframe-wm-mode-map
  (if childframe-wm-mode
      (progn
        (cfwm-layout-indicator-on)
        ;; a reload leaves the previous session's panes on the screen with
        ;; nothing that can close them; they go as soon as a command runs
        (add-hook 'post-command-hook #'cfwm-surface--sweep))
    (remove-hook 'post-command-hook #'cfwm-surface--sweep)
    (cfwm-layout-indicator-off)))

(provide 'childframe-wm)
;;; childframe-wm.el ends here
