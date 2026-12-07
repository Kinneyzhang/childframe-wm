;;; childframe-wm-record.el --- Core records, structs and frame helpers -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: core data records (`cfwm--tab', `cfwm--window', `cfwm--controller'),
;; validation, pure queries, and low-level frame geometry helpers shared across
;; all modules.  Depends only on `cl-lib' and runs cleanly in batch.

;;; Code:

(require 'cl-lib)

(defgroup childframe-wm nil
  "Tiled and floating windows in child frames."
  :group 'frames
  :prefix "childframe-wm-")

(define-error 'childframe-wm-error "childframe-wm error")

(defconst cfwm--close-policies '(bury kill stop))
(defconst cfwm--default-rect '(60 80 640 400))
(defconst cfwm--default-title "window")

;;;; Shared session state

(defvar cfwm--controllers nil
  "Live controllers created in this session.")

(defvar cfwm--suppress-undo nil
  "Non-nil while internal restore or undo operations skip recording undo.")

(defvar cfwm-home-state nil
  "Parked home state: (FRAME CONTROLLER IDS TREE LOCK FOCUSED WORKSPACE).")

(defvar-local cfwm--pane-controller nil
  "Controller owning the pane showing this buffer, if any.")

(defvar-local cfwm--pane-id nil
  "Window id of the pane showing this buffer in `cfwm--pane-controller'.")

;;;; Frame primitives

(defun cfwm--live-frame-p (frame)
  "Return non-nil when FRAME is a live frame.
Guards `frame-live-p' with `ignore-errors' because a frame deleted earlier in
the same command can otherwise signal on some ports."
  (and (framep frame) (ignore-errors (frame-live-p frame)) t))

(defun cfwm--live-window (frame)
  "Return a live leaf window of FRAME, or nil when FRAME is not live."
  (when (cfwm--live-frame-p frame)
    (let ((root (frame-root-window frame)))
      (if (window-live-p root)
          root
        (let ((sel (frame-selected-window frame)))
          (and (window-live-p sel) sel))))))

(defun cfwm--top-frame (&optional frame)
  "Return the top-level ancestor frame of FRAME (default `selected-frame')."
  (let ((cur (or frame (selected-frame))))
    (while (and (cfwm--live-frame-p cur) (frame-parent cur))
      (setq cur (frame-parent cur)))
    (if (cfwm--live-frame-p cur)
        cur
      (or (cl-find-if (lambda (f) (null (frame-parent f))) (frame-list))
          (selected-frame)))))

(defun cfwm--apply-frame-rect (frame rect)
  "Move and size FRAME pixelwise so its outer geometry matches RECT (X Y W H)."
  (when (cfwm--live-frame-p frame)
    (let* ((frame-resize-pixelwise t)
           (x (nth 0 rect))
           (y (nth 1 rect))
           (w (nth 2 rect))
           (h (nth 3 rect))
           (extra-w (max 0 (- (frame-pixel-width frame) (frame-text-width frame))))
           (extra-h (max 0 (- (frame-pixel-height frame) (frame-text-height frame))))
           (tw (max 1 (- w extra-w)))
           (th (max 1 (- h extra-h))))
      (unless (and (equal (frame-position frame) (cons x y))
                   (= (frame-pixel-width frame) w)
                   (= (frame-pixel-height frame) h))
        (modify-frame-parameters
         frame
         (list (cons 'left x)
               (cons 'top y)
               (cons 'width (cons 'text-pixels tw))
               (cons 'height (cons 'text-pixels th))))
        ;; Second pass when first-time chrome metrics shift after resizing.
        (unless (and (equal (frame-position frame) (cons x y))
                     (= (frame-pixel-width frame) w)
                     (= (frame-pixel-height frame) h))
          (let ((ew (max 0 (- (frame-pixel-width frame) (frame-text-width frame))))
                (eh (max 0 (- (frame-pixel-height frame) (frame-text-height frame)))))
            (set-frame-position frame x y)
            (set-frame-size frame (max 1 (- w ew)) (max 1 (- h eh)) t)))))))

