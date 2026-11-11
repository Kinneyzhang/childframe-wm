;;; childframe-wm-record.el --- Window records and their validation -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: one record per window.  Everything is validated here so that a
;; presenter can assume well-formed input.  This module knows nothing about
;; frames, so it loads and tests in batch.

;;; Code:

(require 'cl-lib)

(define-error 'childframe-wm-error "childframe-wm error")

(defconst cfw--close-policies '(bury kill stop))
(defconst cfw--default-rect '(60 80 640 400))
(defconst cfw--default-title "window")

(cl-defstruct (cfw--window (:constructor cfw--window-create))
  id title host keys close dismiss dedicated workspace intent rect saved state frame timer fit order)

(cl-defun cfw--make-window (id spaces active order &key title buffer intent close dismiss dedicated workspace (keys t) fit)
  "Validate the arguments for window ID and return its record.
SPACES and ACTIVE come from the controller; a window may only join a workspace
the controller already owns."
  (unless (symbolp id)
    (signal 'childframe-wm-error (list "window id must be a symbol" id)))
  (unless (buffer-live-p buffer)
    (signal 'childframe-wm-error (list "buffer is not live" buffer)))
  (let ((policy (or close 'bury))
        (space (or workspace active)))
    (unless (memq policy cfw--close-policies)
      (signal 'childframe-wm-error
              (list "close policy must be bury, kill or stop" close)))
    (when (and dismiss (not (eq dismiss t)) (not (numberp dismiss)))
      (signal 'childframe-wm-error (list "dismiss must be nil, t or seconds" dismiss)))
    (unless (memq space spaces)
      (signal 'childframe-wm-error (list "unknown workspace" space)))
    (cfw--window-create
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
     :rect (cfw--resolve-intent intent)
     :state 'normal)))

(defun cfw--resolve-intent (intent)
  "Return a pixel rectangle for INTENT, or the default rectangle."
  (pcase intent
    (`(rect ,x ,y ,w ,h)
     (unless (cl-every #'integerp (list x y w h))
       (signal 'childframe-wm-error (list "rect values must be integers" intent)))
     (unless (and (> w 0) (> h 0))
       (signal 'childframe-wm-error (list "rect width and height must be positive" intent)))
     (list x y w h))
    ('nil (copy-sequence cfw--default-rect))
    (_ (signal 'childframe-wm-error (list "unsupported intent" intent)))))

(defun cfw--public-window (window &optional active)
  "Return detached public state for WINDOW.
ACTIVE is the controller's workspace; the window is visible only when it is not
minimized and sits in that workspace."
  (list :id (cfw--window-id window)
        :title (cfw--window-title window)
        :workspace (cfw--window-workspace window)
        :rect (copy-sequence (cfw--window-rect window))
        :maximized (and (cfw--window-saved window) t)
        :visible (and (eq (cfw--window-state window) 'normal)
                      (or (null active) (eq (cfw--window-workspace window) active)))
        :state (cfw--window-state window)
        :close (cfw--window-close window)
        :dismiss (cfw--window-dismiss window)
        :dedicated (cfw--window-dedicated window)
        :keys (cfw--window-keys window)
        :fit (cfw--window-fit window)))

(provide 'childframe-wm-record)
;;; childframe-wm-record.el ends here
