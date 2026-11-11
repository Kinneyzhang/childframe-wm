;;; childframe-wm-surface.el --- Draw a window as a child frame -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the `frames' presenter.  One child frame per window, its title bar
;; on the header line through the window parameter `header-line-format', so the
;; buffer keeps its own mode line and header line untouched.
;;
;; Colours come from the frame's theme: the window surface is lifted from the
;; frame background, the title row a little more, and the border more again.  A
;; dark theme lifts toward white, a light theme toward black.

;;; Code:

(require 'cl-lib)
(require 'color)
(require 'childframe-wm-record)
(require 'childframe-wm-title)

(declare-function childframe-wm-close "childframe-wm" (controller id))
(declare-function cfw--window-record "childframe-wm" (controller id))
(declare-function childframe-wm-retile "childframe-wm" (controller))
(declare-function cfw--controller-windows "childframe-wm" (controller))
(declare-function childframe-wm-minimize "childframe-wm" (controller id))
(declare-function childframe-wm-toggle-maximize "childframe-wm" (controller id))

(defvar cfw-surface--painted-selection nil
  "Frame the title rows were last painted for.")

(declare-function cfw-surface--selection-changed "childframe-wm-surface" ())

(defconst cfw-surface--surface-lift 4)
(defconst cfw-surface--title-lift 10)
(defconst cfw-surface--border-lift 22)

(defvar childframe-wm-title-style 'auto
  "Which title-bar layout to draw: `auto' derives it from the window system.
`ns' puts round controls on the left with a centred title; `w32' puts caption
buttons on the right with a left-aligned title.  Nil draws no title bar.")

(defun childframe-wm-surface-supported-p ()
  "Return non-nil where a child frame can be displayed."
  (or (display-graphic-p) (featurep 'tty-child-frames)))

(defun childframe-wm-surface-open (window controller)
  "Create the frame for WINDOW of CONTROLLER and return it."
  (unless (childframe-wm-surface-supported-p)
    (signal 'childframe-wm-error (list "this display cannot show child frames")))
  (let* ((parent (or (cfw--controller-parent controller) (selected-frame)))
         (rect (cfw--window-rect window))
         (params `((parent-frame . ,parent)
                   (undecorated . t)
                   (left . ,(nth 0 rect))
                   (top . ,(nth 1 rect))
                   (minibuffer . nil)
                   (internal-border-width . 1)
                   (child-frame-border-width . 1)
                   (tab-bar-lines . 0)
                   (tool-bar-lines . 0)
                   (menu-bar-lines . 0)
                   (vertical-scroll-bars . nil)
                   (horizontal-scroll-bars . nil)
                   (drag-with-header-line . t)
                   (top-visible . 24)
                   (bottom-visible . 24)
                   (keep-ratio . t)
                   (title . ,(cfw--window-title window))))
         (frame (make-frame (if (cfw--window-keys window)
                                params
                              (cons '(no-accept-focus . t) params)))))
    ;; width and height are pixel values, so they must not go through the
    ;; character-based frame parameters.
    (set-frame-size frame (nth 2 rect) (nth 3 rect) t)
    (set-frame-parameter frame 'cfw-window (cfw--window-title window))
    (set-frame-parameter frame 'cfw-window-id (cfw--window-id window))
    (set-frame-parameter frame 'cfw-controller controller)
    (cfw-surface--restyle frame)
    (let ((root (frame-root-window frame)))
      (set-window-parameter root 'mode-line-format 'none)
      (set-window-buffer root (plist-get (cfw--window-host window) :buffer))
      (set-window-dedicated-p root (cfw--window-dedicated window)))
    (with-current-buffer (window-buffer (frame-root-window frame))
      (cfw-surface--header-mode 1))
    ;; Focus first: the title row paints its controls from the focus state.
    ;; `select-frame' alone leaves the window system's keyboard where it was,
    ;; so the next keystroke would still reach the frame underneath.
    (if (cfw--window-keys window)
        (select-frame-set-input-focus frame)
      (select-frame frame))
    (cfw-surface--title-bar frame)
    (cfw-surface--start-pointer)
    frame))

(defun childframe-wm-surface-close (frame)
  "Delete FRAME when it is still live."
  (when (frame-live-p frame)
    (cfw-surface--stop-pointer-if-idle)
    (when (frame-parent frame)
      (select-frame (frame-parent frame)))
    (delete-frame frame)))

(defun childframe-wm-surface-move (frame rect)
  "Move FRAME to the position of RECT."
  (when (frame-live-p frame)
    (set-frame-parameter frame 'cfw-syncing t)
    (unwind-protect
        (progn
          (set-frame-position frame (nth 0 rect) (nth 1 rect))
          (set-frame-size frame (nth 2 rect) (nth 3 rect) t))
      (set-frame-parameter frame 'cfw-syncing nil))))

(defun childframe-wm-surface-resize (frame rect)
  "Resize FRAME to RECT."
  (childframe-wm-surface-move frame rect))

(defun childframe-wm-surface-hide (frame)
  "Take FRAME off the display without deleting it."
  (when (frame-live-p frame)
    (make-frame-invisible frame)))

(defun childframe-wm-surface-show (frame)
  "Put a hidden FRAME back on the display at the rect its record holds.
A hidden child frame loses its geometry, so the record is the truth here."
  (when (frame-live-p frame)
    (make-frame-visible frame)
    (let ((controller (frame-parameter frame 'cfw-controller))
          (id (frame-parameter frame 'cfw-window-id)))
      (let ((window (and controller id (cfw--window-record controller id))))
        (when window
          (childframe-wm-surface-move frame (cfw--window-rect window)))))
    (raise-frame frame)))

(defun childframe-wm-surface-raise (frame)
  "Raise FRAME above its siblings and give it the keyboard when it accepts it."
  (when (frame-live-p frame)
    (raise-frame frame)
    (unless (frame-parameter frame 'no-accept-focus)
      (select-frame-set-input-focus frame))))

(defun cfw-surface--focused-p (frame)
  "Return non-nil when FRAME holds the keyboard.
`frame-focus-state' answers this through the frame's `last-focus-update'
parameter.  A frame that was built without keyboard input never receives focus
events, so it stays nil there, which is exactly what a click-through window
should report.  Terminals only say `unknown'; there the selected frame inside
an active Emacs is the answer."
  (when (frame-live-p frame)
    (let ((state (frame-focus-state frame)))
      (if (eq state 'unknown)
          (and (eq (selected-frame) frame)
               (cl-some #'frame-focus-state (frame-list)))
        (and state t)))))

(defun cfw-surface--title-bar (&optional frame)
  "Rebuild FRAME's header line from its title and width."
  (let* ((frame (or frame (selected-frame)))
         (root (frame-root-window frame))
         (title (or (and (frame-live-p frame)
                         (frame-parameter frame 'cfw-window))
                    cfw--default-title))
         (style (cfw-title-system childframe-wm-title-style))
         (focus (cfw-surface--focused-p frame)))
    (set-frame-parameter frame 'cfw-drawn-focus focus)
    (if (eq style 'tty)
        (set-window-parameter root 'header-line-format nil)
      (set-window-parameter
       root 'header-line-format
       (cfw-title-string title (window-body-width root) style focus
                         (frame-parameter frame 'cfw-hover) frame)))
    ;; A window parameter does not mark the window for redisplay by itself.
    (force-window-update root)))

(defun cfw-surface--frames ()
  "Return the live windows of every controller on this display."
  (seq-filter (lambda (frame)
                (and (frame-live-p frame)
                     (frame-parameter frame 'cfw-window)))
              (frame-list)))

(defvar cfw-surface--title-timer nil
  "One-shot idle timer that repaints the title rows, or nil.")

(defun cfw-surface--retile-controllers (&rest _)
  "Re-run the layout of every controller after the parent frame changed size."
  (dolist (controller (delete-dups (mapcar (lambda (frame)
                                             (frame-parameter frame 'cfw-controller))
                                           (cfw-surface--frames))))
    (when (hash-table-p (and controller (cfw--controller-windows controller)))
      (childframe-wm-retile controller))))

(add-hook 'window-size-change-functions #'cfw-surface--retile-controllers)

(defun cfw-surface--after-size-change (&rest _)
  "Repaint every title row once the new width has settled.
The hook runs before the window tree takes the new size, so reading the width
here would centre the row for the old one; the idle timer reads the settled
width instead."
  (unless (timerp cfw-surface--title-timer)
    (setq cfw-surface--title-timer
          (run-with-idle-timer 0.05 nil #'cfw-surface--refresh-titles))))

(defun cfw-surface--refresh-titles ()
  "Repaint every floating title row at the current width."
  (setq cfw-surface--title-timer nil)
  (dolist (frame (cfw-surface--frames))
    (cfw-surface--title-bar frame)))

(add-hook 'window-size-change-functions #'cfw-surface--after-size-change)
(add-function :after after-focus-change-function #'cfw-surface--after-focus-change)

;;;; Geometry the user changed by hand

(defun cfw-surface--frame-rect (frame)
  "Return FRAME's current rectangle as (X Y W H)."
  (list (car (frame-position frame))
        (cdr (frame-position frame))
        (frame-pixel-width frame)
        (frame-pixel-height frame)))

(defun cfw-surface--sync-geometry (&rest _)
  "Write a frame the user moved or resized back into its record.
Dragging the title bar and the resize border changes the frame directly, so the
model has to read it back or the next geometry command would use a stale rect."
  (dolist (frame (cfw-surface--frames))
    (let ((controller (frame-parameter frame 'cfw-controller))
          (id (frame-parameter frame 'cfw-window-id)))
      (when (and controller id
                 (frame-visible-p frame)
                 (not (frame-parameter frame 'cfw-syncing)))
        (let* ((window (cfw--window-record controller id))
               (rect (cfw-surface--frame-rect frame)))
          (when (and window
                     (not (equal rect (cfw--window-rect window)))
                     (not (frame-parameter frame 'cfw-hover-pending)))
            (setf (cfw--window-rect window) rect)))))))

(add-hook 'move-frame-functions #'cfw-surface--sync-geometry)
(add-hook 'window-size-change-functions #'cfw-surface--sync-geometry)

;;;; Dismiss when the window loses the keyboard

(defun cfw-surface--focus-lost (&rest _)
  "Close the windows whose DISMISS policy is `t' once they lose the focus."
  (dolist (frame (cfw-surface--frames))
    (let ((controller (frame-parameter frame 'cfw-controller))
          (id (frame-parameter frame 'cfw-window-id)))
      (when (and controller id
                 (not (cfw-surface--focused-p frame))
                 (frame-parameter frame 'cfw-drawn-focus))
        (let ((window (cfw--window-record controller id)))
          (when (and window (eq (cfw--window-dismiss window) t))
            (childframe-wm-close controller id)))))))

(add-function :after after-focus-change-function #'cfw-surface--focus-lost)

(defun cfw-surface--after-focus-change (&rest _)
  "Repaint a title row whose focus state changed."
  (dolist (frame (cfw-surface--frames))
    (unless (eq (frame-parameter frame 'cfw-drawn-focus)
                (frame-focus-state frame))
      (cfw-surface--title-bar frame))))

;;;; Pointer hover on the control group

(defconst cfw-surface--hover-reach 8
  "How many characters from the left edge reveal the round controls' symbols.")

(defvar cfw-surface--pointer-timer nil
  "Timer that keeps the control-group hover state current, or nil.")

(defun cfw-surface--hover-p (frame x y)
  "Return non-nil when pixel X,Y rests on FRAME's control group."
  (and (eq (cfw-title-system childframe-wm-title-style) 'ns)
       (>= x 0)
       (< x (* cfw-surface--hover-reach (frame-char-width frame)))
       (>= y 0)
       (< y (+ (window-header-line-height (frame-root-window frame)) 2))))

(defun cfw-surface--track-pointer ()
  "Repaint a title row whose control-group hover state changed."
  (let* ((position (mouse-pixel-position))
         (frame (car position))
         (x (cadr position))
         (y (cddr position)))
    (dolist (candidate (cfw-surface--frames))
      (let ((hover (and (eq frame candidate)
                        (numberp x) (numberp y)
                        (cfw-surface--hover-p candidate x y))))
        (unless (eq (frame-parameter candidate 'cfw-hover) hover)
          (set-frame-parameter candidate 'cfw-hover hover)
          (cfw-surface--title-bar candidate))))
    (unless (cfw-surface--frames)
      (cfw-surface--stop-pointer))))

(defun cfw-surface--start-pointer ()
  "Keep the hover and focus hints current while any window is open."
  (unless (timerp cfw-surface--pointer-timer)
    (setq cfw-surface--pointer-timer
          (run-with-timer 0.15 0.15 #'cfw-surface--track-pointer)))
  (add-hook 'post-command-hook #'cfw-surface--selection-changed))

(defun cfw-surface--stop-pointer ()
  "Stop the hover timer and the selection check."
  (when (timerp cfw-surface--pointer-timer)
    (cancel-timer cfw-surface--pointer-timer)
    (setq cfw-surface--pointer-timer nil))
  (remove-hook 'post-command-hook #'cfw-surface--selection-changed)
  (setq cfw-surface--painted-selection nil))

(defun cfw-surface--stop-pointer-if-idle ()
  "Stop the hover timer when the last window is going away."
  (unless (cdr (cfw-surface--frames))
    (cfw-surface--stop-pointer)))

(defun cfw-surface--restyle (frame)
  "Paint FRAME as a card in its own theme."
  (with-selected-frame frame
    (let* ((bg (face-attribute 'default :background))
           (fg (face-attribute 'default :foreground))
           (dark (< (cfw-surface--luminance bg) 0.5))
           (shift (if dark #'color-lighten-name #'color-darken-name)))
      (set-face-background 'default (funcall shift bg cfw-surface--surface-lift) frame)
      (set-face-background 'internal-border
                           (funcall shift bg cfw-surface--border-lift) frame)
      (set-face-background 'child-frame-border
                           (funcall shift bg cfw-surface--border-lift) frame)
      (set-face-background 'header-line (funcall shift bg cfw-surface--title-lift) frame)
      (set-face-foreground 'header-line fg frame)
      ;; The punch reads as a hole, so it takes the row's own background.
      (set-face-attribute 'cfw-title-punch frame
                          :foreground (funcall shift bg cfw-surface--title-lift))
      (set-face-background 'fringe (funcall shift bg cfw-surface--surface-lift) frame)
      (let ((root (frame-root-window frame)))
        (set-window-margins root 1 1)
        (set-window-fringes root 0 0)))))

(defun cfw-surface--luminance (colour)
  "Return COLOUR's perceptual luminance in 0..1."
  (let ((rgb (color-name-to-rgb colour)))
    (+ (* 0.2126 (nth 0 rgb)) (* 0.7152 (nth 1 rgb)) (* 0.0722 (nth 2 rgb)))))

(defun cfw-surface--event-frame (&optional event)
  "Return the frame a title-bar EVENT happened in."
  (let ((posn (and event (event-start event))))
    (or (and posn (window-live-p (posn-window posn))
             (window-frame (posn-window posn)))
        (selected-frame))))

;;;; Title-bar commands

(defvar cfw-surface--header-map
  (let ((map (make-sparse-keymap)))
    (define-key map [header-line mouse-1] #'cfw-surface--header-click)
    map)
  "Key map that turns a title-bar click into the control under it.")

(define-minor-mode cfw-surface--header-mode
  "Bind title-bar clicks in the buffer shown by a floating window."
  :lighter nil
  :keymap cfw-surface--header-map)

(defun cfw-surface--header-click (event)
  "Run the title-bar control under EVENT.
The controls are images, so the click cannot find a keymap through the
character: it asks for the pixel and the layout answers."
  (interactive "e")
  (let* ((posn (event-start event))
         (window (posn-window posn))
         (frame (and (window-live-p window) (window-frame window))))
    (when (and (framep frame) (frame-parameter frame 'cfw-window-id))
      (let* ((controller (frame-parameter frame 'cfw-controller))
             (id (frame-parameter frame 'cfw-window-id))
             (x (car (posn-x-y posn))))
        (pcase (cfw-title--control-at frame x)
          ('close (childframe-wm-close controller id))
          ('minimize (childframe-wm-minimize controller id))
          ('maximize (childframe-wm-toggle-maximize controller id)))))))

(defun cfw-surface--control (command)
  "Run the controller operation named by COMMAND for this title-bar click.
The click goes through the controller, so closing or minimizing from the title
bar leaves the model in the same state as the public commands do."
  (let* ((frame (cfw-surface--event-frame last-command-event))
         (controller (and (frame-live-p frame)
                          (frame-parameter frame 'cfw-controller)))
         (id (and (frame-live-p frame)
                  (frame-parameter frame 'cfw-window-id))))
    (when (frame-live-p frame)
      (pcase command
        ('close (if controller
                    (childframe-wm-close controller id)
                  (childframe-wm-surface-close frame)))
        ('minimize (if controller
                       (childframe-wm-minimize controller id)
                     (childframe-wm-surface-hide frame)))
        ('maximize (cfw-surface--maximize frame))))))

(defun cfw-surface--maximize (frame)
  "Fill FRAME's parent with FRAME."
  (let ((parent (frame-parent frame)))
    (when (frame-live-p parent)
      (set-frame-position frame 0 0)
      (set-frame-size frame
                      (frame-inner-width parent)
                      (frame-inner-height parent)
                      t))))

(defun childframe-wm-title-close ()
  "Close the window whose title bar was clicked."
  (interactive)
  (cfw-surface--control 'close))

(defun childframe-wm-title-minimize ()
  "Minimize the window whose title bar was clicked."
  (interactive)
  (cfw-surface--control 'minimize))

(defun childframe-wm-title-maximize ()
  "Maximize the window whose title bar was clicked."
  (interactive)
  (cfw-surface--control 'maximize))

(provide 'childframe-wm-surface)
;;; childframe-wm-surface.el ends here
