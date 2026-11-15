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

(defconst cfwm-title--blocks
  '("#e0a33c" "#3f77b5" "#7d5aa6" "#3f8f6b" "#b5533f" "#8a7a3f")
  "One colour per pane, so a row of panes reads as separate cells.")

(defun cfwm-title--block-colour (title)
  "Return the block colour of a pane named TITLE.
The index comes from the name, so a pane keeps its colour for as long as it
keeps its name instead of changing when its neighbours move."
  (nth (mod (cl-loop for char across title sum char) (length cfwm-title--blocks))
       cfwm-title--blocks))

(defun cfwm-title--ink (colour)
  "Return black or white, whichever reads on COLOUR.
The weighting is the eye's, so a bright amber takes black ink while a deeper
blue or purple keeps white ink at the same nominal brightness."
  (let ((rgb (ignore-errors (color-name-to-rgb colour))))
    (if (and rgb (> (+ (* 0.299 (nth 0 rgb))
                       (* 0.587 (nth 1 rgb))
                       (* 0.114 (nth 2 rgb)))
                    0.62))
        "black"
      "white")))

(defun cfwm-title--dim (colour)
  "Return COLOUR mixed halfway to the frame's background.
A pane that does not hold the keyboard keeps its own hue, just quieter, so the
row still says which pane it is."
  (let* ((background (or (face-attribute 'default :background
                                         (selected-frame) t) "#202020"))
         (a (ignore-errors (color-name-to-rgb colour)))
         (b (ignore-errors (color-name-to-rgb background))))
    (if (not (and a b))
        colour
      (apply #'format "#%02x%02x%02x"
             (cl-loop for x in a
                      for y in b
                      collect (round (+ (* 0.85 x) (* 0.15 y))))))))

(defun cfwm-title-string (title columns &optional system focus frame)
  "Return the title row for TITLE in COLUMNS cells.
The row is the pane's name on a coloured block at the left, the way a row of
panes shows which one is which; the rest of the row is blank so the row is
exactly as wide as the pane.  SYSTEM, FOCUS and FRAME are accepted for the
callers that have them and are not needed by this row."
  (ignore system frame)
  (let* ((colour (cfwm-title--block-colour title))
         (colour (if focus colour (cfwm-title--dim colour)))
         (block (propertize (format " %s " title)
                            'face (list :background colour
                                        :foreground (cfwm-title--ink colour)
                                        :weight 'bold)))
         (fill (max 0 (- columns (string-width block)))))
    (cfwm-title--grabbable
     (concat block (make-string fill ?\s)))))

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

(provide 'childframe-wm-title)
;;; childframe-wm-title.el ends here
