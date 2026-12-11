;;; childframe-wm-core.el --- Controller, workspaces, tabs and layout engine -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the headless window manager engine.  Owns controller creation,
;; window/tab/workspace lifecycle, tiled split-tree geometry, edge resizing,
;; per-pane floating, solo maximize, and status echoing.  All GUI rendering
;; passes through `childframe-wm-present'.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-tree)
(require 'childframe-wm-theme)
(require 'childframe-wm-present)

(declare-function cfwm--push-undo "childframe-wm-undo" (controller))

;;;; Configuration and shared variables

(defcustom childframe-wm-default-layout 'tiled
  "How a new controller places the windows it opens: `tiled' or `floating'."
  :type '(choice (const :tag "Tiled" tiled)
                 (const :tag "Floating" floating))
  :group 'childframe-wm)

(defcustom childframe-wm-tile-style 'master
  "Default arrangement preset for `tiled' layout and `childframe-wm-arrange'."
  :type '(choice (const :tag "Master and stack" master)
                 (const :tag "Grid" grid)
                 (const :tag "Columns" columns))
  :group 'childframe-wm)

(defcustom childframe-wm-master-count 1
  "How many windows the `master' preset keeps in the master column."
  :type 'integer
  :group 'childframe-wm)

(defcustom childframe-wm-master-size 0.6
  "Share of the width the master column takes in the `master' preset."
  :type 'float
  :group 'childframe-wm)

(defcustom childframe-wm-tile-gap 8
  "Visible gutter width in pixels between tiled panes and frame edges."
  :type 'integer
  :group 'childframe-wm)

(defcustom childframe-wm-pane-padding 10
  "Inner left and right pixel padding (via fringes) inside every pane frame."
  :type 'integer
  :group 'childframe-wm)

(defcustom childframe-wm-status-line nil
  "When non-nil, also echo the focused pane's mode line in the echo area.
Off by default because the parent frame's bottom mode line already tracks
the focused pane directly."
  :type 'boolean
  :group 'childframe-wm)

(defcustom childframe-wm-layout-labels
  '((tiled . "Tiled")
    (floating . "Floating"))
  "Alist mapping layout symbols (`tiled', `floating') to display labels."
  :type '(alist :key-type symbol :value-type string)
  :group 'childframe-wm)

(defconst cfwm-layout-cycle '(tiled floating)
  "The two top-level layouts a user switches between: `tiled' and `floating'.")

(defconst cfwm--min-pane 40
  "Smallest width a floating pane may be dragged down to, in pixels.")

(defconst cfwm--min-row 24
  "Smallest height a floating pane may be dragged down to, in pixels.")

(defvar childframe-wm-default-controller nil
  "Default controller used by interactive commands; created lazily when nil.")

(defvar cfwm--killing-buffer nil
  "Buffer currently inside `kill-buffer-hook', guarded against recursive kill.")

;;;; Controller lifecycle and lookup

(cl-defun childframe-wm-create (&key name (workspaces '(main)) (presenter 'frames)
                                     (layout childframe-wm-default-layout))
  "Create a controller whose windows are placed by LAYOUT."
  (let ((spaces workspaces))
    (unless (and (listp spaces) spaces (cl-every #'symbolp spaces)
                 (= (length spaces)
                    (length (delete-dups (copy-sequence spaces)))))
      (signal 'childframe-wm-error
              (list "workspaces must be a nonempty list of unique symbols" spaces)))
    (unless (memq layout '(tiled floating))
      (signal 'childframe-wm-error (list "unknown layout" layout)))
    (let* ((parent (cfwm--top-frame (selected-frame)))
           (controller
            (cfwm--controller-create
             :name (or name "*childframe-wm*")
             :workspaces (copy-sequence spaces)
             :active (car spaces)
             :presenter (cfwm-present-resolve presenter)
             :windows (make-hash-table :test #'eq)
             :parent parent
             :layout layout
             :workspace-trees (make-hash-table :test #'eq)
             :workspace-solo (make-hash-table :test #'eq)
             :serial 0)))
      (push controller cfwm--controllers)
      (when (cfwm--live-frame-p parent)
        (set-frame-parameter parent 'cfwm-controller controller))
      controller)))

(defun childframe-wm-controller ()
  "Return the default controller, creating it on first use."
  (or childframe-wm-default-controller
      (setq childframe-wm-default-controller (childframe-wm-create))))

(defun cfwm--frame-controller (frame)
  "Return FRAME's owning controller when that controller still tracks FRAME."
  (let ((controller (and (cfwm--live-frame-p frame)
                         (frame-parameter frame 'cfwm-controller)))
        (id (and (cfwm--live-frame-p frame)
                 (frame-parameter frame 'cfwm-window-id))))
    (and controller id (cfwm--window-record controller id) controller)))

(defun cfwm--top-frame-controller (frame)
  "Return the live controller attached to top-level FRAME, or nil."
  (let* ((top (cfwm--top-frame frame))
         (controller (and (cfwm--live-frame-p top)
                          (frame-parameter top 'cfwm-controller))))
    (and (cfwm--controller-p controller)
         (memq controller cfwm--controllers)
         controller)))

(defun cfwm--active-controller ()
  "Return the controller associated with the selected frame, buffer, or default."
  (or (cfwm--frame-controller (selected-frame))
      (and (boundp 'cfwm--pane-controller) cfwm--pane-controller
           (cfwm--controller-p cfwm--pane-controller)
           (> (hash-table-count (cfwm--controller-windows cfwm--pane-controller)) 0)
           cfwm--pane-controller)
      (cfwm--top-frame-controller (selected-frame))
      (childframe-wm-controller)))

(defun cfwm--current-pane (controller)
  "Return the pane holding the keyboard, or CONTROLLER's newest visible pane."
  (let ((selected (or (frame-parameter (selected-frame) 'cfwm-window-id)
                      (and (boundp 'cfwm--pane-id) cfwm--pane-id))))
    (if (and selected (cfwm--window-record controller selected))
        selected
      (cfwm--focused controller))))

(defun cfwm--parent-frame (controller)
  "Return the top-level parent frame of CONTROLLER."
  (or (cfwm--controller-parent controller) (selected-frame)))

(defun childframe-wm-window (controller id)
  "Return detached public state for window ID, or nil."
  (let ((window (cfwm--window-record controller id)))
    (and window (cfwm--public-window window (cfwm--controller-active controller)))))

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

(defun cfwm--sync-selected-pane (controller id)
  "Promote pane ID to the front of CONTROLLER's focus stack and history."
  (when (and controller id (cfwm--window-record controller id))
    (setf (cfwm--controller-stack controller)
          (cons id (delq id (cfwm--controller-stack controller)))
          (cfwm--controller-history controller)
          (cons id (delq id (cfwm--controller-history controller))))))

(defun cfwm--clear-home-state (controller)
  "Forget any parked home state belonging to CONTROLLER."
  (when (and (consp cfwm-home-state)
             (eq (nth 1 cfwm-home-state) controller))
    (setq cfwm-home-state nil)))

(defun cfwm--fresh-id (controller)
  "Return an unused window id symbol for CONTROLLER."
  (let ((n 0) id)
    (while (progn (setq n (1+ n)
                        id (intern (format "w%d" n)))
                  (gethash id (cfwm--controller-windows controller))))
    id))

;;;; Workspace state and operations

(defun cfwm--save-workspace-state (controller workspace)
  "Persist CONTROLLER's current split tree under WORKSPACE."
  (when workspace
    (puthash workspace
             (cons (cfwm--controller-tree controller)
                   (cfwm--controller-tree-locked controller))
             (cfwm--controller-workspace-trees controller))))

(defun cfwm--load-workspace-state (controller workspace)
  "Load WORKSPACE's saved split tree into CONTROLLER."
  (let ((saved-tree (gethash workspace (cfwm--controller-workspace-trees controller))))
    (setf (cfwm--controller-tree controller) (car-safe saved-tree)
          (cfwm--controller-tree-locked controller) (cdr-safe saved-tree))))

(defun cfwm--sync-workspace-visibility (controller)
  "Show non-minimized panes in CONTROLLER's active workspace and hide all others."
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
  "Switch CONTROLLER's active workspace to WORKSPACE, keeping per-space trees."
  (let ((old (cfwm--controller-active controller)))
    (unless (eq old workspace)
      (cfwm--save-workspace-state controller old)
      (setf (cfwm--controller-active controller) workspace)
      (cfwm--load-workspace-state controller workspace)
      (cfwm--sync-workspace-visibility controller))))

(defun childframe-wm-switch-workspace (controller workspace)
  "Make WORKSPACE active, hide other workspaces' panes, and focus the newest."
  (unless (memq workspace (cfwm--controller-workspaces controller))
    (signal 'childframe-wm-error (list "unknown workspace" workspace)))
  (cfwm--clear-home-state controller)
  (cfwm--activate-workspace controller workspace)
  (cfwm--sync-workspace-visibility controller)
  (let ((next (cfwm--focused controller)))
    (when next (childframe-wm-focus controller next)))
  (childframe-wm-retile controller)
  (cfwm-present-refresh-dock)
  workspace)

(defun childframe-wm-add-workspace (controller name)
  "Add workspace NAME to CONTROLLER if new, then switch to it."
  (unless (symbolp name)
    (signal 'childframe-wm-error (list "workspace name must be a symbol" name)))
  (unless (memq name (cfwm--controller-workspaces controller))
    (setf (cfwm--controller-workspaces controller)
          (append (cfwm--controller-workspaces controller) (list name))))
  (childframe-wm-switch-workspace controller name)
  name)

(defun childframe-wm-rename-workspace (controller from to)
  "Rename workspace FROM to TO in CONTROLLER, moving its panes and state."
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
    (dolist (table (list (cfwm--controller-workspace-trees controller)
                         (cfwm--controller-workspace-solo controller)))
      (when-let* ((saved (gethash from table)))
        (remhash from table)
        (puthash to saved table))))
  (when (eq (cfwm--controller-active controller) from)
    (setf (cfwm--controller-active controller) to))
  (cfwm-present-refresh-dock)
  to)

(defun childframe-wm-delete-workspace (controller workspace &optional target)
  "Delete WORKSPACE from CONTROLLER, moving any of its panes to TARGET."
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
              (childframe-wm-move-workspace controller
                                            (cfwm--window-id window) dest))))
        (when (eq (cfwm--controller-active controller) workspace)
          (cfwm--activate-workspace controller dest))
        (setf (cfwm--controller-workspaces controller) remaining)
        (remhash workspace (cfwm--controller-workspace-trees controller))
        (remhash workspace (cfwm--controller-workspace-solo controller))
        (cfwm--sync-workspace-visibility controller)
        (childframe-wm-retile controller)
        (when-let* ((next (cfwm--focused controller)))
          (childframe-wm-focus controller next))
        (cfwm-present-refresh-dock)
        dest))))

(defun childframe-wm-move-workspace (controller id workspace)
  "Move pane ID to WORKSPACE and re-layout the active workspace."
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
        (when-let* ((tree (cfwm--controller-tree controller)))
          (let* ((ids (mapcar #'cfwm--window-id (cfwm--layout-windows controller)))
                 (kept (cfwm-tree--keep tree ids)))
            (setf (cfwm--controller-tree controller) kept
                  (cfwm--controller-tree-locked controller) (and kept t))))
        (let* ((trees (cfwm--controller-workspace-trees controller))
               (dest (gethash workspace trees)))
          (when (car-safe dest)
            (puthash workspace
                     (cons (cfwm-tree--append (cfwm-tree--without (car dest) id) id)
                           (cdr dest))
                     trees)))
        (when (eq old-ws (cfwm--controller-active controller))
          (cfwm--restore-focus controller))
        (childframe-wm-retile controller)
        (cfwm-present-refresh-dock)))
    workspace))

;;;; Window lifecycle

(defun cfwm--release-content (window)
  "Apply WINDOW's close policy to all buffers held by its tabs."
  (let ((buffers (delete-dups
                  (delq nil (cons (plist-get (cfwm--window-host window) :buffer)
                                  (mapcar #'cfwm--tab-buffer
                                          (cfwm--window-tabs window)))))))
    (dolist (buffer buffers)
      (when (and (buffer-live-p buffer)
                 (not (eq buffer cfwm--killing-buffer)))
        (pcase (cfwm--window-close window)
          ('kill (kill-buffer buffer))
          ('bury (bury-buffer buffer)))))))

(defun cfwm--arm-dismiss (controller window)
  "Schedule automatic close for WINDOW when its DISMISS policy is numeric."
  (let ((delay (cfwm--window-dismiss window)))
    (when (numberp delay)
      (setf (cfwm--window-timer window)
            (run-with-timer delay nil
                            (lambda (ctrl id)
                              (when (gethash id (cfwm--controller-windows ctrl))
                                (childframe-wm-close ctrl id)))
                            controller (cfwm--window-id window))))))

(defun cfwm--disarm-dismiss (window)
  "Cancel any pending DISMISS timer on WINDOW."
  (let ((timer (cfwm--window-timer window)))
    (when (timerp timer) (cancel-timer timer))
    (setf (cfwm--window-timer window) nil)))

(defun cfwm--restore-focus (controller)
  "Focus the newest focusable live window in CONTROLLER's active workspace."
  (let* ((active (cfwm--controller-active controller))
         (next (cl-find-if
                (lambda (id)
                  (let ((w (gethash id (cfwm--controller-windows controller))))
                    (and w (cfwm--window-keys w)
                         (eq (cfwm--window-workspace w) active)
                         (not (eq (cfwm--window-state w) 'minimized)))))
                (cfwm--controller-history controller))))
    (when next (childframe-wm-focus controller next))))

(defun cfwm--rollback-open (controller id window previous-active)
  "Undo partial registration of WINDOW ID when opening its frame failed."
  (cfwm--disarm-dismiss window)
  (remhash id (cfwm--controller-windows controller))
  (setf (cfwm--controller-stack controller)
        (delq id (cfwm--controller-stack controller))
        (cfwm--controller-history controller)
        (delq id (cfwm--controller-history controller)))
  (unless (eq (cfwm--controller-active controller) previous-active)
    (cfwm--activate-workspace controller previous-active))
  (cfwm-present-refresh-dock))

(defun cfwm--reveal-opened-window (controller window)
  "Show and raise WINDOW after initial tiling places it at its final rect."
  (let ((frame (cfwm--window-frame window)))
    (cfwm--sync-frame-z-group controller window)
    (when (and (cfwm--live-frame-p frame)
               (not (frame-visible-p frame))
               (not (eq (cfwm--window-state window) 'minimized))
               (eq (cfwm--window-workspace window)
                   (cfwm--controller-active controller)))
      (cfwm-present-show (cfwm--controller-presenter controller) frame)
      (cfwm-present-raise (cfwm--controller-presenter controller) frame)
      (cfwm-present-title frame))))

(cl-defun childframe-wm-open (controller &key title buffer intent close dismiss
                                         dedicated workspace (keys t) fit floating)
  "Open BUFFER as a managed window in CONTROLLER and return its id."
  (let* ((id (cfwm--fresh-id controller))
         (previous-active (cfwm--controller-active controller))
         (serial (setf (cfwm--controller-serial controller)
                       (1+ (cfwm--controller-serial controller))))
         (effective-intent
          (or intent
              (when (and floating (eq (cfwm--controller-layout controller) 'tiled))
                (cons 'rect (cfwm--floating-default-rect controller)))))
         (window (cfwm--make-window id (cfwm--controller-workspaces controller)
                                    previous-active serial
                                    :title title :buffer buffer
                                    :intent effective-intent
                                    :close close :dismiss dismiss
                                    :dedicated dedicated :workspace workspace
                                    :keys keys :fit fit :floating floating)))
    (cfwm--clear-home-state controller)
    (unless (eq (cfwm--window-workspace window) previous-active)
      (cfwm--activate-workspace controller (cfwm--window-workspace window)))
    (puthash id window (cfwm--controller-windows controller))
    (setf (cfwm--controller-stack controller)
          (cons id (cfwm--controller-stack controller))
          (cfwm--controller-history controller)
          (cons id (cfwm--controller-history controller)))
    (cfwm-present-refresh-dock)
    (condition-case err
        (setf (cfwm--window-frame window)
              (cfwm-present-open (cfwm--controller-presenter controller)
                                 window controller))
      (error
       (cfwm--rollback-open controller id window previous-active)
       (signal (car err) (cdr err))))
    (cfwm-present-setup-buffer (cfwm--window-buffer window) controller id)
    (when (cfwm--window-fit window)
      (childframe-wm-fit controller id))
    (childframe-wm-retile controller)
    (cfwm--reveal-opened-window controller window)
    (cfwm--arm-dismiss controller window)
    (cfwm--announce-focus controller)
    (cfwm-present-refresh-dock)
    id))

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
              (delq id (cfwm--controller-stack controller))
              (cfwm--controller-history controller)
              (delq id (cfwm--controller-history controller)))
        (cfwm--disarm-dismiss window)
        (when frame (cfwm-present-close presenter frame))
        (cfwm--release-content window)
        (dolist (buffer buffers)
          (cfwm-present-release-buffer buffer))
        (cfwm--restore-focus controller)
        (childframe-wm-retile controller)
        (cfwm-present-refresh-dock)
        t))))

(defun childframe-wm-minimize (controller id)
  "Hide window ID in CONTROLLER and move focus to the next live window."
  (let ((window (cfwm--window-record controller id)))
    (when window
      (let ((was-focused (eq id (cfwm--next-live-window controller))))
        (unless (eq (cfwm--window-state window) 'minimized)
          (cfwm--push-undo controller)
          (setf (cfwm--window-state window) 'minimized)
          (when-let* ((frame (cfwm--window-frame window)))
            (cfwm-present-hide (cfwm--controller-presenter controller) frame)))
        (when was-focused
          (when-let* ((next (cfwm--next-live-window controller)))
            (childframe-wm-focus controller next))))
      (childframe-wm-retile controller)
      (cfwm--announce-focus controller)
      (cfwm-present-refresh-dock)
      id)))

(defun childframe-wm-restore (controller id)
  "Show minimized window ID again and focus it."
  (let ((window (cfwm--window-record controller id)))
    (when window
      (cfwm--clear-home-state controller)
      (let ((target-ws (cfwm--window-workspace window))
            (was-minimized (eq (cfwm--window-state window) 'minimized))
            (frame (cfwm--window-frame window)))
        (unless (eq target-ws (cfwm--controller-active controller))
          (cfwm--activate-workspace controller target-ws))
        (setf (cfwm--window-state window) 'normal)
        (when (and was-minimized frame)
          (cfwm-present-show (cfwm--controller-presenter controller) frame)))
      (childframe-wm-retile controller)
      (childframe-wm-focus controller id)
      (cfwm-present-refresh-dock)
      id)))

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
      (when (eq (cfwm--window-state window) 'minimized)
        (setf (cfwm--window-state window) 'normal)
        (when-let* ((frame (cfwm--window-frame window)))
          (cfwm-present-show (cfwm--controller-presenter controller) frame)))
      (cfwm--sync-selected-pane controller id)
      (when switched
        (childframe-wm-retile controller))
      (when-let* ((frame (cfwm--window-frame window)))
        (cfwm--sync-frame-z-group controller window)
        (cfwm-present-raise (cfwm--controller-presenter controller) frame)
        (unless (cfwm--window-floating-p controller window)
          (cfwm--raise-floating-layer controller)))
      (cfwm--announce-focus controller)
      (cfwm-present-refresh-dock)
      id)))

;;;; Solo and parked-pane restoration

(defun cfwm--restore-parked-panes (controller ids saved-tree saved-locked
                                              &optional workspace)
  "Unminimize live pane IDS in CONTROLLER, restore SAVED-TREE, and retile.
When WORKSPACE is non-nil, only panes still in WORKSPACE are restored.
Returns the first restored pane id, or nil."
  (let ((presenter (cfwm--controller-presenter controller))
        (first-live nil))
    (dolist (wid ids)
      (let ((w (cfwm--window-record controller wid)))
        (when (and w (or (null workspace)
                         (eq (cfwm--window-workspace w) workspace)))
          (setq first-live (or first-live wid))
          (setf (cfwm--window-state w) 'normal)
          (when-let* ((frame (cfwm--window-frame w)))
            (cfwm-present-show presenter frame)))))
    (when saved-tree
      (let* ((vis-ids (mapcar #'cfwm--window-id (cfwm--layout-windows controller)))
             (kept (cfwm-tree--keep saved-tree vis-ids)))
        (when kept
          (setf (cfwm--controller-tree controller) kept
                (cfwm--controller-tree-locked controller) saved-locked))))
    (childframe-wm-retile controller)
    first-live))

(defun cfwm--solo-active-p (controller)
  "Return non-nil when CONTROLLER's active workspace is in solo maximize."
  (let* ((workspace (cfwm--controller-active controller))
         (saved (gethash workspace (cfwm--controller-workspace-solo controller)))
         (visible (cfwm--layout-windows controller)))
    (and (consp saved)
         (= 1 (length visible))
         (cl-some (lambda (wid)
                    (let ((w (cfwm--window-record controller wid)))
                      (and w
                           (eq (cfwm--window-workspace w) workspace)
                           (eq (cfwm--window-state w) 'minimized))))
                  (nth 0 saved))
         t)))

(defun cfwm--exit-solo (controller &optional focus-id)
  "Restore panes hidden by solo maximize in CONTROLLER's active workspace."
  (let* ((workspace (cfwm--controller-active controller))
         (solos (cfwm--controller-workspace-solo controller))
         (saved (gethash workspace solos))
         (restore-ids (cl-remove-if-not
                       (lambda (wid)
                         (let ((w (cfwm--window-record controller wid)))
                           (and w
                                (eq (cfwm--window-workspace w) workspace)
                                (eq (cfwm--window-state w) 'minimized))))
                       (and (consp saved) (nth 0 saved)))))
    (when restore-ids
      (let ((cfwm--suppress-undo t))
        (remhash workspace solos)
        (cfwm--restore-parked-panes controller restore-ids
                                    (nth 1 saved) (nth 2 saved) workspace)
        (when focus-id
          (childframe-wm-focus controller focus-id))
        (cfwm-present-refresh-dock))
      t)))

;;;; Tab operations

(defun cfwm--save-tab-view (window)
  "Remember point and window-start on WINDOW's active tab."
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
  "Display the active tab of WINDOW (or first live tab) and return it."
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
            (when-let* ((root (cfwm--live-window frame)))
              (unless (eq (window-buffer root) buf)
                (set-window-buffer root buf))
              (when (integerp saved-pt)
                (let ((max-pt (with-current-buffer buf (point-max))))
                  (set-window-point root (min (max 1 saved-pt) max-pt))
                  (when (integerp saved-start)
                    (set-window-start root (min (max 1 saved-start) max-pt) t)))))
          (when (integerp saved-pt)
            (with-current-buffer buf
              (goto-char (min (max 1 saved-pt) (point-max))))))
        (cfwm-present-setup-buffer
         buf
         (or controller
             (and (cfwm--live-frame-p frame)
                  (frame-parameter frame 'cfwm-controller)))
         (cfwm--window-id window))
        (setf (cfwm--window-title window) (cfwm--tab-title tab))
        (when (cfwm--live-frame-p frame)
          (set-frame-parameter frame 'cfwm-pane-buffer buf)
          (set-frame-parameter frame 'cfwm-pane-buffer-name (buffer-name buf))
          (cfwm-present-title frame))
        (cfwm-present-refresh-dock)
        tab))))

(defun childframe-wm-tab-select (controller id tab-id)
  "Show tab TAB-ID of pane ID.  Return the tab, or nil when unknown."
  (let* ((window (cfwm--window-record controller id))
         (target (and window (cfwm--window-tab window tab-id))))
    (when (and window target (buffer-live-p (cfwm--tab-buffer target)))
      (unless (eq (cfwm--window-active-tab window) tab-id)
        (cfwm--save-tab-view window))
      (when (cfwm--tab-select window tab-id)
        (prog1 (cfwm--tab-show window controller)
          (cfwm--announce-focus controller))))))

(defun childframe-wm-tab-next (controller id &optional n)
  "Cycle N tabs forward (or backward when negative) inside pane ID."
  (let* ((window (cfwm--window-record controller id))
         (tabs (and window (cfwm--window-tabs window))))
    (when (and tabs (cdr tabs))
      (let* ((ids (mapcar #'cfwm--tab-id tabs))
             (index (or (cl-position (cfwm--window-active-tab window) ids) 0))
             (next (nth (mod (+ index (or n 1)) (length ids)) ids)))
        (childframe-wm-tab-select controller id next)))))

(defun childframe-wm-tab-by-number (controller id number)
  "Show the 1-based NUMBERth tab of pane ID."
  (when (and (integerp number) (>= number 1))
    (let* ((window (cfwm--window-record controller id))
           (tab (and window (nth (1- number) (cfwm--window-tabs window)))))
      (when tab
        (childframe-wm-tab-select controller id (cfwm--tab-id tab))))))

(defun childframe-wm-tab-add (controller id buffer &optional title)
  "Add BUFFER as a new active tab of pane ID and return the tab."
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

(defun cfwm--tab-reorder (controller source tab tab-id index)
  "Reorder TAB inside SOURCE pane of CONTROLLER to visual slot INDEX."
  (let* ((tabs (cfwm--window-tabs source))
         (old-pos (cl-position tab-id tabs :key #'cfwm--tab-id))
         (others (cl-remove tab-id tabs :key #'cfwm--tab-id))
         (adj (if (and old-pos (< old-pos index)) (1- index) index))
         (pos (min (max 0 adj) (length others))))
    (cfwm--push-undo controller)
    (cfwm--save-tab-view source)
    (setf (cfwm--window-tabs source)
          (append (cl-subseq others 0 pos) (list tab) (cl-subseq others pos))
          (cfwm--window-active-tab source) tab-id
          (cfwm--window-title source) (cfwm--tab-title tab))
    (cfwm--tab-show source controller)
    tab))

(defun cfwm--tab-transfer (from-controller from-id source tab tab-id
                                           to-controller target index)
  "Transfer TAB out of SOURCE pane into TARGET pane at INDEX."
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
         (last (null (cdr (cfwm--window-tabs source)))))
    (unless last (cfwm--tab-remove source tab-id))
    (setf (cfwm--window-tabs target)
          (append (cl-subseq tabs 0 pos) (list moved) (cl-subseq tabs pos))
          (cfwm--window-active-tab target) new-id
          (cfwm--window-title target) (cfwm--tab-title moved))
    (cfwm--tab-show target to-controller)
    (if last
        (let ((cfwm--suppress-undo t))
          (ignore-errors (childframe-wm-close from-controller from-id)))
      (cfwm--tab-show source from-controller))
    (childframe-wm-retile to-controller)
    (cfwm-present-refresh-dock)
    moved))

(defun childframe-wm-tab-move (from-controller from-id tab-id
                                               to-controller to-id index)
  "Move tab TAB-ID from pane FROM-ID to pane TO-ID at INDEX."
  (let* ((source (cfwm--window-record from-controller from-id))
         (target (cfwm--window-record to-controller to-id))
         (tab (and source (cfwm--window-tab source tab-id))))
    (cond
     ((not (and tab target)) nil)
     ((and (eq from-controller to-controller) (eq from-id to-id))
      (cfwm--tab-reorder from-controller source tab tab-id index))
     (t
      (cfwm--tab-transfer from-controller from-id source tab tab-id
                          to-controller target index)))))

(defun childframe-wm-tab-close (controller id &optional tab-id)
  "Close tab TAB-ID of pane ID (default active), closing the pane if last."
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
              (cfwm-present-release-buffer buffer)
              (cfwm-present-refresh-dock))
          (let ((cfwm--suppress-undo t))
            (childframe-wm-close controller id)))
        buffer))))

(defun cfwm--on-kill-buffer ()
  "Drop tabs pointing at the buffer being killed so panes hold no dead tabs."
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
                (let ((frame (cfwm--window-frame window)))
                  (run-at-time 0 nil #'cfwm-present-title frame)))
               (t
                (ignore-errors (childframe-wm-close controller id)))))))))))

(add-hook 'kill-buffer-hook #'cfwm--on-kill-buffer)

;;;; Direct window geometry

(defun childframe-wm-move (controller id dx dy)
  "Move window ID in CONTROLLER by DX and DY pixels and return its new rect."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let* ((rect (cfwm--window-rect window))
           (area (cfwm--usable-area controller))
           (moved (list (max (nth 0 area) (+ (nth 0 rect) dx))
                        (max (nth 1 area) (+ (nth 1 rect) dy))
                        (nth 2 rect) (nth 3 rect))))
      (setf (cfwm--window-saved window) nil
            (cfwm--window-rect window) moved)
      (when-let* ((frame (cfwm--window-frame window)))
        (cfwm-present-move (cfwm--controller-presenter controller) frame moved))
      moved)))

(defun childframe-wm-resize (controller id dw dh)
  "Resize window ID in CONTROLLER by DW and DH pixels and return its new rect."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let* ((rect (cfwm--window-rect window))
           (parent (cfwm--parent-frame controller))
           (min-width (* 12 (frame-char-width parent)))
           (min-height (* 5 (frame-char-height parent)))
           (sized (list (nth 0 rect) (nth 1 rect)
                        (max min-width (+ (nth 2 rect) dw))
                        (max min-height (+ (nth 3 rect) dh)))))
      (setf (cfwm--window-saved window) nil
            (cfwm--window-rect window) sized)
      (when-let* ((frame (cfwm--window-frame window)))
        (cfwm-present-resize (cfwm--controller-presenter controller) frame sized))
      sized)))

(defun childframe-wm-maximize (controller id)
  "Fill the parent frame with window ID and remember its previous rect."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (unless (cfwm--window-saved window)
      (cfwm--push-undo controller)
      (let ((full (cfwm--usable-area controller)))
        (setf (cfwm--window-saved window) (copy-sequence (cfwm--window-rect window))
              (cfwm--window-rect window) full)
        (when-let* ((frame (cfwm--window-frame window)))
          (cfwm-present-move (cfwm--controller-presenter controller) frame full))))
    (childframe-wm-focus controller id)))

(defun childframe-wm-unmaximize (controller id)
  "Restore window ID to the rect it had before `childframe-wm-maximize'."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (when-let* ((saved (cfwm--window-saved window)))
      (cfwm--push-undo controller)
      (setf (cfwm--window-rect window) saved
            (cfwm--window-saved window) nil)
      (when-let* ((frame (cfwm--window-frame window)))
        (cfwm-present-move (cfwm--controller-presenter controller) frame saved))
      (childframe-wm-focus controller id)
      saved)))

(defun childframe-wm-toggle-maximize (controller id)
  "Maximize window ID, or restore its previous rect if already maximized."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (if (cfwm--window-saved window)
        (childframe-wm-unmaximize controller id)
      (childframe-wm-maximize controller id))))

(defun cfwm--measure-buffer-content (buffer)
  "Return (MAX-PIXEL-WIDTH LINE-COUNT) across the first 400 lines of BUFFER."
  (with-current-buffer buffer
    (save-excursion
      (goto-char (point-min))
      (let ((lines 0) (width 0))
        (while (and (not (eobp)) (< lines 400))
          (setq width (max width (string-pixel-width
                                  (buffer-substring (line-beginning-position)
                                                    (line-end-position))))
                lines (1+ lines))
          (forward-line 1))
        (cons width lines)))))

(defun childframe-wm-fit (controller id)
  "Size window ID to its buffer content within CONTROLLER's usable area."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let* ((frame (cfwm--window-frame window))
           (rect (cfwm--window-rect window))
           (buffer (cfwm--window-buffer window)))
      (if (not (buffer-live-p buffer))
          rect
        (let* ((parent (cfwm--parent-frame controller))
               (area (cfwm--usable-area controller))
               (char-w (frame-char-width parent))
               (line-h (frame-char-height parent))
               (padding (+ (* 2 (max 0 childframe-wm-pane-padding)) 2))
               (measured (cfwm--measure-buffer-content buffer))
               (width (max (* 24 char-w)
                           (min (max 80 (nth 2 area))
                                (+ (car measured) padding (* 3 char-w)))))
               (win (and (framep frame) (cfwm--live-window frame)))
               (chrome (if (window-live-p win)
                           (+ (window-tab-line-height win)
                              (window-header-line-height win))
                         0))
               (height (max (* 8 line-h)
                            (min (max 80 (nth 3 area))
                                 (+ (* (cdr measured) line-h) chrome (* 2 line-h)))))
               (sized (list (nth 0 rect) (nth 1 rect) width height)))
          (setf (cfwm--window-rect window) sized)
          (when (framep frame)
            (cfwm-present-resize (cfwm--controller-presenter controller) frame sized))
          sized)))))

;;;; Tiled layout, floating layer and boundary resizing

(defun cfwm--usable-area (controller)
  "Return the inner pixel rectangle (X Y W H) available for panes on parent."
  (let* ((parent (cfwm--parent-frame controller))
         (root (frame-root-window parent))
         (edges (window-pixel-edges root))
         (root-bottom (nth 3 edges))
         (bottom-win (or (cl-find-if
                          (lambda (w)
                            (and (window-live-p w)
                                 (not (window-minibuffer-p w))
                                 (= (nth 3 (window-pixel-edges w)) root-bottom)))
                          (window-list parent 'no-minibuf))
                         (car (window-list parent 'no-minibuf))))
         (mb (minibuffer-window parent))
         ;; Keep bottom stable even when the echo area expands for ElDoc or CJK.
         (stable-bottom
          (if (and (window-live-p mb) (eq (window-frame mb) parent))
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

(defun cfwm--floating-default-rect (controller)
  "Return a centred floating (X Y W H) rect inside CONTROLLER's usable area."
  (let* ((area (cfwm--usable-area controller))
         (ax (nth 0 area)) (ay (nth 1 area))
         (aw (nth 2 area)) (ah (nth 3 area))
         (w (min (max 360 (round (* aw 0.68))) (max 120 (- aw 32))))
         (h (min (max 240 (round (* ah 0.66))) (max 100 (- ah 32)))))
    (list (+ ax (max 0 (/ (- aw w) 2)))
          (+ ay (max 0 (/ (- ah h) 2)))
          w h)))

(defun cfwm--sync-frame-z-group (controller window)
  "Synchronize WINDOW's `z-group' and accented border when floated over tiles."
  (let ((frame (and window (cfwm--window-frame window))))
    (when (cfwm--live-frame-p frame)
      (let* ((above (and (eq (cfwm--controller-layout controller) 'tiled)
                         (cfwm--window-float-flag-p window)))
             (palette (cfwm-theme-cached-palette (cfwm--controller-parent controller)))
             (border (if above
                         (cfwm-theme--mix-hex (plist-get palette :accent)
                                              (plist-get palette :line)
                                              0.55 (plist-get palette :accent))
                       (plist-get palette :line))))
        (set-frame-parameter frame 'z-group (when above 'above))
        (ignore-errors
          (set-face-background 'internal-border border frame)
          (set-face-background 'child-frame-border border frame))))))

(defun cfwm--raise-floating-layer (controller)
  "Keep visible floating and popup panes above tiled panes without focusing."
  (when (and (eq (cfwm--controller-presenter controller) 'frames)
             (eq (cfwm--controller-layout controller) 'tiled))
    (let* ((stack (cfwm--controller-stack controller))
           (floats (sort (copy-sequence (cfwm--floating-windows controller))
                         (lambda (a b)
                           (> (or (cl-position (cfwm--window-id a) stack) -1)
                              (or (cl-position (cfwm--window-id b) stack) -1))))))
      (dolist (win floats)
        (cfwm--sync-frame-z-group controller win)
        (let ((frame (cfwm--window-frame win)))
          (when (and (cfwm--live-frame-p frame) (frame-visible-p frame))
            (ignore-errors (raise-frame frame))))))))

(defun cfwm--seam-inset ()
  "Return (LO . HI): pixels a tiled pane yields on each side of an inner seam."
  (let* ((inner (max 0 (- childframe-wm-tile-gap 2)))
         (lo (/ inner 2)))
    (cons lo (- inner lo))))

(defun cfwm--inset (cells area)
  "Inset tiled CELLS inside AREA so every seam and edge equals the configured gap."
  (let* ((inset (cfwm--seam-inset))
         (lo (car inset))
         (hi (cdr inset))
         (outer (max 0 (1- childframe-wm-tile-gap)))
         (left (nth 0 area))
         (top (nth 1 area))
         (right (+ left (nth 2 area)))
         (bottom (+ top (nth 3 area))))
    (mapcar
     (lambda (cell)
       (let* ((x (nth 0 cell)) (y (nth 1 cell))
              (w (nth 2 cell)) (h (nth 3 cell))
              (x1 (+ x w)) (y1 (+ y h))
              (xl (cond ((<= x left) outer) ((< x right) lo) (t 0)))
              (xr (cond ((>= x1 right) outer) ((> x1 left) hi) (t 0)))
              (yt (cond ((<= y top) outer) ((< y bottom) lo) (t 0)))
              (yb (cond ((>= y1 bottom) outer) ((> y1 top) hi) (t 0))))
         (list (+ x xl) (+ y yt)
               (max 1 (- w xl xr))
               (max 1 (- h yt yb)))))
     cells)))

(defun cfwm--seam-of-edge (edge painted)
  "Convert visible pane EDGE position PAINTED into its underlying layout seam."
  (let ((inset (cfwm--seam-inset)))
    (pcase edge
      ((or 'right 'bottom) (+ painted (cdr inset)))
      (_ (- painted (car inset))))))

(defun cfwm--painted-of-edge (edge seam)
  "Convert layout SEAM into visible pane EDGE position."
  (let ((inset (cfwm--seam-inset)))
    (pcase edge
      ((or 'right 'bottom) (- seam (cdr inset)))
      (_ (+ seam (car inset))))))

(defun cfwm--boundary-position (rect edge)
  "Return the pixel coordinate of RECT's EDGE."
  (pcase edge
    ('left (nth 0 rect))
    ('right (+ (nth 0 rect) (nth 2 rect)))
    ('top (nth 1 rect))
    ('bottom (+ (nth 1 rect) (nth 3 rect)))))

(defun cfwm--axis-of (edge)
  "Return `x' for `left'/`right' EDGE, else `y'."
  (if (memq edge '(left right)) 'x 'y))

(defun cfwm--ensure-tree (controller &optional windows)
  "Ensure CONTROLLER's tiled split tree matches WINDOWS and return it."
  (let* ((windows (or windows (cfwm--layout-windows controller)))
         (ids (mapcar #'cfwm--window-id windows)))
    (setf (cfwm--controller-tree controller)
          (if (and (cfwm--controller-tree-locked controller)
                   (cfwm--controller-tree controller))
              (cfwm-tree--adjust (cfwm--controller-tree controller) ids)
            (cfwm-tree--build-preset childframe-wm-tile-style ids
                                     childframe-wm-master-count
                                     childframe-wm-master-size)))
    (cfwm--controller-tree controller)))

(defun cfwm--tree-rects (controller windows)
  "Return ((ID . RECT) ...) for tiled WINDOWS of CONTROLLER."
  (let* ((area (cfwm--usable-area controller))
         (tree (cfwm--ensure-tree controller windows))
         (raw (cfwm-tree--rects tree (nth 0 area) (nth 1 area)
                                (nth 2 area) (nth 3 area)))
         (leaf-ids (mapcar #'car raw))
         (cells (cfwm--inset (mapcar #'cdr raw) area)))
    (cl-loop for id in leaf-ids
             for cell in cells
             collect (cons id cell))))

(defun cfwm--present-mat (controller)
  "Show the background mat when CONTROLLER tiles real frames, else remove it."
  (when (eq (cfwm--controller-presenter controller) 'frames)
    (let* ((parent (cfwm--controller-parent controller))
           (area (and (eq (cfwm--controller-layout controller) 'tiled)
                      (cfwm--layout-windows controller)
                      (cfwm--usable-area controller)))
           (shared (cl-find-if
                    (lambda (other)
                      (and (not (eq other controller))
                           (eq (cfwm--controller-parent other) parent)
                           (cfwm--visible-windows other)))
                    cfwm--controllers)))
      (unless (and (null area) shared)
        (cfwm-present-mat 'frames parent area)))))

(defun cfwm--frame-matches-p (frame rect)
  "Return non-nil when live FRAME already occupies pixel RECT."
  (and (cfwm--live-frame-p frame)
       (equal (frame-position frame) (cons (nth 0 rect) (nth 1 rect)))
       (= (frame-pixel-width frame) (nth 2 rect))
       (= (frame-pixel-height frame) (nth 3 rect))))

(defun childframe-wm-retile (controller)
  "Recompute geometry of CONTROLLER's tiled windows and return count placed."
  (cfwm--present-mat controller)
  (when (eq (cfwm--controller-layout controller) 'tiled)
    (let* ((tiled (cfwm--layout-windows controller))
           (rects (cfwm--tree-rects controller tiled)))
      (dolist (cell rects)
        (let* ((id (car cell))
               (rect (cdr cell))
               (window (cfwm--window-record controller id)))
          (when (and window
                     (not (and (equal rect (cfwm--window-rect window))
                               (or (not (eq (cfwm--controller-presenter controller) 'frames))
                                   (cfwm--frame-matches-p (cfwm--window-frame window) rect)))))
            (setf (cfwm--window-rect window) rect
                  (cfwm--window-saved window) nil)
            (when (framep (cfwm--window-frame window))
              (cfwm-present-move (cfwm--controller-presenter controller)
                                 (cfwm--window-frame window) rect)))))
      (cfwm--raise-floating-layer controller)
      (length rects))))

(defun cfwm--ensure-tiled-layout (controller)
  "Put CONTROLLER into `tiled' layout if not already."
  (unless (eq (cfwm--controller-layout controller) 'tiled)
    (setf (cfwm--controller-layout controller) 'tiled)))

(defun cfwm--set-controller-tree (controller tree &optional locked)
  "Store TREE and LOCKED flag on CONTROLLER."
  (setf (cfwm--controller-tree controller) tree
        (cfwm--controller-tree-locked controller) locked))

(defun cfwm--floating-resized-rect (rect sides x y)
  "Return RECT with edges in SIDES dragged to X and Y, respecting minimums."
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

(defun cfwm--tree-split-bounds (controller id edge)
  "Return (TREE SPLIT BOUNDS) for the interior split on EDGE of pane ID."
  (let* ((tree (cfwm--ensure-tree controller))
         (split (cfwm-tree--edge-split tree id edge))
         (area (and split (cfwm--usable-area controller)))
         (bounds (and split
                      (cfwm-tree--node-bounds tree split
                                              (nth 0 area) (nth 1 area)
                                              (nth 2 area) (nth 3 area)))))
    (when bounds (list tree split bounds))))

(defun cfwm--tree-set-boundary (controller id edge coordinate)
  "Move the tree divider on EDGE of pane ID to seam COORDINATE."
  (when-let* ((info (cfwm--tree-split-bounds controller id edge)))
    (pcase-let ((`(,tree ,split ,bounds) info))
      (let* ((h (eq (cfwm-tree--axis split) 'h))
             (begin (if h (nth 0 bounds) (nth 1 bounds)))
             (extent (if h (nth 2 bounds) (nth 3 bounds))))
        (when (> extent 0)
          (let* ((min-px (cfwm-tree--min-share extent))
                 (min-r (min 0.45 (max 0.08 (/ (float min-px) extent))))
                 (ratio (max min-r (min (- 1.0 min-r)
                                        (/ (float (- coordinate begin)) extent)))))
            (unless (equal ratio (cfwm-tree--ratio split))
              (setf (cfwm--controller-tree controller)
                    (cfwm-tree--set-ratio tree split ratio)
                    (cfwm--controller-tree-locked controller) t)
              ratio)))))))

(defun cfwm--tree-seam-position (controller id edge)
  "Return pixel coordinate of the tree divider at EDGE of pane ID, or nil."
  (when-let* ((info (cfwm--tree-split-bounds controller id edge)))
    (pcase-let ((`(,_tree ,split ,bounds) info))
      (let* ((h (eq (cfwm-tree--axis split) 'h))
             (begin (if h (nth 0 bounds) (nth 1 bounds)))
             (extent (if h (nth 2 bounds) (nth 3 bounds))))
        (+ begin (round (* extent (cfwm-tree--ratio split))))))))

(defun cfwm--has-seam-p (controller id edge)
  "Return non-nil when EDGE of pane ID is a movable boundary."
  (let ((window (cfwm--window-record controller id)))
    (if (cfwm--window-floating-p controller window)
        t
      (and (cfwm-tree--edge-split (cfwm--ensure-tree controller) id edge) t))))

(defun cfwm--painted-position (controller id edge)
  "Return visible pixel coordinate of EDGE of pane ID."
  (let ((window (cfwm--window-record controller id)))
    (if (and window (not (cfwm--window-floating-p controller window)))
        (cfwm--painted-of-edge
         edge (or (cfwm--tree-seam-position controller id edge)
                  (cfwm--boundary-position (cfwm--window-rect window) edge)))
      (cfwm--boundary-position (cfwm--window-rect window) edge))))

(defun childframe-wm-resize-to (controller id sides position)
  "Place boundaries at SIDES of pane ID under parent pixel POSITION."
  (let* ((window (cfwm--window-record controller id))
         (sides (if (listp sides) sides (list sides))))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (if (cfwm--window-floating-p controller window)
        (let* ((old (cfwm--window-rect window))
               (rect (cfwm--floating-resized-rect old sides
                                                  (car position) (cdr position)))
               (frame (cfwm--window-frame window)))
          (unless (equal old rect)
            (setf (cfwm--window-saved window) nil
                  (cfwm--window-rect window) rect)
            (when (framep frame)
              (cfwm-present-move (cfwm--controller-presenter controller) frame rect)))
          rect)
      (let ((before (cfwm--controller-tree controller)))
        (dolist (side sides)
          (cfwm--tree-set-boundary
           controller id side
           (cfwm--seam-of-edge side
                               (if (eq (cfwm--axis-of side) 'x)
                                   (car position)
                                 (cdr position)))))
        (unless (equal before (cfwm--controller-tree controller))
          (childframe-wm-retile controller))
        (cfwm--window-rect (cfwm--window-record controller id))))))

(defun childframe-wm-resize-edge (controller id edge pixels)
  "Move the boundary at EDGE of pane ID by PIXELS and return the new rect."
  (let* ((window (cfwm--window-record controller id))
         (rect (and window (cfwm--window-rect window))))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let ((current (cfwm--painted-position controller id edge))
          (axis (cfwm--axis-of edge)))
      (childframe-wm-resize-to
       controller id (list edge)
       (cons (if (eq axis 'x) (+ current pixels) (nth 0 rect))
             (if (eq axis 'y) (+ current pixels) (nth 1 rect)))))))

(defun childframe-wm-set-tile-gap (gap)
  "Set the gutter between tiled panes to GAP pixels and retile all controllers."
  (interactive (list (read-number "Pane gap in pixels: " childframe-wm-tile-gap)))
  (unless (and (integerp gap) (>= gap 0))
    (signal 'childframe-wm-error (list "gap must be a whole number of pixels" gap)))
  (setq childframe-wm-tile-gap gap)
  (dolist (controller cfwm--controllers)
    (unless (eq (cfwm--controller-layout controller) 'floating)
      (childframe-wm-retile controller)))
  (message "Pane gap set to %d px" gap)
  gap)

(defun cfwm-layout-label (layout)
  "Return the display label for LAYOUT from `childframe-wm-layout-labels'."
  (or (cdr (assq layout childframe-wm-layout-labels))
      (format "%s" layout)))

(defun childframe-wm-set-layout (controller layout)
  "Switch CONTROLLER to LAYOUT (`tiled' or `floating') and return LAYOUT."
  (unless (memq layout '(tiled floating))
    (signal 'childframe-wm-error (list "unknown layout" layout)))
  (unless (eq (cfwm--controller-layout controller) layout)
    (cfwm--push-undo controller))
  (setf (cfwm--controller-layout controller) layout)
  (dolist (window (cfwm--controller-window-list controller))
    (cfwm--sync-frame-z-group controller window)
    (cfwm-present-title (cfwm--window-frame window)))
  (childframe-wm-retile controller)
  (cfwm-present-refresh-dock)
  layout)

(defun cfwm--initial-float-rect (controller window)
  "Return the geometry WINDOW should take when lifted onto the floating layer."
  (let* ((area (cfwm--usable-area controller))
         (cur (cfwm--window-rect window))
         (too-big (and cur area
                       (or (>= (nth 2 cur) (round (* (nth 2 area) 0.85)))
                           (>= (nth 3 cur) (round (* (nth 3 area) 0.85)))))))
    (if (or (null cur) too-big)
        (cfwm--floating-default-rect controller)
      (copy-sequence cur))))

(defun childframe-wm-set-floating (controller id floating)
  "Set whether individual pane ID in CONTROLLER floats above tiled panes."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (let ((want (and floating t))
          (was (cfwm--window-float-flag-p window)))
      (unless (eq want was)
        (cfwm--push-undo controller)
        (setf (cfwm--window-floating window) want)
        (if want
            (let ((rect (cfwm--initial-float-rect controller window)))
              (when-let* ((tree (cfwm--controller-tree controller)))
                (setf (cfwm--controller-tree controller)
                      (cfwm-tree--without tree id)))
              (setf (cfwm--window-saved window) nil
                    (cfwm--window-rect window) rect)
              (cfwm--sync-frame-z-group controller window)
              (when-let* ((frame (cfwm--window-frame window)))
                (cfwm-present-move (cfwm--controller-presenter controller) frame rect)))
          (setf (cfwm--window-popup window) nil
                (cfwm--window-saved window) nil)
          (cfwm--sync-frame-z-group controller window))
        (childframe-wm-retile controller)
        (childframe-wm-focus controller id)
        (cfwm-present-title (cfwm--window-frame window))
        (cfwm-present-refresh-dock))
      want)))

(defun childframe-wm-arrange (style &optional controller)
  "Rearrange CONTROLLER's tiled panes into preset STYLE.
STYLE is `master', `grid' or `columns'."
  (interactive
   (list (intern (completing-read "Arrange preset: " '("master" "grid" "columns") nil t))))
  (unless (memq style '(master grid columns))
    (signal 'childframe-wm-error (list "unknown arrange preset" style)))
  (let ((controller (or controller (cfwm--active-controller))))
    (cfwm--push-undo controller)
    (setq childframe-wm-tile-style style)
    (setf (cfwm--controller-layout controller) 'tiled
          (cfwm--controller-tree controller) nil
          (cfwm--controller-tree-locked controller) nil)
    (dolist (window (cfwm--controller-window-list controller))
      (cfwm--sync-frame-z-group controller window)
      (cfwm-present-title (cfwm--window-frame window)))
    (childframe-wm-retile controller)
    (cfwm-present-refresh-dock)
    (when (called-interactively-p 'any)
      (message "Arranged panes (%s)" style))
    style))

(defun childframe-wm-balance (&optional controller)
  "Rebalance CONTROLLER's split tree ratios to equal shares."
  (interactive)
  (let* ((controller (or controller (cfwm--active-controller)))
         (layout (cfwm--controller-layout controller)))
    (cfwm--push-undo controller)
    (when (eq layout 'tiled)
      (when-let* ((tree (cfwm--ensure-tree controller)))
        (setf (cfwm--controller-tree controller) (cfwm-tree--balance tree)
              (cfwm--controller-tree-locked controller) t)))
    (childframe-wm-retile controller)
    (when (called-interactively-p 'any)
      (message "Pane ratios balanced"))
    layout))

(defun childframe-wm-swap-master (controller id)
  "Promote window ID to the primary (master/first) slot of CONTROLLER."
  (let ((window (cfwm--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    (cfwm--push-undo controller)
    (let ((first (cl-loop for other in (cfwm--controller-window-list controller)
                          minimize (cfwm--window-order other))))
      (setf (cfwm--window-order window) (1- first)))
    (when (and (cfwm--controller-tree-locked controller)
               (cfwm--controller-tree controller)
               (not (cfwm--window-floating-p controller window)))
      (let* ((tree (cfwm--controller-tree controller))
             (head (car (cfwm-tree--leaves tree))))
        (when (and head (not (eq head id)) (cfwm-tree--contains-p tree id))
          (setf (cfwm--controller-tree controller)
                (cfwm-tree--swap tree id head)))))
    (childframe-wm-retile controller)
    (cfwm-present-refresh-dock)
    id))

(defun childframe-wm-tree-drop (controller dragged target side)
  "Drop DRAGGED onto SIDE of TARGET in CONTROLLER and retile."
  (let* ((dragged-rec (cfwm--window-record controller dragged))
         (tree (cfwm--ensure-tree controller))
         (placed (cfwm-tree--split-at tree target dragged side))
         (axis (if (memq side '(left right)) 'h 'v))
         (placed (when placed (cfwm-tree--balance-axis placed axis))))
    (when placed
      (cfwm--push-undo controller)
      (cfwm--ensure-tiled-layout controller)
      (when (cfwm--window-float-flag-p dragged-rec)
        (setf (cfwm--window-floating dragged-rec) nil
              (cfwm--window-popup dragged-rec) nil)
        (cfwm--sync-frame-z-group controller dragged-rec))
      (setf (cfwm--controller-tree controller) placed
            (cfwm--controller-tree-locked controller) t)
      (childframe-wm-retile controller)
      (cfwm-present-refresh-dock))
    (cfwm--controller-tree controller)))

(defun childframe-wm-split (controller id side)
  "Split pane ID along SIDE (`left'/`right'/`top'/`bottom') and return new id."
  (unless (memq side '(left right top bottom))
    (signal 'childframe-wm-error (list "unknown split side" side)))
  (let ((record (cfwm--window-record controller id)))
    (unless record
      (signal 'childframe-wm-error (list "unknown window" id)))
    (cfwm--push-undo controller)
    (when (cfwm--window-float-flag-p record)
      (setf (cfwm--window-floating record) nil
            (cfwm--window-popup record) nil)
      (cfwm--sync-frame-z-group controller record))
    (cfwm--ensure-tiled-layout controller)
    (let ((base-tree (cfwm--ensure-tree controller))
          (buf (cfwm--window-buffer record)))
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

;;;; Echo-area status announcement

(defun cfwm--announce-focus (controller)
  "Echo the focused pane's mode line when `childframe-wm-status-line' is non-nil."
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
                         (or mode-line-format (default-value 'mode-line-format))
                         nil
                         (and (window-live-p win) (eq (window-buffer win) buffer) win)
                         buffer))))
               (line (replace-regexp-in-string "[\r\n]+" " " line))
               (title (cfwm--window-title window))
               (text (cond
                      ((string-empty-p line) title)
                      ((string-search title line) line)
                      (t (concat title "  " line))))
               (parent (cfwm--parent-frame controller))
               (max-w (max 10 (- (frame-width (if (cfwm--live-frame-p parent)
                                                  parent
                                                (selected-frame)))
                                 2)))
               (message-log-max nil))
          (message "%s" (truncate-string-to-width text max-w nil nil "…")))))))

(provide 'childframe-wm-core)
;;; childframe-wm-core.el ends here