;;;; Structs

(cl-defstruct (cfwm--tab (:constructor cfwm--tab-create))
  "One tab inside a pane: a buffer and its saved view position."
  id title buffer point mark window-start)

(cl-defstruct (cfwm--window (:constructor cfwm--window-create))
  "Managed window record owned by a controller."
  id title host keys close dismiss dedicated workspace intent rect saved state
  frame timer fit order tabs active-tab popup floating)

(cl-defstruct (cfwm--controller (:constructor cfwm--controller-create))
  "Window manager controller owning workspaces, panes, trees and focus order."
  name workspaces active presenter windows stack history parent layout serial
  tree tree-locked workspace-trees workspace-solo undo-stack)

;;;; Pure controller and window queries

(defun cfwm--window-record (controller id)
  "Return CONTROLLER's internal window record for ID, or nil."
  (and (cfwm--controller-p controller)
       (gethash id (cfwm--controller-windows controller))))

(defun cfwm--controller-window-list (controller)
  "Return CONTROLLER's window records in stacking order (newest first)."
  (delq nil (mapcar (lambda (id) (gethash id (cfwm--controller-windows controller)))
                    (cfwm--controller-stack controller))))

(defun cfwm--stable-windows (controller)
  "Return CONTROLLER's window records in stable creation order."
  (sort (copy-sequence (cfwm--controller-window-list controller))
        (lambda (a b) (< (cfwm--window-order a) (cfwm--window-order b)))))

(defun cfwm--window-float-flag-p (window)
  "Return non-nil when WINDOW is individually floated or a transient popup."
  (and window
       (or (cfwm--window-floating window)
           (cfwm--window-popup window))
       t))

