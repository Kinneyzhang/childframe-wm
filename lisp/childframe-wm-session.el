;;; childframe-wm-session.el --- Session persistence and restoration -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: serializes a controller's workspaces, split trees, panes, floating
;; state, and per-tab buffer/point metadata to disk and restores them cleanly,
;; including migration of legacy `tile'/`tree' layouts to `tiled'.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-tree)
(require 'childframe-wm-present)
(require 'childframe-wm-core)

(defcustom childframe-wm-session-file
  (expand-file-name "childframe-wm-session.el" user-emacs-directory)
  "Where `childframe-wm-save-session' writes the open windows.
Set to nil to disable automatic session saving when Emacs exits."
  :type '(choice (file :tag "Session file")
                 (const :tag "Disable auto-save" nil))
  :group 'childframe-wm)

;;;; Serialization

(defun cfwm-session--serialize-tab (tab)
  "Return a serializable plist describing TAB."
  (let ((buffer (cfwm--tab-buffer tab)))
    (list :id (cfwm--tab-id tab)
          :title (cfwm--tab-title tab)
          :point (or (cfwm--tab-point tab)
                     (and (buffer-live-p buffer)
                          (with-current-buffer buffer (point))))
          :window-start (cfwm--tab-window-start tab)
          :file (and (buffer-live-p buffer) (buffer-file-name buffer))
          :buffer (and (buffer-live-p buffer) (buffer-name buffer)))))

(defun cfwm-session--serialize-window (window parked-ids)
  "Return a serializable plist for WINDOW, excluding PARKED-IDS from minimized."
  (cfwm--save-tab-view window)
  (list :title (cfwm--window-title window)
        :workspace (cfwm--window-workspace window)
        :rect (copy-sequence (cfwm--window-rect window))
        :floating (and (cfwm--window-floating window) t)
        :minimized (and (eq (cfwm--window-state window) 'minimized)
                        (not (memq (cfwm--window-id window) parked-ids)))
        :active-tab (cfwm--window-active-tab window)
        :tabs (mapcar #'cfwm-session--serialize-tab (cfwm--window-tabs window))))

(defun cfwm-session--workspace-trees (controller stable-ids home)
  "Return an alist of (WORKSPACE . INDEXED-TREE) for CONTROLLER."
  (let ((active (cfwm--controller-active controller)))
    (delq nil
          (mapcar (lambda (ws)
                    (let* ((pair (if (eq ws active)
                                     (cons (or (and home (nth 3 home))
                                               (cfwm--controller-tree controller))
                                           (if home
                                               (nth 4 home)
                                             (cfwm--controller-tree-locked controller)))
                                   (gethash ws (cfwm--controller-workspace-trees controller))))
                           (tr (car-safe pair)))
                      (when tr
                        (cons ws (cfwm-tree--to-index tr stable-ids)))))
                  (cfwm--controller-workspaces controller)))))

(defun childframe-wm-session (controller)
  "Return a serializable form describing CONTROLLER's windows and layouts."
  (let* ((stable (seq-remove #'cfwm--window-popup (cfwm--stable-windows controller)))
         (stable-ids (mapcar #'cfwm--window-id stable))
         (home (cfwm--controller-home-state controller))
         (parked-ids (and (consp home) (nth 2 home)))
         (focused-id (or (and home (nth 5 home))
                         (cfwm--focused controller)))
         (active-tree (or (and home (nth 3 home))
                          (cfwm--controller-tree controller))))
    (list :version 2
          :active (cfwm--controller-active controller)
          :workspaces (copy-sequence (cfwm--controller-workspaces controller))
          :layout (cfwm--controller-layout controller)
          :tile-style childframe-wm-tile-style
          :tree-locked (if home
                           (nth 4 home)
                         (cfwm--controller-tree-locked controller))
          :focused (and focused-id (cl-position focused-id stable-ids))
          :order stable-ids
          :tree (and active-tree (cfwm-tree--to-index active-tree stable-ids))
          :workspace-trees (cfwm-session--workspace-trees controller stable-ids home)
          :windows (mapcar (lambda (w) (cfwm-session--serialize-window w parked-ids))
                           stable))))

(defun childframe-wm-save-session (&optional controller file)
  "Write CONTROLLER's session to FILE (default `childframe-wm-session-file')."
  (interactive)
  (let ((controller (or controller (cfwm--active-controller)))
        (file (or file childframe-wm-session-file)))
    (unless (and (stringp file) (not (string-empty-p file)))
      (user-error "No session file configured (`childframe-wm-session-file' is nil)"))
    (make-directory (file-name-directory file) t)
    (with-temp-file file
      (insert ";;; -*- lexical-binding: t; -*-\n")
      (insert ";; Written by childframe-wm-save-session.\n")
      (let ((print-length nil) (print-level nil))
        (pp (childframe-wm-session controller) (current-buffer))))
    (when (called-interactively-p 'any)
      (message "Session saved to %s" file))
    file))

;;;; Restoration

(defun cfwm-session--resolve-buffer (tab)
  "Return a live buffer for saved TAB plist from its file or live buffer name."
  (let ((fpath (plist-get tab :file)))
    (or (and (stringp fpath)
             (file-exists-p fpath)
             (ignore-errors (find-file-noselect fpath)))
        (and (stringp (plist-get tab :buffer))
             (get-buffer (plist-get tab :buffer))))))

(defun cfwm-session--restore-window (controller entry)
  "Reopen saved window ENTRY in CONTROLLER and return its new id, or nil."
  (let ((tabs (or (plist-get entry :tabs) (list entry)))
        (opened nil)
        (tab-id-map nil))
    (dolist (tab tabs)
      (when-let* ((buffer (cfwm-session--resolve-buffer tab)))
        (when (buffer-live-p buffer)
          (let ((new-tab
                 (if (null opened)
                     (let ((id (childframe-wm-open
                                controller
                                :buffer buffer
                                :title (plist-get tab :title)
                                :workspace (plist-get entry :workspace)
                                :floating (plist-get entry :floating)
                                :intent (cons 'rect (plist-get entry :rect)))))
                       (setq opened id)
                       (cfwm--window-active (cfwm--window-record controller id)))
                   (childframe-wm-tab-add controller opened buffer
                                          (plist-get tab :title)))))
            (when new-tab
              (when (plist-get tab :id)
                (push (cons (plist-get tab :id) (cfwm--tab-id new-tab)) tab-id-map))
              (when (integerp (plist-get tab :point))
                (setf (cfwm--tab-point new-tab) (plist-get tab :point)))
              (when (integerp (plist-get tab :window-start))
                (setf (cfwm--tab-window-start new-tab) (plist-get tab :window-start))))
            (when (and (integerp (plist-get tab :point)) (buffer-live-p buffer))
              (with-current-buffer buffer
                (goto-char (min (max 1 (plist-get tab :point)) (point-max)))))))))
    (when opened
      (let* ((wanted (plist-get entry :active-tab))
             (mapped (or (cdr (assq wanted tab-id-map)) wanted)))
        (when mapped
          (ignore-errors (childframe-wm-tab-select controller opened mapped))))
      (when (plist-get entry :minimized)
        (childframe-wm-minimize controller opened)))
    opened))

(defun cfwm-session--rebuild-workspaces (controller saved)
  "Rebuild CONTROLLER's workspace list from SAVED session data."
  (let ((spaces nil))
    (dolist (ws (append (plist-get saved :workspaces)
                        (mapcar (lambda (e) (plist-get e :workspace))
                                (plist-get saved :windows))))
      (when (and (symbolp ws) ws (not (memq ws spaces)))
        (setq spaces (append spaces (list ws)))))
    (when spaces
      (setf (cfwm--controller-workspaces controller) spaces
            (cfwm--controller-active controller) (car spaces)))))

(defun cfwm-session--restore-trees (controller saved fresh saved-layout)
  "Translate indexed trees in SAVED to FRESH ids and restore layout and focus."
  (let* ((saved-active (plist-get saved :active))
         (saved-focused (plist-get saved :focused))
         (fallback (let ((tr (plist-get saved :tree)))
                     (and tr fresh (cfwm-tree--from-index tr fresh)))))
    (dolist (pair (plist-get saved :workspace-trees))
      (when (and (symbolp (car pair)) (cdr pair) fresh)
        (when-let* ((translated (cfwm-tree--from-index (cdr pair) fresh)))
          (puthash (car pair) (cons translated t)
                   (cfwm--controller-workspace-trees controller)))))
    (when (and saved-active (memq saved-active (cfwm--controller-workspaces controller)))
      (childframe-wm-switch-workspace controller saved-active))
    (let ((active-tree (or (car-safe (gethash (cfwm--controller-active controller)
                                              (cfwm--controller-workspace-trees controller)))
                           fallback)))
      (when saved-layout
        (setf (cfwm--controller-layout controller) saved-layout))
      (when (and active-tree (eq (cfwm--controller-layout controller) 'tiled))
        (setf (cfwm--controller-tree controller) active-tree
              (cfwm--controller-tree-locked controller)
              (if (plist-member saved :tree-locked)
                  (plist-get saved :tree-locked)
                t)))
      (dolist (window (cfwm--controller-window-list controller))
        (cfwm--sync-frame-z-group controller window))
      (childframe-wm-retile controller))
    (let* ((focus-id (and (integerp saved-focused) (>= saved-focused 0)
                          (nth saved-focused fresh)))
           (fw (and focus-id (cfwm--window-record controller focus-id))))
      (when (and fw (not (eq (cfwm--window-state fw) 'minimized)))
        (childframe-wm-focus controller focus-id)))))

(defun childframe-wm-restore-session (&optional file controller)
  "Reopen the windows saved in FILE into CONTROLLER and return count restored."
  (interactive)
  (let* ((file (or file childframe-wm-session-file))
         (controller (or controller (cfwm--active-controller)))
         (cfwm--suppress-undo t))
    (unless (file-readable-p file)
      (user-error "No saved session file: %s" file))
    (with-temp-buffer
      (insert-file-contents file)
      (goto-char (point-min))
      (let* ((saved (read (current-buffer)))
             (saved-layout (pcase (plist-get saved :layout)
                             ((or 'tiled 'tile 'tree) 'tiled)
                             ('floating 'floating)
                             (_ nil)))
             (saved-style (plist-get saved :tile-style))
             (count 0)
             (created nil))
        (cfwm--clear-home-state controller)
        (dolist (pane (cfwm--controller-window-list controller))
          (childframe-wm-close controller (cfwm--window-id pane)))
        (clrhash (cfwm--controller-workspace-trees controller))
        (clrhash (cfwm--controller-workspace-solo controller))
        (setf (cfwm--controller-tree controller) nil
              (cfwm--controller-tree-locked controller) nil)
        (cfwm-session--rebuild-workspaces controller saved)
        (when (memq saved-style '(master grid columns))
          (setq childframe-wm-tile-style saved-style))
        (when saved-layout
          (setf (cfwm--controller-layout controller) 'floating))
        (dolist (entry (plist-get saved :windows))
          (let ((opened (cfwm-session--restore-window controller entry)))
            (push opened created)
            (when opened (setq count (1+ count)))))
        (cfwm-session--restore-trees controller saved (nreverse created) saved-layout)
        (cfwm-present-refresh-dock)
        count))))

(defun cfwm--save-default-session ()
  "Save the default controller's windows on exit, or clear stale session file."
  (when (and (stringp childframe-wm-session-file)
             (not (string-empty-p childframe-wm-session-file))
             (boundp 'childframe-wm-default-controller)
             childframe-wm-default-controller)
    (let ((panes (seq-remove #'cfwm--window-popup
                             (cfwm--controller-window-list
                              childframe-wm-default-controller))))
      (ignore-errors
        (if panes
            (childframe-wm-save-session childframe-wm-default-controller)
          (when (file-exists-p childframe-wm-session-file)
            (delete-file childframe-wm-session-file)))))))

(provide 'childframe-wm-session)
;;; childframe-wm-session.el ends here
