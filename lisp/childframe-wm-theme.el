;;; childframe-wm-theme.el --- The palette every surface reads -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: one palette, derived from the frame's own theme, so the pane body,
;; the title strip, the tabs, the dock, the gutter and the prompt cannot drift
;; apart, and so both a light and a dark theme get surfaces that read.
;;
;; The roles are relative, not fixed colours:
;;
;;   ink         the theme's foreground
;;   canvas      the desk the panes sit on, always darker than a pane
;;   surface     a pane body, lifted off the canvas
;;   bar         the title strip, between the two
;;   line        the one pixel outline, just short of the bar's contrast
;;   ink-muted   a label that is not the current one, still readable
;;   chips       one saturated colour per tab, tuned per palette
;;   accent      the focus colour: the theme's link colour when it reads
;;
;; Contrast is checked, not assumed: the ink on a chip and the muted label on
;; the bar are moved until they reach the ratio the role needs, so a pale theme
;; cannot produce white on white.

;;; Code:

(require 'cl-lib)
(require 'color)

(defconst cfwm-theme--contrast-body 7.0
  "Contrast between a pane's text and its body, the ratio a body of text wants.")

(defconst cfwm-theme--contrast-small 4.5
  "Contrast for a short label, the ratio small text needs.")

(defconst cfwm-theme--contrast-line 1.10
  "Contrast an outline needs against the pane it outlines.
A line carries no text, so it only has to be visible; anything stronger turns
the grid into a cage.")

(defconst cfwm-theme--hues '(38 210 275 150 10 80)
  "One hue per chip, spread around the wheel so neighbours never look alike.")

(defun cfwm-theme--rgb (colour)
  "Return COLOUR as a list of three floats, or nil when it is not a colour.
Hex is parsed here rather than through `color-name-to-rgb': that function
quantises to the colours the frame's display can show, so in batch or on a
terminal every dark hex becomes black and every light one white.  A theme is
data, and moving it through the display would lose the very values the palette
is built from.  Emacs answers face attributes in 3, 6, 9 or 12 digits."
  (when (and (stringp colour) (string-match "\\`#\\([0-9a-fA-F]+\\)\\'" colour))
    (let* ((hex (match-string 1 colour))
           (width (pcase (length hex) (3 1) (6 2) (9 3) (12 4) (_ 0))))
      (when (> width 0)
        (cl-loop for start from 0 below (length hex) by width
                 collect (/ (string-to-number (substring hex start (+ start width)) 16)
                            (float (1- (ash 1 (* 4 width))))))))))

(defun cfwm-theme--hex (rgb)
  "Return RGB as a hex string."
  (apply #'format "#%02x%02x%02x"
         (mapcar (lambda (channel)
                   (round (* 255 (max 0.0 (min 1.0 channel)))))
                 rgb)))

(defun cfwm-theme--mix (a b weight)
  "Return WEIGHT of A over B, both as float lists."
  (cl-loop for x in a
           for y in b
           collect (+ (* weight x) (* (- 1 weight) y))))

(defun cfwm-theme--shift (rgb amount)
  "Return RGB with AMOUNT added to every channel, clamped."
  (mapcar (lambda (channel) (max 0.0 (min 1.0 (+ channel amount)))) rgb))

(defun cfwm-theme--luminance (rgb)
  "Return the relative luminance of RGB, the quantity contrast is defined on."
  (cl-destructuring-bind (r g b) rgb
    (cl-labels ((linear (value)
                        (if (<= value 0.03928)
                            (/ value 12.92)
                          (expt (/ (+ value 0.055) 1.055) 2.4))))
      (+ (* 0.2126 (linear r)) (* 0.7152 (linear g)) (* 0.0722 (linear b))))))

(defun childframe-wm-palette-contrast (one other)
  "Return the contrast ratio between colours ONE and OTHER, from 1 to 21."
  (let ((a (cfwm-theme--luminance (cfwm-theme--rgb one)))
        (b (cfwm-theme--luminance (cfwm-theme--rgb other))))
    (if (or (null a) (null b))
        1.0
      (let ((light (max a b))
            (dark (min a b)))
        (/ (+ light 0.05) (+ dark 0.05))))))

(defun cfwm-theme--ratio (one other)
  "Return the contrast between RGB lists ONE and OTHER."
  (let ((a (cfwm-theme--luminance one))
        (b (cfwm-theme--luminance other)))
    (/ (+ (max a b) 0.05) (+ (min a b) 0.05))))

(defun cfwm-theme--readable (ink background wanted)
  "Return INK moved toward black or white until it reaches WANTED on BACKGROUND.
Whichever of black and white reads better on the background is the direction:
a mid-tone chip takes white ink even in a light theme, which picking the side
by the background's own lightness would get wrong.  A theme's ink is kept
whenever it already passes, so the text colour stays the theme's own."
  (let* ((ink-rgb (or (cfwm-theme--rgb ink) '(0.0 0.0 0.0)))
         (background-rgb (or (cfwm-theme--rgb background) '(1.0 1.0 1.0)))
         (white '(1.0 1.0 1.0))
         (black '(0.0 0.0 0.0))
         (target (if (>= (cfwm-theme--ratio white background-rgb)
                         (cfwm-theme--ratio black background-rgb))
                     white
                   black))
         (weight 0.0)
         (current ink-rgb))
    ;; the walk is expressed as how far INK has travelled to TARGET, so it ends
    ;; at pure black or white when that is what the ratio needs, and it can
    ;; never stop a fraction short the way a fixed number of steps can
    (while (and (< (cfwm-theme--ratio current background-rgb) wanted)
                (< weight 1.0))
      (setq weight (min 1.0 (+ weight 0.12))
            current (cfwm-theme--mix target ink-rgb weight)))
    (cfwm-theme--hex current)))

(defun cfwm-theme--chip (hue dark)
  "Return the chip colour for HUE, tuned for a DARK or light theme.
A dark theme needs a lighter, slightly softer chip; a light theme needs a deeper
one.  Both keep the same hue, so a pane keeps its identity across themes."
  (let ((rgb (color-hsl-to-rgb (/ (float hue) 360.0)
                               (if dark 0.58 0.62)
                               (if dark 0.62 0.44))))
    (cfwm-theme--hex (list (float (nth 0 rgb))
                           (float (nth 1 rgb))
                           (float (nth 2 rgb))))))

(defun childframe-wm-palette-for (background foreground &optional accent)
  "Return the palette for BACKGROUND and FOREGROUND, using ACCENT when it reads."
  (let* ((bg (or (cfwm-theme--rgb background) '(1.0 1.0 1.0)))
         (fg (or (cfwm-theme--rgb foreground) '(0.0 0.0 0.0)))
         (dark (< (cfwm-theme--luminance bg) 0.5))
         ;; the desk is darker than a pane in both palettes: a card lit from
         ;; above sits on something deeper than itself
         (canvas (cfwm-theme--hex (cfwm-theme--shift bg (if dark -0.03 -0.06))))
         (surface (cfwm-theme--hex (cfwm-theme--shift bg (if dark 0.045 -0.0))))
         (bar (cfwm-theme--hex (cfwm-theme--mix (cfwm-theme--rgb surface)
                                                (cfwm-theme--rgb canvas) 0.55)))
         ;; the outline only has to be visible, so it moves away from the pane
         ;; in small steps and stops as soon as it is
         (line (cl-loop with base = (cfwm-theme--rgb surface)
                        with target = (if dark '(1.0 1.0 1.0) '(0.0 0.0 0.0))
                        with step = 0.06
                        with amount = step
                        with found = nil
                        while (and (<= amount 0.60) (not found))
                        for candidate = (cfwm-theme--hex (cfwm-theme--mix target base amount))
                        when (>= (childframe-wm-palette-contrast candidate surface)
                                 cfwm-theme--contrast-line)
                        do (setq found candidate)
                        else do (setq amount (+ amount step))
                        finally return (or found (cfwm-theme--hex
                                                  (cfwm-theme--mix target base 0.2)))))
         (ink (cfwm-theme--hex fg))
         (ink-muted (cfwm-theme--readable
                     (cfwm-theme--hex (cfwm-theme--mix fg (cfwm-theme--rgb bar) 0.35))
                     bar cfwm-theme--contrast-small))
         (chips (cl-loop for hue in cfwm-theme--hues
                         collect (cfwm-theme--chip hue dark)))
         (chosen (or (and accent
                          (>= (childframe-wm-palette-contrast
                               (cfwm-theme--readable accent surface
                                                     cfwm-theme--contrast-small)
                               surface)
                              cfwm-theme--contrast-small)
                          accent)
                     (nth 1 chips))))
    (list :dark dark
          :canvas canvas
          :surface surface
          :bar bar
          :line line
          :ink ink
          :ink-muted ink-muted
          :chips chips
          :accent chosen)))

(defun childframe-wm-palette (&optional frame)
  "Return the palette for FRAME, derived from its own theme.
Reading the frame's faces rather than the selected frame's is what keeps a pane
on a second display, or one opened before a theme change, in its own palette."
  (let* ((frame (or frame (selected-frame)))
         (background (or (ignore-errors (face-attribute 'default :background frame))
                         (frame-parameter frame 'background-color)
                         "#ffffff"))
         (foreground (or (ignore-errors (face-attribute 'default :foreground frame))
                         (frame-parameter frame 'foreground-color)
                         "#000000"))
         (accent (ignore-errors (face-attribute 'link :foreground nil frame))))
    (childframe-wm-palette-for background foreground
                       (and (stringp accent) accent))))

(defun childframe-wm-palette-chip (palette index)
  "Return (COLOUR . INK) for chip INDEX of PALETTE.
The ink is chosen by the chip's own brightness, so a yellow chip takes black
and a blue one takes white without either being hard-coded."
  (let* ((chips (plist-get palette :chips))
         (colour (nth (mod index (length chips)) chips))
         (ink (cfwm-theme--readable (plist-get palette :ink) colour
                                    cfwm-theme--contrast-small)))
    (cons colour ink)))

(defun childframe-wm-palette-chip-index (name count)
  "Return the chip number for NAME among COUNT chips.
The number comes from the name, so a pane keeps its colour while its neighbours
move, which is what makes a colour mean something."
  (if (or (null name) (zerop count))
      0
    (mod (cl-loop for char across name sum char) count)))

(provide 'childframe-wm-theme)
;;; childframe-wm-theme.el ends here