(defun cfwm--window-floating-p (controller window)
  "Return non-nil when WINDOW floats freely rather than joining the tiled tree."
  (or (eq (cfwm--controller-layout controller) 'floating)
      (cfwm--window-float-flag-p window)))

(defun cfwm--visible-windows (controller)
  "Return non-minimized windows in CONTROLLER's active workspace in stable order."
  (let ((active (cfwm--controller-active controller)))
    (seq-filter (lambda (window)
                  (and (not (eq (cfwm--window-state window) 'minimized))
                       (eq (cfwm--window-workspace window) active)))
                (cfwm--stable-windows controller))))

(defun cfwm--layout-windows (controller)
  "Return visible windows participating in CONTROLLER's tiled split tree."
  (seq-filter (lambda (window) (not (cfwm--window-float-flag-p window)))
              (cfwm--visible-windows controller)))

(defun cfwm--floating-windows (controller)
  "Return visible windows floating above the tiled layer in active workspace."
  (seq-filter #'cfwm--window-float-flag-p
              (cfwm--visible-windows controller)))

(defun cfwm--next-live-window (controller)
  "Return the newest visible window id in CONTROLLER's active workspace, or nil."
  (let ((active (cfwm--controller-active controller)))
    (cl-find-if (lambda (id)
                  (let ((window (gethash id (cfwm--controller-windows controller))))
                    (and window
                         (not (eq (cfwm--window-state window) 'minimized))
                         (eq (cfwm--window-workspace window) active))))
                (cfwm--controller-stack controller))))

(defun cfwm--focused (controller)
  "Return the newest visible window id of CONTROLLER, or nil."
  (cfwm--next-live-window controller))

(defun cfwm--home-active-p (controller)
  "Return non-nil when `childframe-wm-home' parked panes for CONTROLLER."
  (and (consp cfwm-home-state)
       (eq (nth 1 cfwm-home-state) controller)
       (cfwm--live-frame-p (nth 0 cfwm-home-state))
       (eq (cfwm--controller-active controller) (nth 6 cfwm-home-state))))

;;;; Window and tab record operations

(cl-defun cfwm--make-window (id spaces active order
                                &key title buffer intent close dismiss
                                dedicated workspace (keys t) fit floating)
  "Validate arguments for window ID and return its new `cfwm--window' record.
SPACES and ACTIVE belong to the owning controller."
  (unless (symbolp id)
    (signal 'childframe-wm-error (list "window id must be a symbol" id)))
  (unless (buffer-live-p buffer)
    (signal 'childframe-wm-error (list "buffer is not live" buffer)))
  (let ((policy (or close 'bury))
        (space (or workspace active))
        (label (or (and title (format "%s" title)) (buffer-name buffer))))
    (unless (memq policy cfwm--close-policies)
      (signal 'childframe-wm-error
              (list "close policy must be bury, kill or stop" close)))
    (when (and dismiss (not (eq dismiss t)) (not (numberp dismiss)))
      (signal 'childframe-wm-error
              (list "dismiss must be nil, t or seconds" dismiss)))
    (unless (memq space spaces)
      (signal 'childframe-wm-error (list "unknown workspace" space)))
    (cfwm--window-create
     :id id
     :order order
     :title label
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
     :tabs (list (cfwm--tab-create :id 't1 :title label :buffer buffer))
     :active-tab 't1)))

(defun cfwm--window-tab (window &optional id)
  "Return WINDOW's tab ID, or its active tab when ID is nil."
  (let ((id (or id (cfwm--window-active-tab window))))
    (cl-find id (cfwm--window-tabs window) :key #'cfwm--tab-id)))

(defun cfwm--window-active (window)
  "Return the active tab record of WINDOW."
  (cfwm--window-tab window))

(defun cfwm--window-buffer (window)
  "Return the buffer WINDOW is currently displaying."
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
  "Add a tab showing BUFFER to WINDOW, make it active, and return it."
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
  "Select tab ID on WINDOW.  Return the tab record, or nil when unknown."
  (let ((tab (cfwm--window-tab window id)))
    (when tab
      (setf (cfwm--window-active-tab window) id
            (cfwm--window-title window) (cfwm--tab-title tab))
      tab)))

(defun cfwm--tab-remove (window id)
  "Remove tab ID from WINDOW when another tab remains, returning the active tab."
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
  "Validate geometry INTENT and return a pixel rectangle (X Y W H)."
  (pcase intent
    (`(rect ,x ,y ,w ,h)
     (unless (cl-every #'integerp (list x y w h))
       (signal 'childframe-wm-error (list "rect values must be integers" intent)))
     (unless (and (> w 0) (> h 0))
       (signal 'childframe-wm-error
               (list "rect width and height must be positive" intent)))
     (list x y w h))
    ('nil (copy-sequence cfwm--default-rect))
    (_ (signal 'childframe-wm-error (list "unsupported intent" intent)))))

(defun cfwm--public-window (window &optional active)
  "Return a detached public state plist for WINDOW.
ACTIVE is the controller's active workspace."
  (list :id (cfwm--window-id window)
        :title (cfwm--window-title window)
        :workspace (cfwm--window-workspace window)
        :rect (copy-sequence (cfwm--window-rect window))
        :maximized (and (cfwm--window-saved window) t)
        :floating (cfwm--window-float-flag-p window)
        :visible (and (eq (cfwm--window-state window) 'normal)
                      (or (null active)
                          (eq (cfwm--window-workspace window) active)))
        :state (cfwm--window-state window)
        :close (cfwm--window-close window)
        :dismiss (cfwm--window-dismiss window)
        :dedicated (cfwm--window-dedicated window)
        :keys (cfwm--window-keys window)
        :fit (cfwm--window-fit window)
        :buffer (cfwm--window-buffer window)
        :active-tab (cfwm--window-active-tab window)
        :tabs (mapcar (lambda (tab)
                        (list :id (cfwm--tab-id tab)
                              :title (cfwm--tab-title tab)
                              :buffer (cfwm--tab-buffer tab)))
                      (cfwm--window-tabs window))))

(provide 'childframe-wm-record)
;;; childframe-wm-record.el ends here
