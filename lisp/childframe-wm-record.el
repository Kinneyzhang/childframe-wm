;;; childframe-wm-record.el --- Window records and their validation -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: one record per window.  Everything is validated here so that a
;; presenter can assume well-formed input.  This module knows nothing about
;; frames, so it loads and tests in batch.

;;; Code:

(require 'cl-lib)

(define-error 'childframe-wm-error "childframe-wm error")

(defconst cfwm--close-policies '(bury kill stop))
(defconst cfwm--default-rect '(60 80 640 400))
(defconst cfwm--default-title "window")

(defun cfwm--live-frame-p (frame)
  "Return non-nil when FRAME is a frame that still exists.
`frame-live-p' is not that question on this port: a frame deleted earlier in
the same command can still be handed to it, and it signals instead of answering.
Every frame a command did not create itself goes through here."
  (and (framep frame) (ignore-errors (frame-live-p frame)) t))

(defun cfwm--live-window (frame)
  "Return a live leaf window of FRAME, or nil when FRAME is not live.
If FRAME temporarily holds an internal split tree, its root window is an
internal combination window rather than a live window; fall back to the
selected window so callers never signal `window-live-p'."
  (when (cfwm--live-frame-p frame)
    (let ((root (frame-root-window frame)))
      (if (window-live-p root)
          root
        (let ((sel (frame-selected-window frame)))
          (and (window-live-p sel) sel))))))

(cl-defstruct (cfwm--tab (:constructor cfwm--tab-create))
  "One tab inside a pane: a buffer and where the reading was left."
  id title buffer point mark window-start)

(cl-defstruct (cfwm--window (:constructor cfwm--window-create))
  id title host keys close dismiss dedicated workspace intent rect saved state frame timer fit order
  tabs active-tab popup floating)

(cl-defun cfwm--make-window (id spaces active order &key title buffer intent close dismiss dedicated workspace (keys t) fit floating)
  "Validate the arguments for window ID and return its record.
SPACES and ACTIVE come from the controller; a window may only join a workspace
the controller already owns.  A window shows BUFFER, or an ETAF VIEW mounted
in a hidden buffer this record creates."
  (unless (symbolp id)
    (signal 'childframe-wm-error (list "window id must be a symbol" id)))
  (unless (buffer-live-p buffer)
    (signal 'childframe-wm-error (list "buffer is not live" buffer)))
  (let ((policy (or close 'bury))
        (space (or workspace active))
        (buffer (or buffer
                    (generate-new-buffer (format " *cfwm-%s*" id)))))
    (unless (memq policy cfwm--close-policies)
      (signal 'childframe-wm-error
              (list "close policy must be bury, kill or stop" close)))
    (when (and dismiss (not (eq dismiss t)) (not (numberp dismiss)))
      (signal 'childframe-wm-error (list "dismiss must be nil, t or seconds" dismiss)))
    (unless (memq space spaces)
      (signal 'childframe-wm-error (list "unknown workspace" space)))
    (cfwm--window-create
     :id id
     :order order
     :title (or (and title (format "%s" title)) (buffer-name buffer))
     :host (list :buffer buffer)
     :keys (and keys t)
     :fit (and fit t)
     :close policy
     :dismiss dismiss
     :dedicated (and dedicated t)
     :workspace space
     :intent intent
     :rect (cfwm--resolve-intent intent)
     :state 'normal
     :floating (and floating t)
     :tabs (list (cfwm--tab-create :id 't1
                                   :title (or (and title (format "%s" title))
                                              (buffer-name buffer))
                                   :buffer buffer))
     :active-tab 't1)))

(defun cfwm--window-tab (window &optional id)
  "Return WINDOW's tab ID, or its active tab when ID is nil."
  (let ((id (or id (cfwm--window-active-tab window))))
    (cl-find id (cfwm--window-tabs window) :key #'cfwm--tab-id)))

(defun cfwm--window-active (window)
  "Return the tab WINDOW is showing."
  (cfwm--window-tab window))

(defun cfwm--window-buffer (window)
  "Return the buffer WINDOW is currently showing."
  (let ((tab (cfwm--window-active window)))
    (or (and tab (cfwm--tab-buffer tab))
        (plist-get (cfwm--window-host window) :buffer))))

(defun cfwm--fresh-tab-id (window)
  "Return a tab id not currently used by any tab of WINDOW."
  (let ((tabs (cfwm--window-tabs window))
        (n 1)
        (id 't1))
    (while (cl-find id tabs :key #'cfwm--tab-id)
      (setq n (1+ n)
            id (intern (format "t%d" n))))
    id))

(defun cfwm--tab-add (window buffer &optional title)
  "Add a tab showing BUFFER to WINDOW and make it the active one.
Returns the new tab.  The id counts from the tabs already there, so a pane that
loses a tab and gains one does not reuse an id that a pending event still
names."
  (let* ((tabs (cfwm--window-tabs window))
         (id (cfwm--fresh-tab-id window))
         (tab (cfwm--tab-create
               :id id
               :title (or (and title (format "%s" title)) (buffer-name buffer))
               :buffer buffer)))
    (setf (cfwm--window-tabs window) (append tabs (list tab))
          (cfwm--window-active-tab window) id
          (cfwm--window-title window) (cfwm--tab-title tab))
    tab))

(defun cfwm--tab-select (window id)
  "Make tab ID the one WINDOW shows.  Returns the tab, or nil."
  (let ((tab (cfwm--window-tab window id)))
    (when tab
      (setf (cfwm--window-active-tab window) id
            (cfwm--window-title window) (cfwm--tab-title tab))
      tab)))

(defun cfwm--tab-remove (window id)
  "Remove tab ID from WINDOW.  Returns the tab that is shown afterwards, or nil.
The last tab cannot be removed: a pane with no tab has nothing to show, so the
caller closes the pane instead."
  (let ((tabs (cfwm--window-tabs window)))
    (when (cdr tabs)
      (let* ((remaining (cl-remove id tabs :key #'cfwm--tab-id))
             (active (cfwm--window-active-tab window)))
        (setf (cfwm--window-tabs window) remaining)
        (when (eq active id)
          (let ((next (car remaining)))
            (setf (cfwm--window-active-tab window) (cfwm--tab-id next)
                  (cfwm--window-title window) (cfwm--tab-title next))))
        (cfwm--window-active window)))))

(defun cfwm--resolve-intent (intent)
  "Return a pixel rectangle for INTENT, or the default rectangle."
  (pcase intent
    (`(rect ,x ,y ,w ,h)
     (unless (cl-every #'integerp (list x y w h))
       (signal 'childframe-wm-error (list "rect values must be integers" intent)))
     (unless (and (> w 0) (> h 0))
       (signal 'childframe-wm-error (list "rect width and height must be positive" intent)))
     (list x y w h))
    ('nil (copy-sequence cfwm--default-rect))
    (_ (signal 'childframe-wm-error (list "unsupported intent" intent)))))

(defun cfwm--public-window (window &optional active)
  "Return detached public state for WINDOW.
ACTIVE is the controller's workspace; the window is visible only when it is not
minimized and sits in that workspace."
  (list :id (cfwm--window-id window)
        :title (cfwm--window-title window)
        :workspace (cfwm--window-workspace window)
        :rect (copy-sequence (cfwm--window-rect window))
        :maximized (and (cfwm--window-saved window) t)
        :floating (and (or (cfwm--window-floating window)
                           (cfwm--window-popup window))
                       t)
        :visible (and (eq (cfwm--window-state window) 'normal)
                      (or (null active) (eq (cfwm--window-workspace window) active)))
        :state (cfwm--window-state window)
        :close (cfwm--window-close window)
        :dismiss (cfwm--window-dismiss window)
        :dedicated (cfwm--window-dedicated window)
        :keys (cfwm--window-keys window)
        :fit (cfwm--window-fit window)
        ;; what the pane shows now, which is the active tab's buffer rather
        ;; than the one it was opened with
        :buffer (cfwm--window-buffer window)
        :active-tab (cfwm--window-active-tab window)
        :tabs (mapcar (lambda (tab)
                        (list :id (cfwm--tab-id tab)
                              :title (cfwm--tab-title tab)
                              :buffer (cfwm--tab-buffer tab)))
                      (cfwm--window-tabs window))))

(provide 'childframe-wm-record)
;;; childframe-wm-record.el ends here
