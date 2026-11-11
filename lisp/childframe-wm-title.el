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

(defcustom childframe-wm-dot-scale 0.62
  "Diameter of a round control as a fraction of the title row's line height.
The dot is an image because no font carries a filled circle with a symbol
punched into it.  Deriving the size from the line height is what makes it sit in
the row like a control: the row's own leading stays visible above and below.
0.62 leaves three pixels of air above and below in a sixteen pixel row."
  :type 'float
  :group 'childframe-wm)

(defun cfw-title--control-pixels (frame)
  "Diameter of one round control in pixels on FRAME."
  (max 6 (round (* (frame-char-height frame) childframe-wm-dot-scale))))

(defvar cfw-title--image-cache (make-hash-table :test #'equal)
  "Round controls already rendered, keyed by their drawing arguments.")

(defun cfw-title--hex6 (colour)
  "Return COLOUR as a #RRGGBB string.
Emacs reports 16 bits per channel on some builds, which no image library
understands; the high byte of each channel is what it means."
  (if (not (and (stringp colour) (> (length colour) 1) (eq (aref colour 0) ?#)))
      "#000000"
    (let ((hex (substring colour 1)))
      (cond
       ((= (length hex) 12)
        (concat "#" (substring hex 0 2) (substring hex 4 6) (substring hex 8 10)))
       ((= (length hex) 3)
        (concat "#" (substring hex 0 1) (substring hex 0 1)
                (substring hex 1 2) (substring hex 1 2)
                (substring hex 2 3) (substring hex 2 3)))
       (t colour)))))

(defun cfw-title--svg (colour symbol punch size)
  "Return the SVG source of one round control.
COLOUR fills the dot, SYMBOL is `close', `minimize', `maximize' or nil, PUNCH
paints the symbol and SIZE is the edge length in pixels."
  (let* ((colour (cfw-title--hex6 colour))
         (punch (cfw-title--hex6 punch))
         (centre (/ size 2.0))
         (arm (* size 0.22))
         (width (max 1.0 (/ size 9.0)))
         (x1 (- centre arm))
         (x2 (+ centre arm))
         (mark (pcase symbol
                 ('close (format "M%.1f %.1f L%.1f %.1f M%.1f %.1f L%.1f %.1f"
                                 x1 x1 x2 x2 x2 x1 x1 x2))
                 ('maximize (format "M%.1f %.1f L%.1f %.1f M%.1f %.1f L%.1f %.1f"
                                    x1 centre x2 centre centre x1 centre x2))
                 ('minimize (format "M%.1f %.1f L%.1f %.1f" x1 centre x2 centre))
                 (_ nil))))
    (concat (format "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\">" size size)
            (format "<circle cx=\"%.1f\" cy=\"%.1f\" r=\"%.1f\" fill=\"%s\"/>"
                    centre centre (- centre (/ width 2.0)) colour)
            (when mark
              (format "<path d=\"%s\" stroke=\"%s\" stroke-width=\"%.1f\" fill=\"none\" stroke-linecap=\"round\"/>" mark punch width))
            "</svg>")))

(defun cfw-title--dot-image (colour symbol punch size)
  "Return the image of one round control, cached by its arguments."
  (let ((key (list colour symbol punch size)))
    (or (gethash key cfw-title--image-cache)
        (puthash key (create-image (cfw-title--svg colour symbol punch size)
                                   'svg t :width size :height size :ascent 'center)
                 cfw-title--image-cache))))

(defun cfw-title--dot (colour symbol punch size control)
  "Return COLOUR's dot as a control of SIZE pixels, with SYMBOL revealed.
PUNCH is the colour the symbol is drawn in; the dot keeps its size whether or
not the symbol is there.  CONTROL names the command a click runs."
  (propertize " " 'display (cfw-title--dot-image colour symbol punch size)
              'cfw-control control))

(defun cfw-title--control-at (frame x)
  "Return the control at pixel X in FRAME's title row, or nil.
The row is laid out in pixels, so the hit test and the drawing cannot disagree.
A displayed image is not text, so the click cannot reach a keymap through the
character: the caller asks this instead."
  (when (eq (cfw-title-system childframe-wm-title-style) 'ns)
    (let* ((lead (frame-char-width frame))
           (size (cfw-title--control-pixels frame))
           (step (+ size cfw-title--gap-pixels)))
      (cl-loop for control in '(close minimize maximize)
               for i from 0
               for start = (+ lead (* i step))
               when (and (>= x start) (< x (+ start size)))
               return control))))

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
FOCUS picks the painted state, HOVER reveals the symbol of each control, and
FRAME supplies the metrics and the colour the symbols are punched in."
  (let* ((frame (or frame (selected-frame)))
         (size (cfw-title--control-pixels frame))
         (punch (or (face-attribute 'header-line :background frame) "black"))
         (gap (cfw-title--space cfw-title--gap-pixels)))
    (mapconcat (lambda (control)
                 (cfw-title--dot (if focus
                                     (or (cdr (assq control cfw-title--round))
                                         cfw-title--round-idle)
                                   cfw-title--round-idle)
                                 (and hover (cdr (assq control cfw-title--round-hover)))
                                 punch size control))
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
