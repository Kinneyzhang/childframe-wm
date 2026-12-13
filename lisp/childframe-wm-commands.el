;;; childframe-wm-commands.el --- Interactive user commands -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: interactive commands acting on the active controller and focused
;; pane (opening, cycling, directional focus, splitting, tab control, workspace
;; management, solo maximize, home parking, floating toggle, and nudging).

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-tree)
(require 'childframe-wm-present)
(require 'childframe-wm-core)
(require 'childframe-wm-undo)

(defconst childframe-wm--cascade-step 24
  "Pixel offset between cascaded windows opened interactively in floating mode.")

(defcustom childframe-wm-nudge-step 10
  "Pixels one arrow key moves or resizes a window."
  :type 'integer
  :group 'childframe-wm)

;;;; Opening, closing, cycling, minimizing

(defun cfwm--next-rect (controller)
  "Return a cascaded floating rectangle for the next window of CONTROLLER."
  (let* ((count (length (cfwm--controller-stack controller)))
         (area (cfwm--usable-area controller))
         (offset (* childframe-wm--cascade-step (mod count 8))))
    (list 'rect (+ (nth 0 area) 40 offset)
          (+ (nth 1 area) 40 offset) 640 360)))

(defun childframe-wm-open-buffer (buffer)
  "Show BUFFER in a new window of the active controller and focus it."
  (interactive "bBuffer: ")
  (let* ((buffer (or (get-buffer buffer)
                     (user-error "No buffer named %s" buffer)))
         (controller (cfwm--active-controller))
         (sole-floating (and (eq (cfwm--controller-layout controller) 'floating)
                             (null (cfwm--visible-windows controller))))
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
  "Visit FILE and show it in a new window of the active controller."
  (interactive "fFile: ")
  (childframe-wm-open-buffer (find-file-noselect file)))

(defun childframe-wm-open-current-buffer ()
  "Open the current buffer directly in a new pane without prompting."
  (interactive)
  (childframe-wm-open-buffer (current-buffer)))

(defun childframe-wm-cycle (&optional n)
  "Focus the next visible focusable pane of the active workspace, N steps."
  (interactive "p")
  (let* ((controller (cfwm--active-controller))
         (visible (mapcar #'cfwm--window-id
                          (seq-filter #'cfwm--window-keys
                                      (cfwm--visible-windows controller))))
         (steps (or n 1)))
    (if visible
        (let* ((current (cfwm--current-pane controller))
               (index (or (cl-position current visible) -1))
               (target (nth (mod (+ index steps) (length visible)) visible)))
          (childframe-wm-focus controller target)
          target)
      (let* ((active (cfwm--controller-active controller))
             (minimized (cl-find-if
                         (lambda (id)
                           (let ((w (cfwm--window-record controller id)))
                             (and w (cfwm--window-keys w)
                                  (eq (cfwm--window-workspace w) active))))
                         (cfwm--controller-stack controller))))
        (when minimized
          (childframe-wm-focus controller minimized)
          minimized)))))

(defun childframe-wm-close-focused ()
  "Close the focused window of the active controller."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (and id (childframe-wm-close controller id))))

(defun childframe-wm-minimize-focused ()
  "Minimize the focused window of the active controller."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (and id (childframe-wm-minimize controller id))))

(defun childframe-wm-restore-window ()
  "Pick a minimized window of the active controller and show it again."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (minimized (cl-remove-if-not
                     (lambda (id)
                       (let ((w (cfwm--window-record controller id)))
                         (and w (eq (cfwm--window-state w) 'minimized))))
                     (cfwm--controller-stack controller))))
    (unless minimized
      (user-error "No minimized panes"))
    (let ((id (if (cdr minimized)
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

;;;; Interactive tab commands

(defun childframe-wm-tab-new ()
  "Add a tab to the focused pane showing the same buffer it currently displays."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (window (and id (cfwm--window-record controller id)))
         (tab (and window (cfwm--window-active window)))
         (buffer (and tab (cfwm--tab-buffer tab))))
    (if (and id (buffer-live-p buffer))
        (childframe-wm-tab-add controller id buffer (cfwm--tab-title tab))
      (user-error "No pane to add a tab to"))))

(defun childframe-wm-tab-new-buffer ()
  "Prompt for a buffer and open it as a new tab of the focused pane."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id (user-error "No pane to add a tab to"))
    (let* ((name (read-buffer "Buffer for the new tab: " nil t))
           (buffer (and name (get-buffer name))))
      (when (buffer-live-p buffer)
        (childframe-wm-tab-add controller id buffer)))))

(defun childframe-wm-tab-open-file (file)
  "Visit FILE and open it as a new tab of the focused pane."
  (interactive
   (let* ((controller (cfwm--active-controller))
          (id (cfwm--current-pane controller)))
     (unless id (user-error "No pane to add a tab to"))
     (list (read-file-name "File for new tab: "))))
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id (user-error "No pane to add a tab to"))
    (childframe-wm-tab-add controller id (find-file-noselect file))))

(defun childframe-wm-tab-next-focused (&optional n)
  "Move N tabs forward inside the focused pane."
  (interactive "p")
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (when id (childframe-wm-tab-next controller id n))))

(defun childframe-wm-tab-previous-focused ()
  "Move to the previous tab of the focused pane."
  (interactive)
  (childframe-wm-tab-next-focused -1))

(defun childframe-wm-tab-close-focused ()
  "Close the active tab of the focused pane."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (when id (childframe-wm-tab-close controller id))))

(defun childframe-wm-tab-close-others-focused ()
  "Close every tab of the focused pane except the active one."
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
          (cfwm-present-release-buffer buf))
        (cfwm-present-title (cfwm--window-frame window))
        (cfwm-present-refresh-dock)))))

(defun childframe-wm-tab-goto (number)
  "Show the NUMBERth tab of the focused pane, reading digit keys directly."
  (interactive
   (list (if (and (characterp last-command-event)
                  (<= ?1 last-command-event ?9))
             (- last-command-event ?0)
           (read-number "Tab number: "))))
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id (user-error "No pane is focused"))
    (childframe-wm-tab-by-number controller id number)))

