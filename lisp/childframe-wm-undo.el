;;; childframe-wm-undo.el --- Layout snapshot and undo history -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: per-controller layout undo snapshots covering workspaces, split
;; trees, window geometry, floating flags, minimized state, tabs, and focus.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-tree)
(require 'childframe-wm-present)
(require 'childframe-wm-core)

(defvar cfwm-undo-limit 20
  "Maximum number of layout snapshots kept per controller.")

(defun cfwm-undo--copy-hash-table (table)
  "Return a copy of hash table TABLE with copied values."
  (let ((copy (make-hash-table :test (hash-table-test table))))
    (maphash (lambda (k v) (puthash k (copy-tree v) copy)) table)
    copy))

(defun cfwm-undo--snapshot-window (window)
  "Return a serializable snapshot plist for WINDOW."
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
        :floating (cfwm--window-floating window)
        :active-tab (cfwm--window-active-tab window)
        :tabs (mapcar #'copy-cfwm--tab (cfwm--window-tabs window))))

(defun cfwm-undo--capture (controller)
  "Return a full layout snapshot plist for CONTROLLER."
  (let ((stable (cfwm--stable-windows controller)))
    (list :layout (cfwm--controller-layout controller)
          :tile-style childframe-wm-tile-style
          :workspaces (copy-sequence (cfwm--controller-workspaces controller))
          :active (cfwm--controller-active controller)
          :stack (copy-sequence (cfwm--controller-stack controller))
          :history (copy-sequence (cfwm--controller-history controller))
          :focused (cfwm--focused controller)
          :tree (copy-tree (cfwm--controller-tree controller))
          :tree-locked (cfwm--controller-tree-locked controller)
          :workspace-trees (cfwm-undo--copy-hash-table
                            (cfwm--controller-workspace-trees controller))
          :workspace-solo (cfwm-undo--copy-hash-table
                           (cfwm--controller-workspace-solo controller))
          :ids (mapcar #'cfwm--window-id stable)
          :windows (mapcar #'cfwm-undo--snapshot-window stable))))

(defun cfwm-undo--push-stack (snapshot stack)
  "Prepend SNAPSHOT onto STACK, capping length at `cfwm-undo-limit'."
  (let ((next (cons snapshot stack)))
    (if (> (length next) cfwm-undo-limit)
        (cl-subseq next 0 cfwm-undo-limit)
      next)))

(defun cfwm--push-undo (controller)
  "Record a layout snapshot for CONTROLLER unless undo recording is suppressed."
  (unless cfwm--suppress-undo
    (setf (cfwm--controller-undo-stack controller)
          (cfwm-undo--push-stack (cfwm-undo--capture controller)
                                 (cfwm--controller-undo-stack controller))
          (cfwm--controller-redo-stack controller) nil)))

(defun cfwm-undo--active-tab-id (wanted live-tabs)
  "Return WANTED if present in LIVE-TABS, else the first tab's id."
  (if (cl-find wanted live-tabs :key #'cfwm--tab-id)
      wanted
    (cfwm--tab-id (car live-tabs))))

(defun cfwm-undo--restore-existing (presenter window entry live-tabs)
  "Update live WINDOW from snapshot ENTRY and LIVE-TABS via PRESENTER."
  (let ((prev-state (cfwm--window-state window))
        (want-state (plist-get entry :state)))
    (setf (cfwm--window-workspace window) (plist-get entry :workspace)
          (cfwm--window-rect window) (copy-sequence (plist-get entry :rect))
          (cfwm--window-saved window) (copy-sequence (plist-get entry :saved))
          (cfwm--window-order window) (plist-get entry :order)
          (cfwm--window-popup window) (plist-get entry :popup)
          (cfwm--window-floating window) (plist-get entry :floating)
          (cfwm--window-state window) want-state)
    (when live-tabs
      (setf (cfwm--window-tabs window) (mapcar #'copy-cfwm--tab live-tabs)
            (cfwm--window-active-tab window)
            (cfwm-undo--active-tab-id (plist-get entry :active-tab) live-tabs)
            (cfwm--window-title window)
            (cfwm--tab-title (cfwm--window-active window))))
    (when (and (cfwm--window-frame window) (not (eq prev-state want-state)))
      (if (eq want-state 'minimized)
          (cfwm-present-hide presenter (cfwm--window-frame window))
        (cfwm-present-show presenter (cfwm--window-frame window))))))

(defun cfwm-undo--reopen-window (controller presenter entry live-tabs)
  "Reopen a closed window from snapshot ENTRY when LIVE-TABS remain alive."
  (let* ((id (plist-get entry :id))
         (first-tab (car live-tabs))
         (reopened
          (cfwm--window-create
           :id id
           :order (plist-get entry :order)
           :title (cfwm--tab-title first-tab)
           :host (list :buffer (cfwm--tab-buffer first-tab))
           :keys (plist-get entry :keys)
           :fit (plist-get entry :fit)
           :popup (plist-get entry :popup)
           :floating (plist-get entry :floating)
           :close (plist-get entry :close)
           :dismiss (plist-get entry :dismiss)
           :dedicated (plist-get entry :dedicated)
           :workspace (plist-get entry :workspace)
           :rect (copy-sequence (plist-get entry :rect))
           :saved (copy-sequence (plist-get entry :saved))
           :state (plist-get entry :state)
           :tabs (mapcar #'copy-cfwm--tab live-tabs)
           :active-tab (cfwm-undo--active-tab-id
                        (plist-get entry :active-tab) live-tabs))))
    (setf (cfwm--window-title reopened)
          (cfwm--tab-title (cfwm--window-active reopened)))
    (puthash id reopened (cfwm--controller-windows controller))
    (setf (cfwm--controller-stack controller)
          (cons id (cfwm--controller-stack controller))
          (cfwm--controller-history controller)
          (cons id (cfwm--controller-history controller))
          (cfwm--window-frame reopened)
          (cfwm-present-open presenter reopened controller))
    (cfwm-present-setup-buffer (cfwm--window-buffer reopened) controller id)))

(defun cfwm-undo--restore-order (controller snapshot)
  "Restore stack and history order on CONTROLLER from SNAPSHOT."
  (let ((live-set (cfwm--controller-windows controller)))
    (when-let* ((saved-stack (plist-get snapshot :stack)))
      (setf (cfwm--controller-stack controller)
            (cl-remove-if-not (lambda (wid) (gethash wid live-set))
                              (copy-sequence saved-stack))))
    (when-let* ((saved-hist (plist-get snapshot :history)))
      (setf (cfwm--controller-history controller)
            (cl-remove-if-not (lambda (wid) (gethash wid live-set))
                              (copy-sequence saved-hist))))))

(defun cfwm-undo--select-focus (controller snapshot)
  "Restore focused pane on CONTROLLER from SNAPSHOT after retiling."
  (let* ((f (plist-get snapshot :focused))
         (fw (and f (cfwm--window-record controller f)))
         (focus-id (or (and fw
                            (eq (cfwm--window-workspace fw)
                                (cfwm--controller-active controller))
                            (not (eq (cfwm--window-state fw) 'minimized))
                            f)
                       (cfwm--focused controller))))
    (when focus-id
      (childframe-wm-focus controller focus-id))))

(defun cfwm-undo--apply (controller snapshot)
  "Restore CONTROLLER atomically to SNAPSHOT without pushing history."
  (let* ((cfwm--suppress-undo t)
         (known (plist-get snapshot :ids))
         (presenter (cfwm--controller-presenter controller)))
    (cfwm--clear-home-state controller)
    (when-let* ((ws (plist-get snapshot :workspaces)))
      (setf (cfwm--controller-workspaces controller) (copy-sequence ws)))
    (when-let* ((style (plist-get snapshot :tile-style)))
      (setq childframe-wm-tile-style style))
    (dolist (window (cfwm--controller-window-list controller))
      (unless (memq (cfwm--window-id window) known)
        (ignore-errors (childframe-wm-close controller (cfwm--window-id window)))))
    (dolist (entry (plist-get snapshot :windows))
      (let* ((window (cfwm--window-record controller (plist-get entry :id)))
             (live-tabs (cl-remove-if-not
                         (lambda (tab) (buffer-live-p (cfwm--tab-buffer tab)))
                         (plist-get entry :tabs))))
        (cond
         (window (cfwm-undo--restore-existing presenter window entry live-tabs))
         (live-tabs (cfwm-undo--reopen-window controller presenter entry live-tabs)))))
    (cfwm-undo--restore-order controller snapshot)
    (setf (cfwm--controller-layout controller) (plist-get snapshot :layout)
          (cfwm--controller-active controller) (plist-get snapshot :active)
          (cfwm--controller-workspace-trees controller)
          (cfwm-undo--copy-hash-table (plist-get snapshot :workspace-trees))
          (cfwm--controller-workspace-solo controller)
          (if (hash-table-p (plist-get snapshot :workspace-solo))
              (cfwm-undo--copy-hash-table (plist-get snapshot :workspace-solo))
            (make-hash-table :test #'eq)))
    (let* ((ids (mapcar #'cfwm--window-id (cfwm--layout-windows controller)))
           (kept (cfwm-tree--keep (plist-get snapshot :tree) ids)))
      (setf (cfwm--controller-tree controller) kept
            (cfwm--controller-tree-locked controller)
            (and kept (plist-get snapshot :tree-locked))))
    (cfwm--sync-workspace-visibility controller)
    (dolist (window (cfwm--controller-window-list controller))
      (cfwm--sync-frame-z-group controller window)
      (ignore-errors (cfwm--tab-show window controller))
      (when (and (cfwm--window-floating-p controller window)
                 (cfwm--window-frame window))
        (cfwm-present-move presenter (cfwm--window-frame window)
                           (cfwm--window-rect window))))
    (cfwm-present-refresh-dock)
    (childframe-wm-retile controller)
    (cfwm-undo--select-focus controller snapshot)
    (cfwm-present-refresh-dock)))

(defun childframe-wm-undo (&optional controller)
  "Put CONTROLLER's layout back the way it was before the last change."
  (interactive)
  (let* ((controller (or controller (cfwm--active-controller)))
         (stack (cfwm--controller-undo-stack controller)))
    (if (null stack)
        (user-error "Nothing to undo")
      (let ((snapshot (car stack)))
        (setf (cfwm--controller-redo-stack controller)
              (cfwm-undo--push-stack (cfwm-undo--capture controller)
                                     (cfwm--controller-redo-stack controller))
              (cfwm--controller-undo-stack controller) (cdr stack))
        (cfwm-undo--apply controller snapshot)
        (message "Layout undone")))))

(defun childframe-wm-redo (&optional controller)
  "Reapply the last layout change undone on CONTROLLER."
  (interactive)
  (let* ((controller (or controller (cfwm--active-controller)))
         (stack (cfwm--controller-redo-stack controller)))
    (if (null stack)
        (user-error "Nothing to redo")
      (let ((snapshot (car stack)))
        (setf (cfwm--controller-undo-stack controller)
              (cfwm-undo--push-stack (cfwm-undo--capture controller)
                                     (cfwm--controller-undo-stack controller))
              (cfwm--controller-redo-stack controller) (cdr stack))
        (cfwm-undo--apply controller snapshot)
        (message "Layout redone")))))

(provide 'childframe-wm-undo)
;;; childframe-wm-undo.el ends here
