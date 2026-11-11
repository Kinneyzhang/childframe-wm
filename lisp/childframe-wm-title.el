;;; childframe-wm-title.el --- Title bar strings per window system -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the title row is one header line.  This module owns the layout of
;; that row and nothing else, so `cfw-title-string' is a pure function of the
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

(defconst cfw-title--zones
  '((ns  :controls left  :order (close minimize maximize) :gap 0.55)
    (w32 :controls right :order (minimize maximize close) :gap 0)
    (tty :controls none  :order nil :gap 0))
  "Layout of the title row per window system.")

(defconst cfw-title--glyphs
  '((close . "✕") (minimize . "－") (maximize . "□"))
  "Glyph of each caption control in the Windows layout.")

(defconst cfw-title--round
  '((close . "#ff5f57") (minimize . "#febc2e") (maximize . "#28c840"))
  "Colour of each round control on a focused window.")

(defconst cfw-title--round-idle "#6d7378"
  "Colour of the round controls when the window is not focused.")

(defconst cfw-title--caption-hover
  '((close :background "#c42b1c" :foreground "#ffffff"))
  "Hover fill of the Windows caption buttons; only close changes colour.")

(defconst cfw-title--round-hover
  '((close . "⊗") (minimize . "⊖") (maximize . "⊕"))
  "Glyph of each round control while the pointer rests on the control group.
macOS reveals the symbols on hover; a character cell cannot punch a hole in a
filled dot, so the ringed symbol stands in for it.")

(defun cfw-title-system (&optional style)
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

(defun cfw-title-zone (system)
  "Return the layout plist for SYSTEM."
  (or (cdr (assq (cfw-title-system system) cfw-title--zones))
      (cdr (assq 'tty cfw-title--zones))))

(defconst cfw-title--gap-pixels 4
  "Pixels between two round controls.")

(defun cfw-title--button (glyph colour control &optional hover-face)
  "Return GLYPH as the control for CONTROL, painted with COLOUR.
HOVER-FACE paints the control while the pointer rests on it.  The control
carries its own keymap, so a click on it never reaches the frame's header-line
drag handler."
  (propertize glyph
              'face (if colour (list :foreground colour) nil)
              'keymap (let ((map (make-sparse-keymap)))
                        (define-key map [header-line mouse-1]
                                    (cfw-title--command control))
                        map)
              'mouse-face (or hover-face 'highlight)
              'help-echo (cfw-title--label control)))

(defun cfw-title--space (pixels)
  "Return a one-character string that displays PIXELS pixels wide."
  (propertize " " 'display (list 'space :width (/ pixels (float (frame-char-width))))))

(defun cfw-title--cell (glyph pixels &optional face)
  "Return GLYPH centred in a cell PIXELS wide, painted with FACE.
The cell keeps its width whatever glyph it holds, so revealing a symbol on hover
does not move the row."
  (let* ((glyph (if face (propertize glyph 'face face) glyph))
         (width (string-pixel-width glyph))
         (span (max 0 (- pixels width)))
         (left (/ span 2))
         (right (- span left)))
    (concat (and (> left 0) (cfw-title--space left))
            glyph
            (and (> right 0) (cfw-title--space right)))))

(defun cfw-title--title-pixels (title)
  "Return the pixel width of the painted TITLE."
  (string-pixel-width (propertize title 'face 'bold)))

(defun cfw-title--controls-pixels (zone frame)
  "Return the pixel width of ZONE's control group on FRAME, gaps included."
  (+ (* (length (plist-get zone :order)) (cfw-title--control-pixels frame))
     (* (1- (length (plist-get zone :order)))
        (if (eq (plist-get zone :controls) 'left)
            cfw-title--gap-pixels
          0))))

(defconst cfw-title--dot "•"
  "The glyph of a round control at rest.
Every control glyph is one character cell wide, so revealing a symbol on hover
leaves the row exactly where it was.  A wider dot would make the group shrink
when the symbol replaces it.")

(defun cfw-title--control-pixels (frame)
  "Width of one control in pixels on FRAME.
The dot and the symbols are all one cell, whatever the font maps them to."
  (frame-char-width frame))

(defun cfw-title-string (title columns &optional system focus hover frame)
  "Return the title row for TITLE in COLUMNS character cells.
SYSTEM is a layout key or nil for the current one.  FOCUS says whether the
window has the keyboard; macOS greys its round controls when it does not.
HOVER reveals the symbols of the round controls.  FRAME supplies the font
metrics, defaulting to the selected frame.

The row is laid out in pixels, so a control keeps its width when its glyph
changes and a resize moves the title by no more than a pixel."
  (let* ((frame (or frame (selected-frame)))
         (zone (cfw-title-zone system))
         (title-px (cfw-title--title-pixels title))
         (controls-px (cfw-title--controls-pixels zone frame))
         (total-px (* columns (frame-char-width frame)))
         (lead (frame-char-width frame)))
    (pcase (plist-get zone :controls)
      ('left (cfw-title--macos title title-px controls-px total-px lead
                              zone focus hover frame))
      ('right (cfw-title--windows title title-px controls-px total-px lead zone))
      (_ (cfw-title--centred title title-px total-px)))))

(defun cfw-title--pad (span)
  "Return the padding string for SPAN pixels, or nil when empty."
  (and (> span 0) (cfw-title--space span)))

(defun cfw-title--centred (title title-px total-px)
  (concat (or (cfw-title--pad (max 0 (/ (- total-px title-px) 2))) "")
          (propertize title 'face 'bold)))

(defun cfw-title--macos (title title-px controls-px total-px lead zone focus hover frame)
  "Round controls at the left and TITLE centred, the macOS layout."
  (let ((pad (max 0 (- (/ (- total-px title-px) 2) lead controls-px))))
    (concat (cfw-title--space lead)
            (cfw-title--round-controls zone focus hover frame)
            (or (cfw-title--pad pad) "")
            (propertize title 'face 'bold))))

(defun cfw-title--round-controls (zone focus &optional hover frame)
  "Return the round controls for ZONE.
HOVER reveals the symbol of each control on FRAME."
  (let ((gap (cfw-title--space cfw-title--gap-pixels)))
    (mapconcat (lambda (control)
                 (cfw-title--button
                  (cfw-title--cell (if hover
                                       (cdr (assq control cfw-title--round-hover))
                                     cfw-title--dot)
                                   (cfw-title--control-pixels frame))
                  (and focus (or (cdr (assq control cfw-title--round))
                                 cfw-title--round-idle))
                  control))
               (plist-get zone :order)
               gap)))

(defun cfw-title--windows (title title-px controls-px total-px lead zone)
  "TITLE at the left and caption buttons at the right, the Windows layout."
  (let ((pad (max 0 (- total-px lead title-px controls-px lead))))
    (concat (cfw-title--space lead)
            (propertize title 'face 'bold)
            (or (cfw-title--pad pad) "")
            (mapconcat (lambda (control)
                         (cfw-title--button
                          (cdr (assq control cfw-title--glyphs))
                          nil control
                          (cdr (assq control cfw-title--caption-hover))))
                       (plist-get zone :order)
                       ""))))

(defun cfw-title--command (control)
  "Return the command symbol for CONTROL."
  (pcase control
    ('close 'childframe-wm-title-close)
    ('minimize 'childframe-wm-title-minimize)
    ('maximize 'childframe-wm-title-maximize)
    (_ nil)))

(defun cfw-title--label (control)
  "Return the help text for CONTROL."
  (pcase control
    ('close "关闭")
    ('minimize "最小化")
    ('maximize "最大化")
    (_ nil)))

(provide 'childframe-wm-title)
;;; childframe-wm-title.el ends here
