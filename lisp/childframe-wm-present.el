;;; childframe-wm-present.el --- Presenter boundary: frames or null recorder -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the single inversion boundary between the headless window-manager
;; model and its presentation (`frames' for real child frames, `null' for batch
;; testing).  The domain core calls only the verbs and UI notification hooks
;; defined here, keeping the model free of direct GUI dependencies.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)

(declare-function childframe-wm-surface-open "childframe-wm-surface" (window controller))
(declare-function childframe-wm-surface-hide "childframe-wm-surface" (frame))
(declare-function childframe-wm-surface-show "childframe-wm-surface" (frame))
(declare-function childframe-wm-surface-raise "childframe-wm-surface" (frame))
(declare-function childframe-wm-surface-move "childframe-wm-surface" (frame rect))
(declare-function childframe-wm-surface-resize "childframe-wm-surface" (frame rect))
(declare-function childframe-wm-surface-close "childframe-wm-surface" (frame))
(declare-function cfwm-surface--mat-fit "childframe-wm-surface" (parent area))
(declare-function cfwm-surface--title-bar "childframe-wm-surface" (&optional frame))
(declare-function cfwm-surface--pane-buffer-setup "childframe-wm-surface" (buffer controller id))
(declare-function cfwm-surface--release-buffer "childframe-wm-surface" (buffer))
(declare-function childframe-wm-dock-enabled-p "childframe-wm-dock" ())
(declare-function cfwm-dock-sync "childframe-wm-dock" (&optional remount))

(defun cfwm-present-resolve (presenter)
  "Return the presenter implementation for PRESENTER.
PRESENTER is `frames', `null', or a null presenter object.  Signals
`childframe-wm-error' for anything else."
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

(defun cfwm--null-record (presenter verb id)
  "Record VERB on window ID in the null PRESENTER."
  (let ((cell (plist-get presenter :log)))
    (setcar cell (cons (list verb id) (car cell)))))

;;;; Core presenter verbs

(defun cfwm-present-open (presenter window controller)
  "Open WINDOW for CONTROLLER through PRESENTER and return its handle."
  (if (eq presenter 'frames)
      (childframe-wm-surface-open window controller)
    (let ((id (cfwm--window-id window)))
      (cfwm--null-record presenter 'open id)
      (list :handle id))))

(defun cfwm-present-close (presenter handle)
  "Close HANDLE through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-close handle)
    (cfwm--null-record presenter 'close (plist-get handle :handle))))

(defun cfwm-present-raise (presenter handle)
  "Raise HANDLE through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-raise handle)
    (cfwm--null-record presenter 'raise (plist-get handle :handle))))

(defun cfwm-present-hide (presenter handle)
  "Hide HANDLE through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-hide handle)
    (cfwm--null-record presenter 'hide (plist-get handle :handle))))

(defun cfwm-present-show (presenter handle)
  "Show HANDLE again through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-show handle)
    (cfwm--null-record presenter 'show (plist-get handle :handle))))

(defun cfwm-present-move (presenter handle rect)
  "Move HANDLE to RECT through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-move handle rect)
    (cfwm--null-record presenter 'move (plist-get handle :handle))))

(defun cfwm-present-resize (presenter handle rect)
  "Resize HANDLE to RECT through PRESENTER."
  (if (eq presenter 'frames)
      (childframe-wm-surface-resize handle rect)
    (cfwm--null-record presenter 'resize (plist-get handle :handle))))

;;;; Chrome notification hooks

(defun cfwm-present-mat (presenter parent area)
  "Fit or remove the tiled background mat over PARENT's AREA when using frames."
  (when (and (eq presenter 'frames) (fboundp 'cfwm-surface--mat-fit))
    (cfwm-surface--mat-fit parent area)))

(defun cfwm-present-title (frame)
  "Refresh the title strip on live FRAME when the surface layer is loaded."
  (when (and (cfwm--live-frame-p frame) (fboundp 'cfwm-surface--title-bar))
    (cfwm-surface--title-bar frame)))

(defun cfwm-present-setup-buffer (buffer controller id)
  "Enable pane key bindings and ownership metadata on BUFFER."
  (when (and (buffer-live-p buffer) (fboundp 'cfwm-surface--pane-buffer-setup))
    (cfwm-surface--pane-buffer-setup buffer controller id)))

(defun cfwm-present-release-buffer (buffer)
  "Release or rebind pane-local state on BUFFER when the surface layer is loaded."
  (when (and (buffer-live-p buffer) (fboundp 'cfwm-surface--release-buffer))
    (cfwm-surface--release-buffer buffer)))

(defun cfwm-present-refresh-dock ()
  "Sync on-demand taskbar mount state and repaint tab bar and proxied mode line."
  (when (fboundp 'cfwm-dock-sync)
    (cfwm-dock-sync))
  (when (or (not noninteractive)
            (and (fboundp 'childframe-wm-dock-enabled-p)
                 (childframe-wm-dock-enabled-p)))
    (force-mode-line-update t)))

(provide 'childframe-wm-present)
;;; childframe-wm-present.el ends here
