;;; childframe-wm.el --- Manage floating windows in child frames -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later
;; Author: Kinneyzhang <kinneyzhang666@gmail.com>
;; Version: 0.3.0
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
;; Load this package with (require 'childframe-wm) and enable
;; `childframe-wm-mode'.  Only the interfaces listed below are supported for
;; use by other packages; unlisted symbols are internal even without a double
;; hyphen.  This file is the only public API inventory.
;;
;; ---- Entry mode & keymaps ----
;;
;; Function: childframe-wm-mode (&optional arg)
;;;###autoload (autoload 'childframe-wm-mode "childframe-wm" nil t)
;; Single global minor mode enabling `childframe-wm': pane chrome mouse
;; handling, the on-demand top taskbar (`childframe-wm-dock-style'), special
;; `display-buffer' routing (`childframe-wm-display-buffer-action'), the
;; fallback mode-line layout indicator, and session auto-save on exit
;; (`childframe-wm-session-file').  Binds no global keyboard prefix by default;
;; bind individual `childframe-wm-*' commands or bind `childframe-wm-command-map'
;; to your preferred prefix.
;;
;; Variable: childframe-wm-mode-map
;; Key map of `childframe-wm-mode' (pane/tab-bar mouse handlers and home-return
;; remapping; binds no global keyboard prefix by default).
;;
;; Variable: childframe-wm-command-map
;; Optional prefix keymap of interactive `childframe-wm-*' commands, unbound by
;; default so users can bind it to their preferred prefix or bind commands
;; individually.
;;
;; Variable: childframe-wm-default-controller
;; The controller the interactive commands use.  Nil means they create one on
;; first use, with a single `main' workspace and the `frames' presenter.
;;
;; ---- Configuration (`defcustom') ----
;;
;; Variable: childframe-wm-default-layout
;; Layout a new controller starts in: `tiled' (the default) or `floating'.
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
;; Variable: childframe-wm-tile-gap
;; Visible width of the gutter between two panes and along the frame edges (8).
;; Changing it via Customize retiles open panes immediately.
;;
;; Variable: childframe-wm-pane-padding
;; Inner left and right pixel padding (via fringes) inside every pane frame.
;;
;; Variable: childframe-wm-nudge-step
;; Pixels one arrow key moves or resizes a window during `childframe-wm-nudge' (10).
;;
;; Variable: childframe-wm-show-title-bar
;; Whether panes display their `tab-line' title bar (default t).  Set nil to
;; hide the title strip; hiding it disables title-bar dragging and tab clicks.
;;
;; Variable: childframe-wm-dock-style
;; How `childframe-wm-mode' integrates the on-demand taskbar with `tab-bar':
;; `auto' (default), `standalone' (3-zone bar), `coexist' (always right-aligned
;; beside user `tab-bar-format' items), or nil (disable top taskbar completely).
;;
;; Variable: childframe-wm-layout-labels
;; Alist mapping layout symbols (`tiled', `floating') to display strings
;; (default `Tiled' and `Floating').
;;
;; Variable: childframe-wm-home-label
;; Display label shown on the taskbar's home toggle button (default `Home').
;;
;; Variable: childframe-wm-input-style
;; Where a minibuffer prompt opened from a pane appears: `popup' or `parent'.
;;
;; Variable: childframe-wm-input-lines
;; Minimum candidate rows shown in the centred input popup (10).
;;
;; Variable: childframe-wm-display-buffer-action
;; How `childframe-wm-mode' routes special `display-buffer' buffers opened from
;; a pane: `floating' (default), `split', `tab', or nil to disable routing.
;;
;; Variable: childframe-wm-display-buffer-regexp
;; Regexp matching buffer names handled by special `display-buffer' routing.
;;
;; Variable: childframe-wm-session-file
;; File where the default controller saves its session on Emacs exit while
;; `childframe-wm-mode' is active, or nil to disable automatic exit saving.
;;
;; ---- Interactive commands ----
;;
;; Function: childframe-wm-open-buffer (buffer)
;;;###autoload (autoload 'childframe-wm-open-buffer "childframe-wm" nil t)
;; Interactive: show BUFFER in a new pane of the default controller and focus it.
;;
;; Function: childframe-wm-open-file (file)
;;;###autoload (autoload 'childframe-wm-open-file "childframe-wm" nil t)
;; Interactive: visit FILE and show it in a new pane.
;;
;; Function: childframe-wm-open-current-buffer ()
;;;###autoload (autoload 'childframe-wm-open-current-buffer "childframe-wm" nil t)
;; Interactive: open the current buffer directly in a new pane without prompting.
;;
;; Function: childframe-wm-close-focused ()
;;;###autoload (autoload 'childframe-wm-close-focused "childframe-wm" nil t)
;; Interactive: close the focused pane of the default controller.
;;
;; Function: childframe-wm-minimize-focused ()
;;;###autoload (autoload 'childframe-wm-minimize-focused "childframe-wm" nil t)
;; Interactive: minimize the focused pane of the default controller.
;;
;; Function: childframe-wm-restore-window ()
;;;###autoload (autoload 'childframe-wm-restore-window "childframe-wm" nil t)
;; Interactive: pick a minimized pane of the default controller and restore it.
;;
;; Function: childframe-wm-toggle-maximize-focused ()
;;;###autoload (autoload 'childframe-wm-toggle-maximize-focused "childframe-wm" nil t)
;; Interactive: maximize/solo the focused pane, or restore its previous state.
;;
;; Function: childframe-wm-toggle-float (&optional controller id)
;;;###autoload (autoload 'childframe-wm-toggle-float "childframe-wm" nil t)
;; Interactive: float the focused pane above tiled panes, or dock it back into
;; the tiled split tree.
;;
;; Function: childframe-wm-cycle (&optional n)
;;;###autoload (autoload 'childframe-wm-cycle "childframe-wm" nil t)
;; Interactive: focus the next pane in the stack, N times.
;;
;; Function: childframe-wm-focus-direction (direction &optional controller)
;;;###autoload (autoload 'childframe-wm-focus-direction "childframe-wm" nil t)
;; Interactive: focus the pane next to the current one in DIRECTION.
;;
;; Function: childframe-wm-focus-left (&optional controller)
;;;###autoload (autoload 'childframe-wm-focus-left "childframe-wm" nil t)
;; Focus the pane to the left of the current one.
;;
;; Function: childframe-wm-focus-right (&optional controller)
;;;###autoload (autoload 'childframe-wm-focus-right "childframe-wm" nil t)
;; Focus the pane to the right of the current one.
;;
;; Function: childframe-wm-focus-up (&optional controller)
;;;###autoload (autoload 'childframe-wm-focus-up "childframe-wm" nil t)
;; Focus the pane above the current one.
;;
;; Function: childframe-wm-focus-down (&optional controller)
;;;###autoload (autoload 'childframe-wm-focus-down "childframe-wm" nil t)
;; Focus the pane below the current one.
;;
;; Function: childframe-wm-swap-direction (direction &optional controller)
;;;###autoload (autoload 'childframe-wm-swap-direction "childframe-wm" nil t)
;; Interactive: swap the focused pane with its neighbour in DIRECTION.
;;
;; Function: childframe-wm-swap-left (&optional controller)
;;;###autoload (autoload 'childframe-wm-swap-left "childframe-wm" nil t)
;; Swap the focused pane with the pane to its left.
;;
;; Function: childframe-wm-swap-right (&optional controller)
;;;###autoload (autoload 'childframe-wm-swap-right "childframe-wm" nil t)
;; Swap the focused pane with the pane to its right.
;;
;; Function: childframe-wm-swap-up (&optional controller)
;;;###autoload (autoload 'childframe-wm-swap-up "childframe-wm" nil t)
;; Swap the focused pane with the pane above it.
;;
;; Function: childframe-wm-swap-down (&optional controller)
;;;###autoload (autoload 'childframe-wm-swap-down "childframe-wm" nil t)
;; Swap the focused pane with the pane below it.
;;
;; Function: childframe-wm-swap-master-focused ()
;;;###autoload (autoload 'childframe-wm-swap-master-focused "childframe-wm" nil t)
;; Interactive: promote the focused pane to the primary (master) slot.
;;
;; Function: childframe-wm-split-focused (side)
;;;###autoload (autoload 'childframe-wm-split-focused "childframe-wm" nil t)
;; Split the focused pane along SIDE (`left', `right', `top' or `bottom').
;;
;; Function: childframe-wm-split-below ()
;;;###autoload (autoload 'childframe-wm-split-below "childframe-wm" nil t)
;; Split the focused pane, putting the new pane below it.
;;
;; Function: childframe-wm-split-right ()
;;;###autoload (autoload 'childframe-wm-split-right "childframe-wm" nil t)
;; Split the focused pane, putting the new pane to its right.
;;
;; Function: childframe-wm-toggle-layout ()
;;;###autoload (autoload 'childframe-wm-toggle-layout "childframe-wm" nil t)
;; Interactive: toggle the active controller between `tiled' and `floating'.
;;
;; Function: childframe-wm-arrange (style &optional controller)
;;;###autoload (autoload 'childframe-wm-arrange "childframe-wm" nil t)
;; Rearrange CONTROLLER's tiled panes into preset STYLE (`master', `grid' or
;; `columns') and unlock automatic preset placement until split or dragged.
;;
;; Function: childframe-wm-balance (&optional controller)
;;;###autoload (autoload 'childframe-wm-balance "childframe-wm" nil t)
;; Rebalance the active workspace's tiled split tree ratios to equal shares.
;;
;; Function: childframe-wm-set-tile-gap (gap)
;;;###autoload (autoload 'childframe-wm-set-tile-gap "childframe-wm" nil t)
;; Set the pane gap to GAP pixels for every controller and retile immediately.
;;
;; Function: childframe-wm-nudge ()
;;;###autoload (autoload 'childframe-wm-nudge "childframe-wm" nil t)
;; Interactive: arrow keys move the focused pane by `childframe-wm-nudge-step'
;; pixels; Shift+arrow resizes it.  Stays armed for repeated keypresses.
;;
;; Function: childframe-wm-undo (&optional controller)
;;;###autoload (autoload 'childframe-wm-undo "childframe-wm" nil t)
;; Undo the last layout change.  Signals `user-error' when nothing is stacked.
;;
;; Function: childframe-wm-redo (&optional controller)
;;;###autoload (autoload 'childframe-wm-redo "childframe-wm" nil t)
;; Redo the last undone layout change.  Signals `user-error' when empty.
;;
;; Function: childframe-wm-home ()
;;;###autoload (autoload 'childframe-wm-home "childframe-wm" nil t)
;; Park the active workspace's panes to reveal the parent frame, or restore
;; them when called again.  Nothing is closed.
;;
;; Function: childframe-wm-tab-new ()
;;;###autoload (autoload 'childframe-wm-tab-new "childframe-wm" nil t)
;; Add a duplicate tab to the focused pane showing its current buffer.
;;
;; Function: childframe-wm-tab-new-buffer ()
;;;###autoload (autoload 'childframe-wm-tab-new-buffer "childframe-wm" nil t)
;; Ask for a buffer and open it as a new tab of the focused pane.
;;
;; Function: childframe-wm-tab-open-file (file)
;;;###autoload (autoload 'childframe-wm-tab-open-file "childframe-wm" nil t)
;; Visit FILE and open it as a new tab of the focused pane.
;;
;; Function: childframe-wm-tab-next-focused (&optional n)
;;;###autoload (autoload 'childframe-wm-tab-next-focused "childframe-wm" nil t)
;; Move N tabs forward in the focused pane.
;;
;; Function: childframe-wm-tab-previous-focused ()
;;;###autoload (autoload 'childframe-wm-tab-previous-focused "childframe-wm" nil t)
;; Move to the previous tab of the focused pane.
;;
;; Function: childframe-wm-tab-goto (number)
;;;###autoload (autoload 'childframe-wm-tab-goto "childframe-wm" nil t)
;; Show the NUMBERth tab (1-based) of the focused pane.
;;
;; Function: childframe-wm-tab-close-focused ()
;;;###autoload (autoload 'childframe-wm-tab-close-focused "childframe-wm" nil t)
;; Close the active tab of the focused pane.
;;
;; Function: childframe-wm-tab-close-others-focused ()
;;;###autoload (autoload 'childframe-wm-tab-close-others-focused "childframe-wm" nil t)
;; Close every tab of the focused pane except the active one.
;;
;; Function: childframe-wm-switch-workspace-interactively ()
;;;###autoload (autoload 'childframe-wm-switch-workspace-interactively "childframe-wm" nil t)
;; Prompt for a workspace of the default controller and switch to it.
;;
;; Function: childframe-wm-workspace-goto (number)
;;;###autoload (autoload 'childframe-wm-workspace-goto "childframe-wm" nil t)
;; Switch to the NUMBERth workspace (1-based) of the active controller.
;;
;; Function: childframe-wm-new-workspace (name)
;;;###autoload (autoload 'childframe-wm-new-workspace "childframe-wm" nil t)
;; Add workspace NAME and switch to it.
;;
;; Function: childframe-wm-rename-current-workspace (name)
;;;###autoload (autoload 'childframe-wm-rename-current-workspace "childframe-wm" nil t)
;; Rename the active workspace to NAME.
;;
;; Function: childframe-wm-delete-current-workspace ()
;;;###autoload (autoload 'childframe-wm-delete-current-workspace "childframe-wm" nil t)
;; Interactive: delete the active workspace, moving its panes to another one.
;;
;; Function: childframe-wm-move-focused-to-workspace (workspace)
;;;###autoload (autoload 'childframe-wm-move-focused-to-workspace "childframe-wm" nil t)
;; Move the focused pane to WORKSPACE.
;;
;; Function: childframe-wm-save-session (&optional controller file)
;;;###autoload (autoload 'childframe-wm-save-session "childframe-wm" nil t)
;; Write CONTROLLER's session to FILE (`childframe-wm-session-file' by default).
;;
;; Function: childframe-wm-restore-session (&optional file controller)
;;;###autoload (autoload 'childframe-wm-restore-session "childframe-wm" nil t)
;; Reopen panes saved in FILE and return how many came back.
;;
;; Function: childframe-wm-quit-popup-window ()
;;;###autoload (autoload 'childframe-wm-quit-popup-window "childframe-wm" nil t)
;; Close a transient `display-buffer' popup pane cleanly and restore focus.
;;
;; Function: childframe-wm-drag-report ()
;;;###autoload (autoload 'childframe-wm-drag-report "childframe-wm" nil t)
;; Display diagnostics for the last boundary drags (layout, tree, rects, samples).
;;
;; ---- Core programming API ----
;;
;; Function: childframe-wm-create (&key name (workspaces '(main)) (presenter 'frames) (layout childframe-wm-default-layout))
;;;###autoload (autoload 'childframe-wm-create "childframe-wm" nil nil)
;; Create a controller and return it.  PRESENTER is `frames' (real child frames)
;; or `null' (headless recording for batch tests).
;;
;; Function: childframe-wm-controller ()
;; Return the default controller, creating it on first use.
;;
;; Function: childframe-wm-open (controller &key title buffer intent close dismiss dedicated workspace (keys t) fit floating)
;;;###autoload (autoload 'childframe-wm-open "childframe-wm" nil nil)
;; Open BUFFER in a pane of CONTROLLER and return its id.
;;
;; Function: childframe-wm-close (controller id)
;;;###autoload (autoload 'childframe-wm-close "childframe-wm" nil nil)
;; Close pane ID, apply its CLOSE policy, and move focus to the next pane.
;;
;; Function: childframe-wm-focus (controller id)
;;;###autoload (autoload 'childframe-wm-focus "childframe-wm" nil nil)
;; Raise and select pane ID, switching to its workspace if needed.
;;
;; Function: childframe-wm-minimize (controller id)
;; Hide pane ID and move focus to the next live pane.
;;
;; Function: childframe-wm-restore (controller id)
;; Restore a minimized pane ID and focus it.
;;
;; Function: childframe-wm-window (controller id)
;;;###autoload (autoload 'childframe-wm-window "childframe-wm" nil nil)
;; Return detached public state plist for pane ID, or nil when unknown.
;;
;; Function: childframe-wm-windows (controller)
;;;###autoload (autoload 'childframe-wm-windows "childframe-wm" nil nil)
;; Return detached public state plists for every pane, newest first.
;;
;; Function: childframe-wm-state (controller)
;;;###autoload (autoload 'childframe-wm-state "childframe-wm" nil nil)
;; Return a detached plist describing CONTROLLER's workspaces, stack and focus.
;;
;; Function: childframe-wm-set-layout (controller layout)
;; Switch CONTROLLER to LAYOUT (`tiled' or `floating').
;;
;; Function: childframe-wm-set-floating (controller id floating)
;; Set whether individual pane ID of CONTROLLER floats above the tiled tree.
;;
;; Function: childframe-wm-retile (controller)
;; Recompute tiled geometry and return how many panes were placed.
;;
;; Function: childframe-wm-swap (controller id-a id-b)
;; Swap panes ID-A and ID-B in both stacking order and locked split tree.
;;
;; Function: childframe-wm-swap-master (controller id)
;; Promote pane ID to the primary (master/first) slot and retile.
;;
;; Function: childframe-wm-split (controller id side)
;; Split pane ID along SIDE (`left', `right', `top' or `bottom').
;;
;; Function: childframe-wm-tree-drop (controller dragged target side)
;; Place DRAGGED on SIDE of TARGET in the tiled split tree and retile.
;;
;; Function: childframe-wm-move (controller id dx dy)
;; Move pane ID by DX and DY pixels and return the new rect.
;;
;; Function: childframe-wm-resize (controller id dw dh)
;; Grow pane ID by DW and DH pixels and return the new rect.
;;
;; Function: childframe-wm-resize-edge (controller id edge pixels)
;; Move EDGE (`left', `right', `top' or `bottom') of pane ID by PIXELS.
;;
;; Function: childframe-wm-fit (controller id)
;; Size pane ID to fit its content within the parent frame.
;;
;; Function: childframe-wm-maximize (controller id)
;; Fill the parent frame with pane ID, remembering its prior rect.
;;
;; Function: childframe-wm-unmaximize (controller id)
;; Restore pane ID to the rect it had before maximizing.
;;
;; Function: childframe-wm-toggle-maximize (controller id)
;; Toggle maximized state of pane ID.
;;
;; Function: childframe-wm-tab-add (controller id buffer &optional title)
;; Show BUFFER as a new active tab of pane ID and return the tab.
;;
;; Function: childframe-wm-tab-select (controller id tab-id)
;; Show tab TAB-ID of pane ID.
;;
;; Function: childframe-wm-tab-next (controller id &optional n)
;; Move N tabs forward (or backward when negative) in pane ID.
;;
;; Function: childframe-wm-tab-by-number (controller id number)
;; Show the NUMBERth tab (1-based) of pane ID.
;;
;; Function: childframe-wm-tab-move (from-controller from-id tab-id to-controller to-id index)
;; Move tab TAB-ID from pane FROM-ID into pane TO-ID at INDEX.
;;
;; Function: childframe-wm-tab-close (controller id &optional tab-id)
;; Close TAB-ID (or active tab) of pane ID; closing the last tab closes the pane.
;;
;; Function: childframe-wm-switch-workspace (controller workspace)
;; Make WORKSPACE active and focus its newest visible pane.
;;
;; Function: childframe-wm-add-workspace (controller name)
;; Add workspace NAME to CONTROLLER if new, then switch to it.
;;
;; Function: childframe-wm-rename-workspace (controller from to)
;; Rename workspace FROM to TO in CONTROLLER, moving its panes with it.
;;
;; Function: childframe-wm-delete-workspace (controller workspace &optional target)
;; Delete WORKSPACE from CONTROLLER, moving any panes to TARGET.
;;
;; Function: childframe-wm-move-workspace (controller id workspace)
;; Move pane ID to WORKSPACE, keeping its tabs.
;;
;; Function: childframe-wm-session (controller)
;; Return a serializable snapshot of CONTROLLER's workspaces and panes.
;;
;; Function: childframe-wm-palette (&optional frame)
;; Return the theme-derived palette plist for FRAME (`:dark', `:canvas',
;; `:surface', `:bar', `:line', `:ink', `:ink-muted', `:chips', `:accent').
;;
;; Function: childframe-wm-dock-tabs ()
;;;###autoload (autoload 'childframe-wm-dock-tabs "childframe-wm" nil nil)
;; Return the visible taskbar `tab-bar-format' entries for the selected frame.
;;
;; Function: childframe-wm-dock-labels ()
;;;###autoload (autoload 'childframe-wm-dock-labels "childframe-wm" nil nil)
;; Return the taskbar's button labels as one plain string.
;;
;; Function: childframe-wm-dock-enabled-p ()
;; Return non-nil when the taskbar is currently mounted in `tab-bar-format'.
;;
;; Error: childframe-wm-error
;; Signal data for an invalid controller operation: unknown window id, invalid
;; close or dismiss policy, a dead buffer, or an unavailable presenter.
;;
;; Loading this package does not create a frame, a timer or a controller.  A
;; child frame needs a graphical display or Emacs 31's `tty-child-frames'; the
;; `frames' presenter signals `childframe-wm-error' where neither exists, and
;; the `null' presenter always works.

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

(defvar cfwm--layout-mode-line-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-1] #'cfwm--mode-line-layout-click)
    map)
  "Keymap turning a click on the mode-line layout indicator into a layout toggle.")

(defun cfwm--mode-line-layout-click (event)
  "Toggle layout when the mode-line layout indicator receives EVENT."
  (interactive "e")
  (ignore event)
  (childframe-wm-toggle-layout))

(defun cfwm--layout-controller ()
  "Return the controller attached to the current frame for mode-line display."
  (or (frame-parameter (cfwm--top-frame (selected-frame)) 'cfwm-controller)
      (frame-parameter (selected-frame) 'cfwm-controller)
      (and (boundp 'childframe-wm-default-controller)
           childframe-wm-default-controller)))

(defun cfwm--layout-mode-line ()
  "Return the mode-line indicator for the active controller's layout.
Suppressed when no panes are open or while the top taskbar is enabled."
  (if (or (and (bound-and-true-p childframe-wm-mode)
               childframe-wm-dock-style)
          (and (fboundp 'childframe-wm-dock-enabled-p)
               (childframe-wm-dock-enabled-p)))
      ""
    (if-let* ((controller (cfwm--layout-controller))
              ((> (hash-table-count (cfwm--controller-windows controller)) 0)))
        (propertize
         (format " %s " (cfwm--layout-label (cfwm--controller-layout controller)))
         'face 'mode-line-emphasis
         'mouse-face 'mode-line-highlight
         'help-echo (if-let* ((keys (where-is-internal #'childframe-wm-toggle-layout nil t)))
                        (format "Current layout; click to toggle (%s)" (key-description keys))
                      "Current layout; click to toggle (M-x childframe-wm-toggle-layout)")
         'local-map cfwm--layout-mode-line-map)
      "")))

(defconst cfwm--layout-mode-line-entry '(:eval (cfwm--layout-mode-line))
  "The `global-mode-string' entry displaying the active layout.")

(defun cfwm--layout-indicator-on ()
  "Show the layout indicator in `global-mode-string'."
  (setq global-mode-string
        (append (seq-remove (lambda (entry) (equal entry cfwm--layout-mode-line-entry))
                            global-mode-string)
                (list cfwm--layout-mode-line-entry))))

(defun cfwm--layout-indicator-off ()
  "Remove the layout indicator from `global-mode-string'."
  (setq global-mode-string
        (seq-remove (lambda (entry) (equal entry cfwm--layout-mode-line-entry))
                    global-mode-string)))

;;;; Special `display-buffer' routing for panes

(defvar cfwm--display-buffer-rule)

(defcustom childframe-wm-display-buffer-action 'floating
  "How `childframe-wm-mode' routes special `display-buffer' buffers from a pane:
`floating' (default), `split', `tab', or nil to disable routing."
  :type '(choice (const :tag "Transient floating popup" floating)
                 (const :tag "Split beside focused pane" split)
                 (const :tag "New tab in focused pane" tab)
                 (const :tag "Disabled" nil))
  :set (lambda (sym val)
         (set-default sym val)
         (when (and (fboundp 'cfwm--sync-display-buffer)
                    (boundp 'cfwm--display-buffer-rule))
           (cfwm--sync-display-buffer)))
  :group 'childframe-wm)

(defcustom childframe-wm-display-buffer-regexp
  "\\`\\*\\(?:Help\\|Completions\\|Apropos\\|Occur\\|grep\\|compilation\\|Warnings\\|Backtrace\\|Messages\\|xref\\|Flymake\\|eldoc\\|info\\|Man \\|Async Shell Command\\|Shell Command Output\\)"
  "Regexp of buffer names routed by special `display-buffer' handling."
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
  "Entry added to `display-buffer-alist' by `childframe-wm-mode'.")

(defun cfwm--sync-display-buffer ()
  "Install or remove the special `display-buffer' routing rule."
  (setq display-buffer-alist
        (cl-remove #'cfwm--display-buffer-condition display-buffer-alist :key #'car))
  (when (and (bound-and-true-p childframe-wm-mode)
             childframe-wm-display-buffer-action)
    (push cfwm--display-buffer-rule display-buffer-alist)))

;;;; Optional command map and single global minor mode

(defvar-keymap childframe-wm-command-map
  :doc "Optional prefix map of `childframe-wm' commands (unbound by default).
Bind this map to a prefix key of your choice, e.g.
  (keymap-global-set \"C-c w\" childframe-wm-command-map)
or bind individual `childframe-wm-*' commands directly."
  "f" #'childframe-wm-open-file
  "b" #'childframe-wm-open-buffer
  "." #'childframe-wm-open-current-buffer
  "n" #'childframe-wm-cycle
  "c" #'childframe-wm-close-focused
  "r" #'childframe-wm-restore-window
  "m" #'childframe-wm-minimize-focused
  "w" #'childframe-wm-switch-workspace-interactively
  "W" #'childframe-wm-workspace-goto
  "M" #'childframe-wm-toggle-maximize-focused
  "L" #'childframe-wm-toggle-layout
  "F" #'childframe-wm-toggle-float
  "a" #'childframe-wm-arrange
  "=" #'childframe-wm-balance
  "g" #'childframe-wm-set-tile-gap
  "x" #'childframe-wm-swap-master-focused
  "p" #'childframe-wm-swap-direction
  "<left>" #'childframe-wm-nudge
  "<right>" #'childframe-wm-nudge
  "<up>" #'childframe-wm-nudge
  "<down>" #'childframe-wm-nudge
  "S-<left>" #'childframe-wm-nudge
  "S-<right>" #'childframe-wm-nudge
  "S-<up>" #'childframe-wm-nudge
  "S-<down>" #'childframe-wm-nudge
  "u" #'childframe-wm-undo
  "U" #'childframe-wm-redo
  "o" #'childframe-wm-home
  "h" #'childframe-wm-focus-left
  "j" #'childframe-wm-focus-down
  "k" #'childframe-wm-focus-up
  "l" #'childframe-wm-focus-right
  "t" #'childframe-wm-tab-new-buffer
  "e" #'childframe-wm-tab-open-file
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
  (let* ((frame (selected-frame))
         (ctrl (or (frame-parameter frame 'cfwm-controller)
                   (and (boundp 'childframe-wm-default-controller)
                        childframe-wm-default-controller)))
         (state (and (cfwm--controller-p ctrl)
                     (cfwm--controller-home-state ctrl))))
    (when (and (consp state)
               (eq frame (nth 0 state))
               (cfwm--home-active-p ctrl))
      cmd)))

(defvar childframe-wm-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map [remap other-frame]
                `(menu-item "" ,#'childframe-wm-home
                            :filter cfwm--home-return-filter))
    (cfwm-drag--bind-chrome-mouse map)
    (cfwm-dock--bind-mouse map))
  "Keymap of `childframe-wm-mode' (binds no global keyboard prefix by default).")

;;;###autoload
(define-minor-mode childframe-wm-mode
  "Enable `childframe-wm' across Emacs.
Manages pane chrome mouse handling, the on-demand top taskbar (controlled by
`childframe-wm-dock-style'), special `display-buffer' routing (controlled by
`childframe-wm-display-buffer-action'), the fallback mode-line layout
indicator, and session auto-save on exit (`childframe-wm-session-file').
Binds no global keyboard prefix by default; bind `childframe-wm-*' commands
directly or bind `childframe-wm-command-map' to your preferred prefix."
  :global t
  :group 'childframe-wm
  :keymap childframe-wm-mode-map
  (if childframe-wm-mode
      (progn
        (cfwm--layout-indicator-on)
        (cfwm--sync-display-buffer)
        (cfwm-dock--enable)
        (add-hook 'kill-emacs-hook #'cfwm--save-default-session)
        (cfwm-surface--sweep))
    (cfwm--layout-indicator-off)
    (cfwm--sync-display-buffer)
    (cfwm-dock--disable)
    (remove-hook 'kill-emacs-hook #'cfwm--save-default-session)))

(provide 'childframe-wm)
;;; childframe-wm.el ends here
