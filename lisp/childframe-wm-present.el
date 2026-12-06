;;; childframe-wm-present.el --- Presenters: real child frames or a recorder -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the controller talks to a presenter through the verbs open, close,
;; hide, show, move, resize and raise, and receives two reports, geometry-changed and
;; activate.  `frames' draws a real child frame; `null' records the verbs so
;; that the model can be tested in batch.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-title)

(declare-function childframe-wm-surface-open "childframe-wm-surface" (window controller))
(declare-function childframe-wm-surface-hide "childframe-wm-surface" (frame))
(declare-function childframe-wm-surface-show "childframe-wm-surface" (frame))
(declare-function childframe-wm-surface-raise "childframe-wm-surface" (frame))
(declare-function childframe-wm-surface-move "childframe-wm-surface" (frame rect))
(declare-function childframe-wm-surface-resize "childframe-wm-surface" (frame rect))
(declare-function childframe-wm-surface-close "childframe-wm-surface" (frame))

(defun cfwm-present-resolve (presenter)
  "Return the presenter implementation for PRESENTER.
PRESENTER is `frames', `null', or an object returned by
`cfwm-present-null'.  Signals `childframe-wm-error' for anything else."
  (cond
   ((consp presenter) presenter)
   ((eq presenter 'null) (cfwm-present-null))
   ((eq presenter 'frames) 'frames)
   ((null presenter)
    (signal 'childframe-wm-error (list "a presenter is required" nil)))
   (t (signal 'childframe-wm-error (list "unknown presenter" presenter)))))

;;;; Null presenter

(defun cfwm-present-null ()
  "Return a presenter that records calls instead of drawing a frame."
  (list :kind 'null :log (list nil)))

(defun cfwm--null-record (presenter verb window)
  "Record VERB on WINDOW in the null PRESENTER."
  (let ((cell (plist-get presenter :log)))
    (setcar cell (cons (list verb (plist-get window :id)) (car cell)))))

;;;; Verbs

(defun cfwm-present-open (presenter window controller)
  "Open WINDOW for CONTROLLER through PRESENTER and return its handle."
  (if (eq presenter 'frames)
      (childframe-wm-surface-open window controller)
    (cfwm--null-record presenter 'open (list :id (cfwm--window-id window)))
    (list :handle (cfwm--window-id window))))

(defun cfwm-present-close (presenter handle)
  "Close HANDLE through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-close handle)
    (cfwm--null-record presenter 'close (list :id (plist-get handle :handle)))))

(defun cfwm-present-raise (presenter handle)
  "Raise HANDLE through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-raise handle)
    (cfwm--null-record presenter 'raise (list :id (plist-get handle :handle)))))

(defun cfwm-present-hide (presenter handle)
  "Hide HANDLE through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-hide handle)
    (cfwm--null-record presenter 'hide (list :id (plist-get handle :handle)))))

(defun cfwm-present-show (presenter handle)
  "Show HANDLE again through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-show handle)
    (cfwm--null-record presenter 'show (list :id (plist-get handle :handle)))))

(defun cfwm-present-move (presenter handle rect)
  "Move HANDLE to RECT through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-move handle rect)
    (cfwm--null-record presenter 'move (list :id (plist-get handle :handle)))))

(defun cfwm-present-resize (presenter handle rect)
  "Resize HANDLE to RECT through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-resize handle rect)
    (cfwm--null-record presenter 'resize (list :id (plist-get handle :handle)))))

(provide 'childframe-wm-present)
;;; childframe-wm-present.el ends here