;;;; Interactive workspace commands

(defun childframe-wm-switch-workspace-interactively ()
  "Prompt for a workspace of the active controller and switch to it."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (workspaces (cfwm--controller-workspaces controller))
         (name (completing-read "Workspace: " (mapcar #'symbol-name workspaces)
                                nil t nil nil
                                (symbol-name (cfwm--controller-active controller)))))
    (childframe-wm-switch-workspace controller (intern name))))

(defun childframe-wm-workspace-goto (number)
  "Switch to the 1-based NUMBERth workspace of the active controller."
  (interactive
   (list (if (and (characterp last-command-event)
                  (<= ?1 last-command-event ?9))
             (- last-command-event ?0)
           (read-number "Workspace number: "))))
  (let* ((controller (cfwm--active-controller))
         (spaces (cfwm--controller-workspaces controller))
         (target (and (integerp number) (> number 0)
                      (nth (1- number) spaces))))
    (unless target
      (user-error "No workspace #%s (have %d)" number (length spaces)))
    (childframe-wm-switch-workspace controller target)))

(defun childframe-wm-new-workspace (name)
  "Add workspace NAME to the active controller and switch to it."
  (interactive "sNew workspace name: ")
  (let* ((trimmed (string-trim (if (symbolp name) (symbol-name name) (format "%s" name))))
         (controller (cfwm--active-controller)))
    (when (string-empty-p trimmed)
      (user-error "Workspace name cannot be empty"))
    (childframe-wm-add-workspace controller (intern trimmed))
    (childframe-wm-retile controller)))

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

(defun childframe-wm-delete-current-workspace ()
  "Delete the active workspace, migrating any of its panes to another."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (ws (cfwm--controller-active controller))
         (spaces (cfwm--controller-workspaces controller))
         (count (length (seq-filter
                         (lambda (w) (eq (cfwm--window-workspace w) ws))
                         (cfwm--controller-window-list controller)))))
    (unless (cdr spaces)
      (user-error "Cannot delete the last workspace"))
    (when (or (= count 0)
              (y-or-n-p (format "Delete workspace %s (%d pane%s will move to another workspace)? "
                                ws count (if (= count 1) "" "s"))))
      (let ((dest (childframe-wm-delete-workspace controller ws)))
        (message "Deleted workspace %s; active workspace: %s" ws dest)
        dest))))

(defun childframe-wm-move-focused-to-workspace (workspace)
  "Move the focused pane to WORKSPACE."
  (interactive
   (let* ((controller (cfwm--active-controller))
          (id (cfwm--current-pane controller)))
     (unless id (user-error "No pane is focused"))
     (list (intern (completing-read "Workspace: "
                                    (mapcar #'symbol-name
                                            (cfwm--controller-workspaces controller))
                                    nil t)))))
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id (user-error "No pane is focused"))
    (childframe-wm-move-workspace controller id workspace)))

