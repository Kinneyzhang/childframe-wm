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

(defun childframe-wm-surface-open (window)
  "Create the frame for WINDOW and return it."
  (unless (childframe-wm-surface-supported-p)
    (signal 'childframe-wm-error (list "this display cannot show child frames")))
  (let* ((parent (selected-frame))
         (rect (cfw--window-rect window))
         (frame (make-frame
                 `((parent-frame . ,parent)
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
                   (title . ,(cfw--window-title window))))))
    ;; width and height are pixel values, so they must not go through the
    ;; character-based frame parameters.
    (set-frame-size frame (nth 2 rect) (nth 3 rect) t)
    (set-frame-parameter frame 'cfw-window (cfw--window-title window))
    (cfw-surface--restyle frame)
    (let ((root (frame-root-window frame)))
      (set-window-parameter root 'mode-line-format 'none)
      (set-window-buffer root (plist-get (cfw--window-host window) :buffer))
      (set-window-dedicated-p root (cfw--window-dedicated window))
      (cfw-surface--title-bar frame))
    (select-frame frame)
    frame))

(defun childframe-wm-surface-close (frame)
  "Delete FRAME when it is still live."
  (when (frame-live-p frame)
    (when (frame-parent frame)
      (select-frame (frame-parent frame)))
    (delete-frame frame)))

(defun childframe-wm-surface-raise (frame)
  "Raise FRAME above its siblings."
  (when (frame-live-p frame)
    (raise-frame frame)))

(defun cfw-surface--title-bar (&optional frame)
  "Rebuild FRAME's header line from its title and width."
  (let* ((frame (or frame (selected-frame)))
         (root (frame-root-window frame))
         (title (or (and (frame-live-p frame)
                         (frame-parameter frame 'cfw-window))
                    cfw--default-title))
         (style (cfw-title-system childframe-wm-title-style)))
    (if (eq style 'tty)
        (set-window-parameter root 'header-line-format nil)
      (set-window-parameter
       root 'header-line-format
       (cfw-title-string title (window-body-width root) style
                         (frame-focus-state frame))))))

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

(defun cfw-surface--control (command)
  "Run the controller operation named by COMMAND for this title-bar click."
  (let ((frame (cfw-surface--event-frame last-command-event)))
    (when (frame-live-p frame)
      (pcase command
        ('close (childframe-wm-surface-close frame))
        ('minimize (make-frame-invisible frame))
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
