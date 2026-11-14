;;; childframe-wm-record.el --- Window records and their validation -*- lexical-binding: t; -*-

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

(cl-defstruct (cfwm--window (:constructor cfwm--window-create))
  id title host keys close dismiss dedicated workspace intent rect saved state frame timer fit order)

(cl-defun cfwm--make-window (id spaces active order &key title buffer view intent close dismiss dedicated workspace (keys t) fit)
  "Validate the arguments for window ID and return its record.
SPACES and ACTIVE come from the controller; a window may only join a workspace
the controller already owns.  A window shows BUFFER, or an ETAF VIEW mounted
in a hidden buffer this record creates."
  (unless (symbolp id)
    (signal 'childframe-wm-error (list "window id must be a symbol" id)))
  (unless (or (buffer-live-p buffer) view)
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
     :host (if view (list :view view :buffer buffer) (list :buffer buffer))
     :keys (and keys t)
     :fit (and fit t)
     :close policy
     :dismiss dismiss
     :dedicated (and dedicated t)
     :workspace space
     :intent intent
     :rect (cfwm--resolve-intent intent)
     :state 'normal)))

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
        :visible (and (eq (cfwm--window-state window) 'normal)
                      (or (null active) (eq (cfwm--window-workspace window) active)))
        :state (cfwm--window-state window)
        :close (cfwm--window-close window)
        :dismiss (cfwm--window-dismiss window)
        :dedicated (cfwm--window-dedicated window)
        :keys (cfwm--window-keys window)
        :fit (cfwm--window-fit window)))

(provide 'childframe-wm-record)
;;; childframe-wm-record.el ends here
