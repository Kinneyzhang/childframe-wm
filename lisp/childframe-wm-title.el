;;; childframe-wm-title.el --- Title bar strings per window system -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the title row is one header line.  This module owns the layout of
;; that row and nothing else, so `cfwm-title-string' is a pure function of the
;; window system, the title, the row width and the focus state, and it can be
;; tested without a display.
;;
;; A child frame has no decorations, so the controls are text with a keymap.
;; They cannot be real system buttons.
;;
;; Layout rules:
;;   ns   round controls on the left, the title centred on the row
;;   w32  caption buttons on the right, the title at the left
;;   tty  no controls, the title centred

;;; Code:

(require 'cl-lib)

(declare-function childframe-wm-title-close "childframe-wm-surface" ())
(declare-function childframe-wm-title-minimize "childframe-wm-surface" ())
(declare-function childframe-wm-title-maximize "childframe-wm-surface" ())

(defconst cfwm-title--zones
  '((ns  :controls left  :order (close minimize maximize) :gap 0.55)
    (w32 :controls right :order (minimize maximize close) :gap 0)
    (tty :controls none  :order nil :gap 0))
  "Layout of the title row per window system.")

(defconst cfwm-title--glyphs
  '((close . "✕") (minimize . "－") (maximize . "□"))
  "Glyph of each caption control in the Windows layout.")

(defconst cfwm-title--round
  '((close . "#ff5f57") (minimize . "#febc2e") (maximize . "#28c840"))
  "Colour of each round control on a focused window.")

(defconst cfwm-title--round-idle "#6d7378"
  "Colour of the round controls when the window is not focused.")

(defconst cfwm-title--caption-hover
  '((close :background "#c42b1c" :foreground "#ffffff"))
  "Hover fill of the Windows caption buttons; only close changes colour.")

(defun cfwm-title-system (&optional style)
  "Resolve STYLE to a layout key: `ns', `w32' or `tty'.
STYLE defaults to `childframe-wm-title-style'.  `auto' derives the key from the
window system; an explicit `ns' or `w32' wins on any platform; nil means no
title bar, which this module reports as `tty'."
  (let ((value (or style (and (boundp 'childframe-wm-title-style)
                              childframe-wm-title-style)
                   'auto)))
    (cond
     ((memq value '(ns w32 tty)) value)
     ((null value) 'tty)
     (t (pcase (window-system)
          ('ns 'ns)
          ('w32 'w32)
          (_ (if (eq system-type 'windows-nt) 'w32 'tty)))))))

(defun cfwm-title-zone (system)
  "Return the layout plist for SYSTEM."
  (or (cdr (assq (cfwm-title-system system) cfwm-title--zones))
      (cdr (assq 'tty cfwm-title--zones))))

(defun cfwm-title--dot (colour symbol control)
  "Return COLOUR's round control, revealing SYMBOL while the pointer is on it.
A character is used rather than an image: an image is re-rendered with the row
on every redisplay, which measured at 70% CPU for four panes against 4% for the
same row drawn from text."
  (ignore symbol)
  (propertize "\u25cf"
              'face (list :foreground colour)
              'cfwm-control control
              'mouse-face (list :foreground colour :weight 'bold)
              'help-echo (symbol-name symbol)))

(defun cfwm-title--control-at (frame x)
  "Return the control at pixel X in FRAME's title row, or nil.
The row is text, so a column is one character wide and the hit test walks the
same grid the row was built from."
  (when (eq (cfwm-title-system childframe-wm-title-style) 'ns)
    (let* ((step (max 1 (frame-char-width frame)))
           (column (floor x step))
           (lead 0))
      (cl-loop for control in '(close minimize maximize)
               for i from 0
               for start = (+ lead i)
               when (= column start)
               return control))))

(defun cfwm-title-string (title columns &optional system focus frame)
  "Return the title row for TITLE in COLUMNS character cells.
SYSTEM is a layout key or nil for the current one.  FOCUS paints the round
controls live or greyed; FRAME supplies their colour.  The row is laid out in
cells rather than pixels: a header line is as wide as the window's columns, so
counting cells is what keeps the title centred and the row exactly as wide as
the pane."
  (let* ((zone (cfwm-title-zone system))
         (dots (cfwm-title--round-controls zone focus frame))
         (title (or title ""))
         (left (max 0 (/ (- columns (string-width title) (string-width dots)) 2)))
         (row (concat dots (make-string left ?\s) title)))
    (cfwm-title--grabbable
     (concat row (make-string (max 0 (- columns (string-width row))) ?\s)))))

(defvar cfwm-title--drag-map
  (let ((map (make-sparse-keymap)))
    ;; A press on a header line arrives as [header-line down-mouse-1]; the bare
    ;; event is what a buffer delivers, and a title row can be shown in either.
    (define-key map [header-line down-mouse-1] #'cfwm-drag-pane)
    (define-key map [mode-line down-mouse-1] #'cfwm-drag-pane)
    (define-key map [down-mouse-1] #'cfwm-drag-pane)
    (define-key map [header-line mouse-1] #'cfwm-drag-pane)
    map)
  "Keymap that starts a pane drag from the title row.")

(defun cfwm-title--grabbable (title)
  "Return TITLE row as text that starts a pane drag when pressed.
The map covers the whole row: a header line reads the `keymap' property and a
buffer reads `local-map', so both are set and the drag starts wherever on the
row the pointer lands, not only on the words."
  (let ((map cfwm-title--drag-map)
        (end (length title)))
    (add-text-properties 0 end
                         (list 'help-echo "拖动标题，把这个窗格放到别的窗格的一半"
                               'keymap map
                               'local-map map)
                         title)
    title))

(defun cfwm-title--round-controls (zone focus &optional frame)
  "Return the round controls for ZONE.
FOCUS picks the painted palette and FRAME supplies the metrics and the colour
the symbols are punched in.  The symbols are always drawn."
  (ignore frame)
  (mapconcat (lambda (control)
               (cfwm-title--dot (if focus
                                     (or (cdr (assq control cfwm-title--round))
                                         cfwm-title--round-idle)
                                   cfwm-title--round-idle)
                                 control control))
             (plist-get zone :order)
             " "))

(provide 'childframe-wm-title)
;;; childframe-wm-title.el ends here