;;;; Splits and directional focus

(defun childframe-wm-split-focused (side)
  "Split the focused pane along SIDE."
  (interactive
   (let* ((controller (cfwm--active-controller))
          (id (cfwm--current-pane controller)))
     (unless id (user-error "No pane to split"))
     (list (intern (completing-read "Side: " '("left" "right" "top" "bottom") nil t)))))
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (unless id (user-error "No pane to split"))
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
  "Return the centre of RECT as (X . Y)."
  (cons (+ (nth 0 rect) (/ (nth 2 rect) 2))
        (+ (nth 1 rect) (/ (nth 3 rect) 2))))

(defun cfwm--direction-candidate (rect other direction)
  "Score OTHER rect relative to RECT in DIRECTION.
Returns `(overlap . SCORE)', `(cone . SCORE)', or nil when not in DIRECTION."
  (let* ((horizontal (memq direction '(left right)))
         (c-left (nth 0 rect)) (c-top (nth 1 rect))
         (c-right (+ c-left (nth 2 rect))) (c-bottom (+ c-top (nth 3 rect)))
         (o-left (nth 0 other)) (o-top (nth 1 other))
         (o-right (+ o-left (nth 2 other))) (o-bottom (+ o-top (nth 3 other)))
         (cc (cfwm--rect-centre rect))
         (oc (cfwm--rect-centre other))
         (dx (- (car oc) (car cc)))
         (dy (- (cdr oc) (cdr cc)))
         (along (pcase direction ('left (- dx)) ('right dx) ('up (- dy)) ('down dy)))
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
      (cons 'overlap (+ (* 2 (max 0 edge-gap)) across)))
     ((and (> along 0) (> along across))
      (cons 'cone (+ along (* 2 across)))))))

(defun cfwm--neighbor-in-direction (controller direction &optional tiled-only)
  "Return the nearest pane id in DIRECTION from current pane of CONTROLLER.
When TILED-ONLY is non-nil, consider only tiled panes in the active workspace."
  (let* ((current (cfwm--current-pane controller))
         (record (and current (cfwm--window-record controller current)))
         (rect (and record (cfwm--window-rect record))))
    (unless rect (user-error "No pane is focused"))
    (let ((best-ov nil) (best-ov-d most-positive-fixnum)
          (best-cn nil) (best-cn-d most-positive-fixnum)
          (pool (if tiled-only
                    (cfwm--layout-windows controller)
                  (cfwm--visible-windows controller))))
      (dolist (window pool)
        (when (and (cfwm--window-keys window)
                   (not (eq (cfwm--window-id window) current)))
          (pcase (cfwm--direction-candidate rect (cfwm--window-rect window) direction)
            (`(overlap . ,score)
             (when (< score best-ov-d)
               (setq best-ov-d score best-ov (cfwm--window-id window))))
            (`(cone . ,score)
             (when (< score best-cn-d)
               (setq best-cn-d score best-cn (cfwm--window-id window)))))))
      (or best-ov best-cn))))

(defun childframe-wm-focus-direction (direction &optional controller)
  "Focus the nearest pane in DIRECTION (`left'/`right'/`up'/`down')."
  (interactive
   (list (intern (completing-read "Direction: " '("left" "right" "up" "down") nil t))))
  (let* ((controller (or controller (cfwm--active-controller)))
         (best (cfwm--neighbor-in-direction controller direction)))
    (if best
        (childframe-wm-focus controller best)
      (user-error "No pane to the %s" direction))))

(defun childframe-wm-focus-left (&optional controller)
  "Focus the pane to the left of the current one."
  (interactive)
  (childframe-wm-focus-direction 'left controller))

(defun childframe-wm-focus-right (&optional controller)
  "Focus the pane to the right of the current one."
  (interactive)
  (childframe-wm-focus-direction 'right controller))

(defun childframe-wm-focus-up (&optional controller)
  "Focus the pane above the current one."
  (interactive)
  (childframe-wm-focus-direction 'up controller))

(defun childframe-wm-focus-down (&optional controller)
  "Focus the pane below the current one."
  (interactive)
  (childframe-wm-focus-direction 'down controller))

(defun childframe-wm-swap-direction (direction &optional controller)
  "Swap the focused tiled pane with its neighbor in DIRECTION."
  (interactive
   (list (intern (completing-read "Swap direction: " '("left" "right" "up" "down") nil t))))
  (let* ((controller (or controller (cfwm--active-controller)))
         (current (cfwm--current-pane controller))
         (record (and current (cfwm--window-record controller current))))
    (unless record (user-error "No pane is focused"))
    (when (cfwm--window-floating-p controller record)
      (user-error "Cannot swap a floating pane in a tiled grid"))
    (let ((target (cfwm--neighbor-in-direction controller direction t)))
      (if target
          (childframe-wm-swap controller current target)
        (user-error "No tiled pane to the %s" direction)))))

(defun childframe-wm-swap-left (&optional controller)
  "Swap the focused tiled pane with the pane to its left."
  (interactive)
  (childframe-wm-swap-direction 'left controller))

(defun childframe-wm-swap-right (&optional controller)
  "Swap the focused tiled pane with the pane to its right."
  (interactive)
  (childframe-wm-swap-direction 'right controller))

(defun childframe-wm-swap-up (&optional controller)
  "Swap the focused tiled pane with the pane above it."
  (interactive)
  (childframe-wm-swap-direction 'up controller))

(defun childframe-wm-swap-down (&optional controller)
  "Swap the focused tiled pane with the pane below it."
  (interactive)
  (childframe-wm-swap-direction 'down controller))

;;;; Home parking, solo maximize, layout and floating toggles

(defun cfwm--home-restore (controller)
  "Restore panes parked by `childframe-wm-home' on CONTROLLER."
  (pcase-let ((`(,main ,_ctrl ,ids ,saved-tree ,saved-locked ,prev-focused ,saved-ws)
               (cfwm--controller-home-state controller)))
    (setf (cfwm--controller-home-state controller) nil)
    (let* ((live-id (cfwm--restore-parked-panes
                     controller ids saved-tree saved-locked saved-ws))
           (prev-win (and prev-focused (cfwm--window-record controller prev-focused)))
           (focus-id (if (and prev-win (eq (cfwm--window-workspace prev-win) saved-ws))
                         prev-focused
                       live-id)))
      (if focus-id
          (childframe-wm-focus controller focus-id)
        (when (cfwm--live-frame-p main)
          (select-frame-set-input-focus main)))
      (cfwm-present-refresh-dock)
      ids)))

(defun cfwm--home-park (frame controller interactive-p)
  "Hide visible panes of CONTROLLER's active workspace and focus main FRAME."
  (let* ((main (cfwm--top-frame frame))
         (presenter (cfwm--controller-presenter controller))
         (active-ws (cfwm--controller-active controller))
         (focused (cfwm--current-pane controller))
         (saved-tree (copy-tree (cfwm--controller-tree controller)))
         (saved-locked (cfwm--controller-tree-locked controller))
         (ids (mapcar #'cfwm--window-id (cfwm--visible-windows controller))))
    (setf (cfwm--controller-home-state controller) nil)
    (if ids
        (progn
          (dolist (id ids)
            (when-let* ((window (cfwm--window-record controller id)))
              (setf (cfwm--window-state window) 'minimized)
              (when-let* ((wframe (cfwm--window-frame window)))
                (cfwm-present-hide presenter wframe))))
          (setf (cfwm--controller-home-state controller)
                (list main controller ids saved-tree saved-locked focused active-ws))
          (cfwm--present-mat controller)
          (cfwm-present-refresh-dock))
      (when interactive-p
        (message "No open panes in the active workspace")))
    (when (cfwm--live-frame-p main)
      (select-frame-set-input-focus main))
    ids))

(defun childframe-wm-home ()
  "Hide active workspace panes to reveal the parent frame, or restore them."
  (interactive)
  (let* ((frame (selected-frame))
         (controller (cfwm--active-controller))
         (home (cfwm--controller-home-state controller))
         (cfwm--suppress-undo t))
    (if (and (cfwm--home-active-p controller)
             (or (eq frame (nth 0 home))
                 (eq (cfwm--top-frame frame) (nth 0 home))))
        (cfwm--home-restore controller)
      (cfwm--home-park frame controller (called-interactively-p 'any)))))

(defun childframe-wm-toggle-maximize-focused ()
  "Maximize or solo-focus the focused pane, or restore the previous layout."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (window (and id (cfwm--window-record controller id))))
    (unless window (user-error "No pane is focused"))
    (if (cfwm--window-floating-p controller window)
        (childframe-wm-toggle-maximize controller id)
      (let* ((workspace (cfwm--controller-active controller))
             (presenter (cfwm--controller-presenter controller))
             (visible (cfwm--layout-windows controller))
             (solos (cfwm--controller-workspace-solo controller)))
        (cond
         ((and (= 1 (length visible)) (cfwm--exit-solo controller id))
          (message "Restored all panes"))
         ((cdr visible)
          (cfwm--push-undo controller)
          (let ((cfwm--suppress-undo t)
                (saved-t (copy-tree (cfwm--controller-tree controller)))
                (saved-l (cfwm--controller-tree-locked controller))
                (hidden nil))
            (dolist (win visible)
              (let ((wid (cfwm--window-id win)))
                (unless (eq wid id)
                  (push wid hidden)
                  (setf (cfwm--window-state win) 'minimized)
                  (when-let* ((frame (cfwm--window-frame win)))
                    (cfwm-present-hide presenter frame)))))
            (puthash workspace (list (nreverse hidden) saved-t saved-l) solos)
            (childframe-wm-retile controller)
            (childframe-wm-focus controller id)
            (cfwm-present-refresh-dock))
          (message "Soloing focused pane"))
         (t (childframe-wm-focus controller id)))))))

(defun childframe-wm-toggle-float (&optional controller id)
  "Float the focused pane above tiled panes, or dock it back into tiling."
  (interactive)
  (let* ((controller (or controller (cfwm--active-controller)))
         (id (or id (cfwm--current-pane controller)))
         (window (and id (cfwm--window-record controller id))))
    (unless window (user-error "No pane to toggle floating"))
    (let ((result (childframe-wm-set-floating
                   controller id (not (cfwm--window-float-flag-p window)))))
      (when (called-interactively-p 'any)
        (message (if result "Pane floated" "Pane docked into tiling")))
      result)))

(defun childframe-wm-toggle-layout ()
  "Toggle the active controller between `tiled' and `floating' layouts."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (next (if (eq (cfwm--controller-layout controller) 'tiled)
                   'floating
                 'tiled)))
    (childframe-wm-set-layout controller next)
    (message "Layout: %s" (cfwm--layout-label next))
    next))

(defun childframe-wm-swap-master-focused ()
  "Bring the focused window of the active controller to the master slot."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (and id (childframe-wm-swap-master controller id))))

;;;; Focused move, resize, nudge and popup quit

(defun cfwm--move-focused (dx dy)
  "Move the focused window of the active controller by DX and DY pixels."
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller)))
    (and id (childframe-wm-move controller id dx dy))))

(defun cfwm--resize-focused (dw dh)
  "Change the focused pane's size by DW and DH pixels."
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (window (and id (cfwm--window-record controller id))))
    (when window
      (if (cfwm--window-floating-p controller window)
          (childframe-wm-resize controller id dw dh)
        (unless (zerop dw)
          (when-let* ((edge (cond ((cfwm--has-seam-p controller id 'right) 'right)
                                  ((cfwm--has-seam-p controller id 'left) 'left))))
            (childframe-wm-resize-edge controller id edge dw)))
        (unless (zerop dh)
          (when-let* ((edge (cond ((cfwm--has-seam-p controller id 'bottom) 'bottom)
                                  ((cfwm--has-seam-p controller id 'top) 'top))))
            (childframe-wm-resize-edge controller id edge dh)))
        (cfwm--window-rect (cfwm--window-record controller id))))))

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
  "Move the focused window by an arrow key, or resize it with Shift held."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (key (event-basic-type last-command-event))
         (resize (and (memq 'shift (event-modifiers last-command-event)) t))
         (dx (pcase key ('left (- childframe-wm-nudge-step))
                  ('right childframe-wm-nudge-step) (_ 0)))
         (dy (pcase key ('up (- childframe-wm-nudge-step))
                  ('down childframe-wm-nudge-step) (_ 0))))
    (unless id (user-error "No pane is focused"))
    (unless (eq last-command 'childframe-wm-nudge)
      (cfwm--push-undo controller))
    (if resize
        (cfwm--resize-focused dx dy)
      (cfwm--move-focused dx dy))
    (set-transient-map cfwm--nudge-map)))

(defun childframe-wm-quit-popup-window ()
  "Close the focused transient popup pane and restore focus to the previous pane."
  (interactive)
  (let* ((controller (cfwm--active-controller))
         (id (cfwm--current-pane controller))
         (win (and id (cfwm--window-record controller id))))
    (if (and win (cfwm--window-popup win))
        (childframe-wm-close controller id)
      (quit-window))))

(provide 'childframe-wm-commands)
;;; childframe-wm-commands.el ends here
