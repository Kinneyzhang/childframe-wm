;;; childframe-wm-drag.el --- Pointer drag, tab transfer and seam resize -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: pointer interaction on pane chrome (`tab-line'), borders, and the
;; tiled gutter mat — pane drag/drop splitting, floating drag move, tab
;; reorder/transfer/detach, and boundary/gutter resizing with ESC/C-g cancel.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-tree)
(require 'childframe-wm-theme)
(require 'childframe-wm-title)
(require 'childframe-wm-minibuffer)
(require 'childframe-wm-present)
(require 'childframe-wm-core)
(require 'childframe-wm-undo)

(defvar cfwm-surface--pane-mode)
(defvar childframe-wm-mode)

(defconst cfwm-drag--preview-buffer-name " *cfwm-drop-preview*"
  "Empty buffer shown inside the translucent drop preview frame.")

(defconst cfwm-drag--poll-interval 0.05
  "Seconds between pointer samples while a pane drag runs.")

(defconst cfwm-drag--timeout 60
  "Maximum duration in seconds of a pointer loop before auto-release.")

(defconst cfwm-drag--edge-zone 6
  "Pixel margin from a pane edge recognized as a resize border.")

(defvar cfwm-drag--active nil
  "Non-nil while a pointer drag or resize loop is running.")

(defvar cfwm-drag--preview nil
  "Reused translucent frame showing the drop target half, or nil.")

(defvar cfwm-drag--preview-rect nil
  "Last pixel rectangle applied to `cfwm-drag--preview'.")

(defvar cfwm-drag--shown nil
  "Last (SIDE LABEL) painted inside `cfwm-drag--preview'.")

(defvar cfwm-drag--hover nil
  "Last (CONTROLLER ID WINDOW SIDE) hovered during a pane drag.")

(defvar cfwm-drag--touch 0
  "Timestamp of the last preview refresh, checked by keepalive expiry.")

(defvar cfwm-drag--keepalive nil
  "Periodic timer removing an orphaned preview frame if a drag aborts.")

(defvar cfwm-drag--consumed-mouse-2 nil
  "Non-nil when `down-mouse-2' closed a tab so `mouse-2' is ignored.")

(defvar cfwm-drag--trace nil
  "Recent resize trace samples, newest first.")

;;;; Event loop and shared target helpers

(defun cfwm-drag--event-frame (target)
  "Resolve event posn TARGET (window or frame) to its live frame, or nil."
  (cond ((window-live-p target) (window-frame target))
        ((cfwm--live-frame-p target) target)))

(defun cfwm-drag--event-window (target)
  "Resolve event posn TARGET (window or frame) to a live leaf window, or nil."
  (cond ((window-live-p target) target)
        ((cfwm--live-frame-p target) (cfwm--live-window target))))

(declare-function cfwm-dock--pane-menu "childframe-wm-dock" (event controller id &optional tab-id))

(defvar cfwm-drag--consumed-mouse-3 nil
  "Non-nil when `down-mouse-3' opened a pane menu so `mouse-3' is ignored.")

(defun cfwm-drag--bind-chrome-mouse (map &optional include-margins)
  "Install pane chrome and border mouse bindings onto keymap MAP.
When INCLUDE-MARGINS is non-nil, also bind left/right window margins."
  (define-key map [tab-line down-mouse-1] #'cfwm-drag--press)
  (define-key map [tab-line down-mouse-2] #'cfwm-drag--press)
  (define-key map [tab-line down-mouse-3] #'cfwm-drag--context-menu)
  (define-key map [tab-line mouse-1] #'cfwm-drag--tab-line-up)
  (define-key map [tab-line mouse-2] #'cfwm-drag--mouse-2-up)
  (define-key map [tab-line mouse-3] #'cfwm-drag--mouse-3-up)
  (dolist (area (append '(left-fringe right-fringe
                          left-edge right-edge top-edge bottom-edge
                          top-left-corner top-right-corner
                          bottom-left-corner bottom-right-corner)
                        (when include-margins '(left-margin right-margin))))
    (define-key map (vector area 'down-mouse-1) #'cfwm-drag--press))
  map)

(defun cfwm-drag--stop-event-p (event)
  "Return `cancel' or `release' when EVENT ends a pointer loop, else nil."
  (cond
   ((memq event '(27 7 escape)) 'cancel)
   ((and (consp event)
         (or (memq (car event) '(mouse-1 drag-mouse-1 mouse-2 mouse-3))
             (memq (event-basic-type event) '(mouse-1 mouse-2 mouse-3))))
    'release)
   (t nil)))

(defun cfwm-drag--read-event (&optional timeout)
  "Read one event during a drag, supporting TTY `xterm-mouse-mode'."
  (if (or noninteractive (display-graphic-p)
          (not (bound-and-true-p xterm-mouse-mode)))
      (read-event nil nil timeout)
    (cond
     ((null timeout) (read-key nil t))
     ((<= timeout 0) (when (input-pending-p) (read-key nil t)))
     (t (with-timeout (timeout nil) (read-key nil t))))))

(defun cfwm-drag--wait-step (interval)
  "Wait up to INTERVAL seconds for input; return `release', `cancel' or nil."
  (let ((stop nil)
        (drained 0)
        (event (cfwm-drag--read-event interval)))
    (when event
      (setq stop (cfwm-drag--stop-event-p event))
      (while (and (not stop) (< drained 20))
        (setq drained (1+ drained))
        (let ((next (cfwm-drag--read-event 0)))
          (if (null next)
              (setq drained 20)
            (setq stop (cfwm-drag--stop-event-p next))))))
    stop))

;;;; Geometry

(defun cfwm-drag--accent (frame)
  "Return the cached palette accent colour for FRAME."
  (plist-get (cfwm-theme-cached-palette frame) :accent))

(defun cfwm-drag--half-of-rect (rect side)
  "Return the SIDE half (`left'/`right'/`top'/`bottom') of pixel RECT."
  (let ((x (nth 0 rect)) (y (nth 1 rect))
        (w (max 1 (nth 2 rect))) (h (max 1 (nth 3 rect))))
    (pcase side
      ('left (list x y (/ w 2) h))
      ('right (list (+ x (/ w 2)) y (- w (/ w 2)) h))
      ('top (list x y w (/ h 2)))
      ('bottom (list x (+ y (/ h 2)) w (- h (/ h 2))))
      (_ (list x y w h)))))

(defun cfwm-drag--half-rect (window side)
  "Return (X Y W H) of the SIDE half of WINDOW's frame in parent pixels."
  (let* ((frame (window-frame window))
         (pos (frame-position frame)))
    (cfwm-drag--half-of-rect
     (list (car pos) (cdr pos)
           (frame-pixel-width frame) (frame-pixel-height frame))
     side)))

(defun cfwm-drag--half-at (window x y)
  "Return which half of WINDOW pixel coordinates (X . Y) lie over."
  (let* ((frame (window-frame window))
         (width (max 1 (frame-pixel-width frame)))
         (height (max 1 (frame-pixel-height frame)))
         (rx (/ (float x) width))
         (ry (/ (float y) height))
         (ax (abs (- rx 0.5)))
         (ay (abs (- ry 0.5))))
    (cond
     ((and (> ax ay) (< rx (/ 1.0 3))) 'left)
     ((and (> ax ay) (> rx (/ 2.0 3))) 'right)
     ((< ry (/ 1.0 3)) 'top)
     ((> ry (/ 2.0 3)) 'bottom)
     ((> ax ay) (if (< rx 0.5) 'left 'right))
     (t (if (< ry 0.5) 'top 'bottom)))))

;;;; Drop preview frame

(defun cfwm-drag--preview-make (parent accent)
  "Create a translucent preview child frame over PARENT tinted ACCENT."
  (let* ((frame-resize-pixelwise t)
         (frame (make-frame (list (cons 'parent-frame parent)
                                  (cons 'cfwm-role 'preview)
                                  (cons 'undecorated t)
                                  (cons 'no-accept-focus t)
                                  (cons 'no-focus-on-map t)
                                  (cons 'skip-taskbar t)
                                  (cons 'tab-bar-lines 0)
                                  (cons 'tab-line-lines 0)
                                  (cons 'drag-with-tab-line nil)
                                  (cons 'drag-internal-border nil)
                                  (cons 'left-fringe 0)
                                  (cons 'right-fringe 0)
                                  (cons 'internal-border-width 2)
                                  (cons 'minibuffer nil)
                                  (cons 'cursor-type nil)
                                  (cons 'background-color accent))))
         (buffer (get-buffer-create cfwm-drag--preview-buffer-name)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t)) (erase-buffer))
      (setq-local mode-line-format nil)
      (setq-local header-line-format nil))
    (set-window-buffer (frame-root-window frame) buffer)
    (when (stringp accent)
      (dolist (face '(default internal-border mode-line mode-line-inactive))
        (ignore-errors (set-face-attribute face frame
                                           :background accent :foreground accent
                                           :box nil)))
      (ignore-errors (set-face-attribute 'header-line frame
                                         :background accent :foreground "black")))
    (set-frame-parameter frame 'alpha 0.38)
    frame))

(defun cfwm-drag--preview-label (frame label)
  "Render LABEL inside FRAME's drop preview buffer in readable ink."
  (let* ((buffer (get-buffer-create cfwm-drag--preview-buffer-name))
         (accent (cfwm-drag--accent (or (frame-parent frame) frame)))
         (ink (cfwm-theme--contrast-ink accent))
         (columns (max 1 (- (window-body-width (or (cfwm--live-window frame)
                                                   (frame-root-window frame)))
                            2))))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (propertize
                 (format " %s " (truncate-string-to-width label columns nil nil "…"))
                 'face (list :foreground ink :weight 'bold)))))))

(defun cfwm-drag--preview-show (window side label)
  "Show the translucent preview over the SIDE half of WINDOW carrying LABEL."
  (let* ((target (window-frame window))
         (parent (or (frame-parent target) target))
         (accent (cfwm-drag--accent parent))
         (stale (not (and (cfwm--live-frame-p cfwm-drag--preview)
                          (eq (frame-parent cfwm-drag--preview) parent))))
         (rect (cfwm-drag--half-rect window side)))
    (when stale
      (cfwm-drag--preview-hide)
      (setq cfwm-drag--preview (cfwm-drag--preview-make parent accent)))
    (unless (equal rect cfwm-drag--preview-rect)
      (let ((frame-resize-pixelwise t))
        (setq cfwm-drag--preview-rect rect)
        (set-frame-position cfwm-drag--preview (nth 0 rect) (nth 1 rect))
        (set-frame-size cfwm-drag--preview (nth 2 rect) (nth 3 rect) t)))
    (unless (equal (list side label) cfwm-drag--shown)
      (setq cfwm-drag--shown (list side label))
      (cfwm-drag--preview-label cfwm-drag--preview label))
    (when stale (raise-frame cfwm-drag--preview))
    (setq cfwm-drag--touch (float-time))
    (unless (timerp cfwm-drag--keepalive)
      (setq cfwm-drag--keepalive
            (run-with-timer 0.5 0.5 #'cfwm-drag--preview-expire)))
    cfwm-drag--preview))

(defun cfwm-drag--preview-expire ()
  "Remove the preview frame when no drag has refreshed it recently."
  (cond
   ((not (cfwm--live-frame-p cfwm-drag--preview))
    (when (timerp cfwm-drag--keepalive)
      (cancel-timer cfwm-drag--keepalive)
      (setq cfwm-drag--keepalive nil)))
   ((and (not cfwm-drag--active)
         (< 1.0 (- (float-time) cfwm-drag--touch)))
    (cfwm-drag--preview-hide))))

(defun cfwm-drag--preview-hide ()
  "Delete the drop preview frame and clear its cached state."
  (when (timerp cfwm-drag--keepalive)
    (cancel-timer cfwm-drag--keepalive)
    (setq cfwm-drag--keepalive nil))
  (when (cfwm--live-frame-p cfwm-drag--preview)
    (let ((frame cfwm-drag--preview))
      (setq cfwm-drag--preview nil)
      (ignore-errors (delete-frame frame t))))
  (setq cfwm-drag--preview nil
        cfwm-drag--preview-rect nil
        cfwm-drag--shown nil))

(defun cfwm-drag--forget ()
  "Clear transient drag state and hide any preview."
  (cfwm-drag--preview-hide)
  (setq cfwm-drag--hover nil
        cfwm-drag--active nil))

;;;; Hit testing

(defun cfwm-drag--pane-frames ()
  "Return live visible pane frames sorted front-to-back by stacking order."
  (let ((frames (seq-filter (lambda (frame)
                              (and (cfwm--live-frame-p frame)
                                   (frame-visible-p frame)
                                   (frame-parameter frame 'cfwm-window-id)))
                            (frame-list))))
    (sort frames
          (lambda (a b)
            (let* ((ca (frame-parameter a 'cfwm-controller))
                   (cb (frame-parameter b 'cfwm-controller))
                   (ia (frame-parameter a 'cfwm-window-id))
                   (ib (frame-parameter b 'cfwm-window-id))
                   (pa (and ca (cl-position ia (cfwm--controller-stack ca))))
                   (pb (and cb (cl-position ib (cfwm--controller-stack cb)))))
              (< (or pa most-positive-fixnum)
                 (or pb most-positive-fixnum)))))))

(defun cfwm-drag--pointer-point (position)
  "Convert `mouse-pixel-position' POSITION into parent-frame pixel (X . Y)."
  (let ((frame (car position)))
    (when (and (framep frame) (cfwm--live-frame-p frame)
               (numberp (cadr position)) (numberp (cddr position)))
      (let ((origin (if (frame-parent frame) (frame-position frame) '(0 . 0))))
        (cons (+ (car origin) (cadr position))
              (+ (cdr origin) (cddr position)))))))

(defun cfwm-drag--pane-at (x y)
  "Return (CONTROLLER ID WINDOW SIDE) for the frontmost pane at parent X Y."
  (cl-loop for frame in (cfwm-drag--pane-frames)
           for pos = (frame-position frame)
           for dx = (- x (car pos))
           for dy = (- y (cdr pos))
           when (and (>= dx 0) (< dx (frame-pixel-width frame))
                     (>= dy 0) (< dy (frame-pixel-height frame)))
           return (when-let* ((window (cfwm--live-window frame)))
                    (list (frame-parameter frame 'cfwm-controller)
                          (frame-parameter frame 'cfwm-window-id)
                          window
                          (cfwm-drag--half-at window dx dy)))))

(defun cfwm-drag--pointer-pane ()
  "Return (CONTROLLER ID WINDOW SIDE) for the pane under the pointer."
  (when-let* ((pt (cfwm-drag--pointer-point (mouse-pixel-position))))
    (cfwm-drag--pane-at (car pt) (cdr pt))))

(defun cfwm-drag--same-pane (a b)
  "Return non-nil when pane ids A and B refer to the same pane."
  (and a b (string= (format "%s" a) (format "%s" b))))

;;;; Pane drag and floating move

(defun cfwm-drag--sample (dragged)
  "Update drop preview for the half currently under the pointer."
  (let ((pane (cfwm-drag--pointer-pane)))
    (if (or (null pane) (cfwm-drag--same-pane (nth 1 pane) dragged))
        (progn (cfwm-drag--preview-hide) (setq cfwm-drag--hover nil))
      (let ((rec (cfwm--window-record (nth 0 pane) dragged)))
        (setq cfwm-drag--hover pane)
        (cfwm-drag--preview-show (nth 2 pane) (nth 3 pane)
                                 (or (and rec (cfwm--window-title rec)) "pane"))))))

(defun cfwm-drag--release (dragged)
  "Drop DRAGGED onto the hovered target pane half."
  (let* ((here (cfwm-drag--pointer-pane))
         (target (if (and here (not (cfwm-drag--same-pane (nth 1 here) dragged)))
                     here
                   cfwm-drag--hover)))
    (when (and target (nth 0 target) (nth 1 target) (nth 3 target)
               (not (cfwm-drag--same-pane (nth 1 target) dragged)))
      (childframe-wm-tree-drop (nth 0 target) dragged (nth 1 target) (nth 3 target)))))

(defun cfwm-drag--loop (dragged)
  "Poll the pointer until DRAGGED is released or cancelled."
  (let ((start (float-time)) (stop nil))
    (cfwm-drag--sample dragged)
    (while (and (not stop) (< (- (float-time) start) cfwm-drag--timeout))
      (setq stop (cfwm-drag--wait-step cfwm-drag--poll-interval))
      (unless stop (cfwm-drag--sample dragged)))
    (or stop 'release)))

(defun cfwm-drag--move-loop (target &optional controller id)
  "Slide floating TARGET's frame with the pointer until released or cancelled."
  (let* ((frame (cfwm-drag--event-frame target))
         (controller (or controller (and frame (frame-parameter frame 'cfwm-controller))))
         (id (or id (and frame (frame-parameter frame 'cfwm-window-id))))
         (record (and controller id (cfwm--window-record controller id)))
         (start-pt (cfwm-drag--pointer-point (mouse-pixel-position)))
         (start-pos (and frame (frame-position frame)))
         (area (and controller (cfwm--usable-area controller)))
         (min-x (if area (nth 0 area) 0))
         (min-y (if area (nth 1 area) 0))
         (max-x (if area (+ min-x (max 0 (- (nth 2 area) 48))) most-positive-fixnum))
         (max-y (if area (+ min-y (max 0 (- (nth 3 area) 28))) most-positive-fixnum))
         (start (float-time)) (undo-pushed nil) (stop nil))
    (when (and (cfwm--live-frame-p frame) start-pos)
      (condition-case nil
          (while (and (not stop) (< (- (float-time) start) cfwm-drag--timeout))
            (setq stop (cfwm-drag--wait-step 0.02))
            (unless (eq stop 'cancel)
              (when-let* ((pt (and start-pt (cfwm-drag--pointer-point
                                             (mouse-pixel-position)))))
                (let ((left (min max-x (max min-x (+ (car start-pos) (- (car pt) (car start-pt))))))
                      (top (min max-y (max min-y (+ (cdr start-pos) (- (cdr pt) (cdr start-pt)))))))
                  (unless (equal (cons left top) (frame-position frame))
                    (unless undo-pushed
                      (setq undo-pushed t)
                      (when controller (cfwm--push-undo controller)))
                    (set-frame-position frame left top)
                    (when (cfwm--window-p record)
                      (setf (cfwm--window-saved record) nil
                            (cfwm--window-rect record)
                            (list left top (frame-pixel-width frame)
                                  (frame-pixel-height frame)))))))))
        (quit (setq stop 'cancel)))
      (when (and (eq stop 'cancel) undo-pushed)
        (if controller
            (ignore-errors (childframe-wm-undo controller))
          (set-frame-position frame (car start-pos) (cdr start-pos)))))
    id))

(defun cfwm-drag-pane (event)
  "Drag the pane whose title EVENT pressed: slide if floating, split if tiled."
  (interactive "e")
  (let* ((frame (cfwm-drag--event-frame (posn-window (event-start event))))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (id (and frame (frame-parameter frame 'cfwm-window-id))))
    (when (and controller id (not cfwm-drag--active))
      (ignore-errors (childframe-wm-focus controller id))
      (setq cfwm-drag--active t)
      (unwind-protect
          (if (cfwm--window-floating-p controller (cfwm--window-record controller id))
              (cfwm-drag--move-loop frame controller id)
            (condition-case nil
                (unless (eq (cfwm-drag--loop id) 'cancel)
                  (cfwm-drag--release id))
              (quit nil)))
        (cfwm-drag--forget))
      controller)))

;;;; Tab dragging

(defun cfwm-drag--tab-line-hit (start)
  "Return `(KIND . TAB-ID)' from text properties on `tab-line' event START."
  (let* ((ps (posn-string start))
         (str (car-safe ps))
         (idx (cdr-safe ps)))
    (when (and (stringp str) (integerp idx) (>= idx 0) (< idx (length str)))
      (when-let* ((kind (get-text-property idx 'cfwm-hit str)))
        (cons kind (when (eq kind 'tab)
                     (get-text-property idx 'cfwm-tab-id str)))))))

(defun cfwm-drag--strip-p (window y)
  "Return non-nil when pixel Y in WINDOW lies within its `tab-line' strip."
  (< y (max (window-tab-line-height window)
            (frame-char-height (window-frame window)))))

(defun cfwm-drag--grip-p (window x y)
  "Return non-nil when (X . Y) in WINDOW hits the strip's leading padding."
  (and (cfwm-drag--strip-p window y)
       (< x (* (frame-char-width (window-frame window))
               (string-width cfwm-title--lead)))))

(defun cfwm-drag--strip-tab (window x)
  "Return the tab id (or `overflow') at pixel X on WINDOW's `tab-line'."
  (let* ((frame (window-frame window))
         (record (cfwm--window-record (frame-parameter frame 'cfwm-controller)
                                      (frame-parameter frame 'cfwm-window-id)))
         (hit (and record (cfwm-title--tab-at record x (window-total-width window) frame))))
    (if (consp hit) (car hit) hit)))

(defun cfwm-drag--pick-overflow-tab (controller id)
  "Prompt the user to select any tab of pane ID in CONTROLLER."
  (let* ((record (cfwm--window-record controller id))
         (frame (and record (cfwm--window-frame record)))
         (tabs (and record (cfwm--window-tabs record))))
    (when tabs
      (cfwm-input-run-prompt
       (and controller (cfwm--controller-parent controller))
       (lambda ()
         (when (cfwm--live-frame-p frame)
           (select-frame-set-input-focus frame))
         (let* ((choices (cl-loop for tab in tabs for idx from 1
                                  collect (cons (format "%d: %s" idx (cfwm--tab-title tab))
                                                (cfwm--tab-id tab))))
                (chosen (completing-read "Switch to tab: " (mapcar #'car choices) nil t))
                (tab-id (cdr (assoc chosen choices))))
           (when tab-id (childframe-wm-tab-select controller id tab-id))))))))

(defun cfwm-drag--clamp-floating-rect (controller x y w h)
  "Return a floating `(rect X Y W H)' clamped inside CONTROLLER's usable area."
  (let* ((area (cfwm--usable-area controller))
         (ax (nth 0 area)) (ay (nth 1 area))
         (aw (nth 2 area)) (ah (nth 3 area)))
    (list 'rect
          (min (+ ax (max 0 (- aw 48))) (max ax x))
          (min (+ ay (max 0 (- ah 28))) (max ay y))
          (min w (max 120 aw))
          (min h (max 80 ah)))))

(defun cfwm-drag--remove-source-tab (source-controller source-pane source tab last)
  "Remove TAB from SOURCE pane, closing SOURCE-PANE when LAST is non-nil."
  (if last
      (let ((cfwm--suppress-undo t))
        (ignore-errors (childframe-wm-close source-controller source-pane)))
    (cfwm--tab-remove source tab)
    (cfwm--tab-show source source-controller)))

(defun cfwm-drag--tab-detach (controller pane tab &optional point)
  "Pop TAB out of PANE into a new standalone pane in CONTROLLER."
  (let* ((source (cfwm--window-record controller pane))
         (record (and source (cfwm--window-tab source tab)))
         (floating (cfwm--window-floating-p controller source)))
    (when (and record (cdr (cfwm--window-tabs source)))
      (cfwm--push-undo controller)
      (let* ((intent (when (and point floating)
                       (cfwm-drag--clamp-floating-rect
                        controller (car point) (cdr point) 640 360)))
             (new-id (childframe-wm-open
                      controller
                      :title (cfwm--tab-title record)
                      :buffer (cfwm--tab-buffer record)
                      :floating (and floating
                                     (eq (cfwm--controller-layout controller) 'tiled))
                      :intent intent)))
        (cfwm--tab-remove source tab)
        (cfwm--tab-show source controller)
        (childframe-wm-retile controller)
        new-id))))

(defun cfwm-drag--tab-split-floating (source-controller source-pane source tab record
                                                        last target-controller target-pane side)
  "Open TAB as a new floating pane placed on SIDE half of TARGET-PANE."
  (let* ((target-rec (cfwm--window-record target-controller target-pane))
         (trect (and target-rec (cfwm--window-rect target-rec)))
         (half (and trect (cfwm-drag--half-of-rect trect side)))
         (intent (when half
                   (cfwm-drag--clamp-floating-rect
                    target-controller
                    (nth 0 half) (nth 1 half) (nth 2 half) (nth 3 half))))
         (new-id (childframe-wm-open target-controller
                                     :title (cfwm--tab-title record)
                                     :buffer (cfwm--tab-buffer record)
                                     :intent intent)))
    (cfwm-drag--remove-source-tab source-controller source-pane source tab last)
    new-id))

(defun cfwm-drag--tab-split-tiled (source-controller source-pane source tab record
                                                     last target-controller target-pane side)
  "Open TAB as a new tiled pane split onto SIDE of TARGET-PANE."
  (let* ((old-ids (mapcar #'cfwm--window-id (cfwm--layout-windows target-controller)))
         (base-tree (or (cfwm--controller-tree target-controller)
                        (cfwm-tree--build old-ids))))
    (cfwm--ensure-tiled-layout target-controller)
    (let ((new-id (childframe-wm-open target-controller
                                      :title (cfwm--tab-title record)
                                      :buffer (cfwm--tab-buffer record))))
      (cfwm-drag--remove-source-tab source-controller source-pane source tab last)
      (let* ((trimmed (if (and last (eq source-controller target-controller))
                          (cfwm-tree--without base-tree source-pane)
                        base-tree))
             (tree (or trimmed
                       (cfwm-tree--build
                        (mapcar #'cfwm--window-id (cfwm--layout-windows target-controller)))))
             (placed (cfwm-tree--split-at tree target-pane new-id side))
             (axis (if (memq side '(left right)) 'h 'v)))
        (when placed
          (cfwm--set-controller-tree target-controller
                                     (cfwm-tree--balance-axis placed axis) t))
        (childframe-wm-retile target-controller)
        new-id))))

(defun cfwm-drag--tab-split (source-controller source-pane tab
                                               target-controller target-pane side)
  "Move TAB out of SOURCE-PANE into a new pane on SIDE of TARGET-PANE."
  (let* ((source (cfwm--window-record source-controller source-pane))
         (record (and source (cfwm--window-tab source tab)))
         (last (and source (null (cdr (cfwm--window-tabs source))))))
    (when (and record (not (and last (eq source-controller target-controller)
                                (eq source-pane target-pane))))
      (cfwm--push-undo target-controller)
      (if (eq (cfwm--controller-layout target-controller) 'floating)
          (cfwm-drag--tab-split-floating
           source-controller source-pane source tab record last
           target-controller target-pane side)
        (cfwm-drag--tab-split-tiled
         source-controller source-pane source tab record last
         target-controller target-pane side)))))

(defun cfwm-drag--tab-target (x y)
  "Return drop target for a tab at parent pixels (X . Y)."
  (when-let* ((pane (cfwm-drag--pane-at x y)))
    (pcase-let ((`(,controller ,id ,window ,_side) pane))
      (when (and controller id (window-live-p window))
        (let* ((frame (window-frame window))
               (origin (frame-position frame))
               (edges (window-pixel-edges window))
               (dx (- x (car origin) (nth 0 edges)))
               (dy (- y (cdr origin) (nth 1 edges)))
               (line (max (window-tab-line-height window) (frame-char-height frame))))
          (if (and (>= dy 0) (< dy line))
              (let* ((record (cfwm--window-record controller id))
                     (hit (and record (cfwm-title--tab-at
                                       record dx (window-total-width window) frame)))
                     (lead-px (* (frame-char-width frame)
                                 (string-width cfwm-title--lead))))
                (list :tabs controller id
                      (cond ((consp hit) (cdr hit))
                            ((< dx lead-px) 0)
                            (t (length (cfwm--window-tabs record))))))
            (list :content controller id
                  (cfwm-drag--half-at window (- x (car origin)) (- y (cdr origin)))
                  window)))))))

(defun cfwm-drag--tab-pending (target)
  "Update or clear the title-strip insertion bar for tab drop TARGET."
  (let* ((old-frame (car-safe cfwm-title--pending))
         (wanted (and (eq (car-safe target) :tabs)
                      (when-let* ((rec (cfwm--window-record (nth 1 target) (nth 2 target))))
                        (cons (cfwm--window-frame rec) (nth 3 target))))))
    (unless (equal cfwm-title--pending wanted)
      (setq cfwm-title--pending wanted)
      (dolist (frame (delete-dups (delq nil (list old-frame (car-safe wanted)))))
        (cfwm-present-title frame)))))

(defun cfwm-drag--tab-feedback (target dragged label &optional allow-self)
  "Show drop feedback (insertion bar or half-pane preview) for dragged tab."
  (cfwm-drag--tab-pending target)
  (if (and (eq (car-safe target) :content)
           (nth 4 target)
           (or allow-self (not (cfwm-drag--same-pane (nth 2 target) dragged))))
      (cfwm-drag--preview-show (nth 4 target) (nth 3 target) label)
    (cfwm-drag--preview-hide)))

(defun cfwm-drag--tab-loop (start-x start-y dragged label &optional allow-self)
  "Poll the pointer during a tab drag and return (TARGET MOVED POINT)."
  (let ((start (float-time)) (stop nil) (hover nil) (last-pt nil) (moved nil))
    (condition-case nil
        (while (and (not stop) (< (- (float-time) start) cfwm-drag--timeout))
          (when-let* ((pt (cfwm-drag--pointer-point (mouse-pixel-position))))
            (setq last-pt pt
                  hover (cfwm-drag--tab-target (car pt) (cdr pt)))
            (when (> (+ (abs (- (car pt) start-x)) (abs (- (cdr pt) start-y))) 8)
              (setq moved t))
            (when moved
              (cfwm-drag--tab-feedback hover dragged label allow-self)))
          (setq stop (cfwm-drag--wait-step 0.025)))
      (quit (setq stop 'cancel)))
    (if (eq stop 'cancel)
        (list :cancel nil last-pt)
      (when-let* ((pt (cfwm-drag--pointer-point (mouse-pixel-position))))
        (setq last-pt pt
              hover (cfwm-drag--tab-target (car pt) (cdr pt)))
        (when (> (+ (abs (- (car pt) start-x)) (abs (- (cdr pt) start-y))) 8)
          (setq moved t)))
      (list hover moved last-pt))))

(defun cfwm-drag-tab-at (event controller pane tab)
  "Select or drag TAB of PANE in CONTROLLER starting from press EVENT."
  (interactive "e")
  (when (and tab controller pane (not cfwm-drag--active))
    (setq cfwm-drag--active t)
    (unwind-protect
        (let* ((start (event-start event))
               (window (posn-window start))
               (frame (window-frame window))
               (origin (if (frame-parent frame) (frame-position frame) '(0 . 0)))
               (edges (window-pixel-edges window))
               (at (posn-x-y start))
               (ptr (cfwm-drag--pointer-point (mouse-pixel-position)))
               (start-x (if ptr (car ptr) (+ (car origin) (nth 0 edges) (or (car at) 0))))
               (start-y (if ptr (cdr ptr) (+ (cdr origin) (nth 1 edges) (or (cdr at) 0))))
               (record (cfwm--window-record controller pane))
               (label (or (cfwm--tab-title
                           (or (cfwm--window-tab record tab)
                               (cfwm--window-active record)))
                          "tab")))
          (pcase-let ((`(,target ,moved ,drop-pt)
                       (cfwm-drag--tab-loop start-x start-y pane label
                                            (and record (cdr (cfwm--window-tabs record)) t))))
            (cond
             ((eq target :cancel) nil)
             ((not moved)
              (childframe-wm-tab-select controller pane tab)
              (ignore-errors (childframe-wm-focus controller pane)))
             ((eq (car-safe target) :tabs)
              (childframe-wm-tab-move controller pane tab
                                      (nth 1 target) (nth 2 target) (nth 3 target)))
             ((eq (car-safe target) :content)
              (cfwm-drag--tab-split controller pane tab
                                    (nth 1 target) (nth 2 target) (nth 3 target)))
             ((null target)
              (cfwm-drag--tab-detach controller pane tab drop-pt)))))
      (cfwm-drag--preview-hide)
      (when (consp cfwm-title--pending)
        (let ((frame (car cfwm-title--pending)))
          (setq cfwm-title--pending nil)
          (cfwm-present-title frame)))
      (setq cfwm-drag--active nil
            cfwm-drag--shown nil
            cfwm-drag--hover nil))))

;;;; Boundary and gutter resize

(defun cfwm-drag--note (entry)
  "Record resize trace ENTRY (bounded to last 20 samples)."
  (setq cfwm-drag--trace (cons entry (seq-take cfwm-drag--trace 20))))

(defun childframe-wm-drag-report ()
  "Show diagnostic trace of recent boundary drags in a report buffer."
  (interactive)
  (let ((controller (cfwm--active-controller)))
    (with-current-buffer (get-buffer-create "*childframe-wm drag report*")
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "layout: %s  preset: %s  gap: %d\n"
                        (cfwm--layout-label (cfwm--controller-layout controller))
                        childframe-wm-tile-style childframe-wm-tile-gap))
        (insert (format "tree: %S  locked: %S\n"
                        (cfwm--controller-tree controller)
                        (cfwm--controller-tree-locked controller)))
        (insert (format "panes: %S\n"
                        (mapcar (lambda (w)
                                  (cons (cfwm--window-title w) (cfwm--window-rect w)))
                                (cfwm--visible-windows controller))))
        (insert (format "drag active: %S  trace: %d samples\n"
                        cfwm-drag--active (length cfwm-drag--trace)))
        (dolist (entry (reverse (seq-take cfwm-drag--trace 20)))
          (insert (format "  %S\n" entry))))
      (goto-char (point-min))
      (display-buffer (current-buffer)))))

(defun cfwm-drag--resize-loop (target id sides)
  "Follow the pointer until release, resizing pane ID along SIDES."
  (let* ((frame (cfwm-drag--event-frame target))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (sides (if (listp sides) sides (list sides)))
         (start-pt (cfwm-drag--pointer-point (mouse-pixel-position)))
         (started (float-time)) (undo-pushed nil) (moved nil) (stop nil))
    (when controller
      (setq cfwm-drag--active t)
      (unwind-protect
          (progn
            (condition-case nil
                (while (and (not stop) (< (- (float-time) started) cfwm-drag--timeout))
                  (setq stop (cfwm-drag--wait-step 0.02))
                  (when stop (cfwm-drag--note (list :release stop)))
                  (unless (eq stop 'cancel)
                    (when-let* ((point (cfwm-drag--pointer-point (mouse-pixel-position))))
                      (when (or moved (null start-pt)
                                (> (+ (abs (- (car point) (car start-pt)))
                                      (abs (- (cdr point) (cdr start-pt))))
                                   2))
                        (setq moved t)
                        (unless undo-pushed
                          (setq undo-pushed t)
                          (cfwm--push-undo controller))
                        (cfwm-drag--note (list :point point :sides sides))
                        (cfwm--resize-to controller id sides point)))))
              (quit (setq stop 'cancel)))
            (when (and (eq stop 'cancel) undo-pushed)
              (ignore-errors (childframe-wm-undo controller))))
        (setq cfwm-drag--active nil)))))

(defun cfwm-drag--combine-mat-seams (controller best-v best-vd best-h best-hd)
  "Combine vertical BEST-V and horizontal BEST-H seam hits at a corner."
  (cond
   ((and best-v best-h (eq (nth 1 best-v) (nth 1 best-h)))
    (list (nth 0 best-v) (nth 1 best-v) (list (nth 2 best-v) (nth 2 best-h))))
   ((and best-v best-h)
    (let ((v-id (nth 1 best-v)) (v-side (nth 2 best-v))
          (h-id (nth 1 best-h)) (h-side (nth 2 best-h)))
      (cond
       ((cfwm--has-seam-p controller v-id h-side)
        (list (nth 0 best-v) v-id (list v-side h-side)))
       ((cfwm--has-seam-p controller h-id v-side)
        (list (nth 0 best-h) h-id (list v-side h-side)))
       ((<= best-vd best-hd) (list (nth 0 best-v) v-id (list v-side)))
       (t (list (nth 0 best-h) h-id (list h-side))))))
   (best-v (list (nth 0 best-v) (nth 1 best-v) (list (nth 2 best-v))))
   (best-h (list (nth 0 best-h) (nth 1 best-h) (list (nth 2 best-h))))))

(defun cfwm-drag--mat-seam-at (controller x y)
  "Return (FRAME ID SIDES) for the nearest interior seam at parent X Y."
  (when (and controller (eq (cfwm--controller-layout controller) 'tiled))
    (let* ((reach (+ (max 8 (or childframe-wm-tile-gap 8)) 8))
           (best-v nil) (best-vd reach)
           (best-h nil) (best-hd reach))
      (dolist (win (cfwm--layout-windows controller))
        (when-let* ((rect (cfwm--window-rect win)))
          (let ((id (cfwm--window-id win))
                (frame (cfwm--window-frame win))
                (l (nth 0 rect)) (top (nth 1 rect))
                (r (+ (nth 0 rect) (nth 2 rect)))
                (b (+ (nth 1 rect) (nth 3 rect))))
            (when (and (>= y (- top reach)) (<= y (+ b reach)))
              (dolist (pair (list (cons 'left l) (cons 'right r)))
                (let ((d (abs (- x (cdr pair)))))
                  (when (and (< d best-vd) (cfwm--has-seam-p controller id (car pair)))
                    (setq best-vd d best-v (list frame id (car pair)))))))
            (when (and (>= x (- l reach)) (<= x (+ r reach)))
              (dolist (pair (list (cons 'top top) (cons 'bottom b)))
                (let ((d (abs (- y (cdr pair)))))
                  (when (and (< d best-hd) (cfwm--has-seam-p controller id (car pair)))
                    (setq best-hd d best-h (list frame id (car pair))))))))))
      (cfwm-drag--combine-mat-seams controller best-v best-vd best-h best-hd))))

(defun cfwm-drag--mat-press (event)
  "Start resizing the nearest interior seam when clicking the tiled gutter mat."
  (interactive "e")
  (unless cfwm-drag--active
    (let* ((start (event-start event))
           (mat (cfwm-drag--event-frame (posn-window start)))
           (parent (and (cfwm--live-frame-p mat) (frame-parent mat)))
           (controller (and (cfwm--live-frame-p parent)
                            (frame-parameter parent 'cfwm-controller)))
           (pt (or (cfwm-drag--pointer-point (mouse-pixel-position))
                   (let ((xy (posn-x-y start))
                         (pos (and (cfwm--live-frame-p mat) (frame-position mat))))
                     (when (and xy pos)
                       (cons (+ (car pos) (car xy)) (+ (cdr pos) (cdr xy)))))))
           (hit (and controller pt (cfwm-drag--mat-seam-at controller (car pt) (cdr pt)))))
      (when (and hit (cfwm--live-frame-p (nth 0 hit)))
        (cfwm-drag--resize-loop (nth 0 hit) (nth 1 hit) (nth 2 hit))))))

;;;; Top-level press dispatch

(defun cfwm-drag--outer-area-p (area)
  "Return non-nil when posn AREA is a frame border, corner, fringe or margin."
  (memq area '(left-edge right-edge top-edge bottom-edge
               top-left-corner top-right-corner
               bottom-left-corner bottom-right-corner
               left-fringe right-fringe left-margin right-margin)))

(defun cfwm-drag--border-sides (start)
  "Return the pane borders posn START lands on, or nil."
  (let* ((area (posn-area start))
         (target (posn-window start))
         (window (cfwm-drag--event-window target))
         (pos (posn-x-y start)))
    (pcase area
      ('left-edge '(left))       ('right-edge '(right))
      ('top-edge '(top))         ('bottom-edge '(bottom))
      ('top-left-corner '(left top))       ('top-right-corner '(right top))
      ('bottom-left-corner '(left bottom)) ('bottom-right-corner '(right bottom))
      ('tab-line nil)
      ((or 'left-fringe 'right-fringe 'left-margin 'right-margin)
       (let* ((side (if (memq area '(left-fringe left-margin)) 'left 'right))
              (y (and pos (cdr pos)))
              (height (and (window-live-p window) (window-body-height window t))))
         (delq nil (list side
                         (when (and y (<= y 4)) 'top)
                         (when (and y height (>= y (- height 8))) 'bottom)))))
      (_
       (when (and (cfwm--live-frame-p target) pos)
         (let ((x (car pos)) (y (cdr pos))
               (w (frame-pixel-width target)) (h (frame-pixel-height target))
               (z cfwm-drag--edge-zone))
           (delq nil (list (when (<= x z) 'left)
                           (when (>= x (- w z 1)) 'right)
                           (when (<= y z) 'top)
                           (when (>= y (- h z 1)) 'bottom)))))))))

(defun cfwm-drag--press-intent (sides strip grip tab tabs &optional button outer-edge)
  "Classify a press into `resize', `overflow', `tab', `pane', or `body'."
  (cond
   ((and outer-edge sides (not (eq button 'mouse-2))) 'resize)
   ((and strip (eq tab 'overflow)) 'overflow)
   ((and strip tab (eq button 'mouse-2)) 'tab)
   ((and strip grip (not (eq button 'mouse-2))) 'pane)
   ((and strip tab (not (eq button 'mouse-2)))
    (if (> (or tabs 1) 1) 'tab 'pane))
   ((and sides (not (eq button 'mouse-2))) 'resize)
   ((not strip) 'body)
   (t 'pane)))

(defun cfwm-drag--fallback-mouse (event)
  "Invoke the buffer's ordinary mouse binding for EVENT outside pane chrome."
  (let* ((start (event-start event))
         (area (posn-area start))
         (target (posn-window start))
         (buffer (and (window-live-p target) (window-buffer target)))
         (ev-type (car event))
         (key (if area (vector area ev-type) (vector ev-type)))
         (pos (and (window-live-p target) (posn-point start)))
         (cmd (if (buffer-live-p buffer)
                  (with-current-buffer buffer
                    (let ((cfwm-surface--pane-mode nil) (childframe-wm-mode nil))
                      (key-binding key nil t pos)))
                (let ((cfwm-surface--pane-mode nil) (childframe-wm-mode nil))
                  (key-binding key nil t)))))
    (cond
     ((and (commandp cmd)
           (not (memq cmd '(cfwm-drag--press cfwm-drag--mouse-2-up
                            cfwm-drag--tab-line-up cfwm-drag--context-menu
                            cfwm-drag--mouse-3-up))))
      (call-interactively cmd))
     ((and (null area) (eq ev-type 'mouse-2))
      (when (fboundp 'mouse-yank-primary) (mouse-yank-primary event)))
     ((and (null area) (eq ev-type 'down-mouse-1))
      (mouse-drag-region event)))))

(defun cfwm-drag--tab-line-up (event)
  "Consume `mouse-1' release on a pane's `tab-line', else fall back."
  (interactive "e")
  (let ((frame (cfwm-drag--event-frame (posn-window (event-start event)))))
    (unless (and frame (frame-parameter frame 'cfwm-window-id))
      (cfwm-drag--fallback-mouse event))))

(defun cfwm-drag--mouse-2-up (event)
  "Consume `mouse-2' release after closing a tab, else fall back."
  (interactive "e")
  (if cfwm-drag--consumed-mouse-2
      (setq cfwm-drag--consumed-mouse-2 nil)
    (let ((frame (cfwm-drag--event-frame (posn-window (event-start event)))))
      (unless (and frame (frame-parameter frame 'cfwm-window-id)
                   (eq (posn-area (event-start event)) 'tab-line))
        (cfwm-drag--fallback-mouse event)))))

(defun cfwm-drag--context-menu (event)
  "Open a pane context menu on right-click of its `tab-line', else fall back."
  (interactive "e")
  (let* ((start (event-start event))
         (frame (cfwm-drag--event-frame (posn-window start)))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (id (and frame (frame-parameter frame 'cfwm-window-id))))
    (if (and controller id (fboundp 'cfwm-dock--pane-menu))
        (let* ((hit (cfwm-drag--tab-line-hit start))
               (tab-id (and (eq (car-safe hit) 'tab) (cdr hit))))
          (setq cfwm-drag--consumed-mouse-3 t)
          (cfwm-dock--pane-menu event controller id tab-id))
      (setq cfwm-drag--consumed-mouse-3 nil)
      (cfwm-drag--fallback-mouse event))))

(defun cfwm-drag--mouse-3-up (event)
  "Consume `mouse-3' release after opening a pane title-bar menu, else fall back."
  (interactive "e")
  (if cfwm-drag--consumed-mouse-3
      (setq cfwm-drag--consumed-mouse-3 nil)
    (let ((frame (cfwm-drag--event-frame (posn-window (event-start event)))))
      (unless (and frame (frame-parameter frame 'cfwm-window-id)
                   (eq (posn-area (event-start event)) 'tab-line))
        (cfwm-drag--fallback-mouse event)))))

(defun cfwm-drag--press (event)
  "Handle a mouse press on a pane's `tab-line' or border, else fall back."
  (interactive "e")
  (let* ((start (event-start event))
         (area (posn-area start))
         (target (posn-window start))
         (frame (cfwm-drag--event-frame target))
         (window (cfwm-drag--event-window target))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (id (and frame (frame-parameter frame 'cfwm-window-id))))
    (if (not (and controller id (window-live-p window)))
        (cfwm-drag--fallback-mouse event)
      (let* ((record (cfwm--window-record controller id))
             (button (event-basic-type event))
             (pos (posn-x-y start))
             (sides (cfwm-drag--border-sides start))
             (strip (eq area 'tab-line))
             (prop-hit (and strip (cfwm-drag--tab-line-hit start)))
             (grip (or (memq (car-safe prop-hit) '(grip bar))
                       (and strip (null prop-hit) pos
                            (cfwm-drag--grip-p window (car pos) (cdr pos)))))
             (tab (cond
                   ((eq (car-safe prop-hit) 'overflow) 'overflow)
                   ((eq (car-safe prop-hit) 'tab) (cdr prop-hit))
                   ((and record strip (null prop-hit) (not grip) pos)
                    (cfwm-drag--strip-tab window (car pos)))))
             (intent (cfwm-drag--press-intent
                      sides strip grip tab (and record (length (cfwm--window-tabs record)))
                      button (cfwm-drag--outer-area-p area))))
        (pcase intent
          ('overflow
           (let ((t0 (float-time)))
             (while (and (< (- (float-time) t0) 0.5)
                         (not (cfwm-drag--wait-step 0.02)))))
           (cfwm-input-schedule-prompt
            (and controller (cfwm--controller-parent controller))
            #'cfwm-drag--pick-overflow-tab controller id))
          ('resize (cfwm-drag-resize event id sides))
          ('tab (if (eq button 'mouse-2)
                    (progn (setq cfwm-drag--consumed-mouse-2 t)
                           (childframe-wm-tab-close controller id tab))
                  (cfwm-drag-tab-at event controller id tab)))
          ('pane (if (eq button 'mouse-2)
                     (cfwm-drag--fallback-mouse event)
                   (cfwm-drag-pane event)))
          (_ (cfwm-drag--fallback-mouse event)))))))

(defun cfwm-drag-resize (event id sides)
  "Resize boundaries SIDES of pane ID starting from press EVENT."
  (interactive "e")
  (let ((window (cfwm-drag--event-window (posn-window (event-start event)))))
    (when (and (window-live-p window) (not cfwm-drag--active))
      (cfwm-drag--resize-loop window id sides))))

(provide 'childframe-wm-drag)
;;; childframe-wm-drag.el ends here
