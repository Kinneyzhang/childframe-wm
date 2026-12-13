;;; childframe-wm-theme.el --- Theme palette derivation and cache -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: derives one WCAG-checked palette from the top-level frame's theme
;; so panes, title bars, tabs, the taskbar, gutters, drag previews, and the
;; input popup share a consistent visual hierarchy across light and dark themes.
;; Also owns the per-top-frame palette cache cleared on theme switches.

;;; Code:

(require 'cl-lib)
(require 'color)
(require 'childframe-wm-record)

(defconst cfwm-theme--contrast-body 7.0
  "Target WCAG contrast ratio for primary text on a surface.")

(defconst cfwm-theme--contrast-small 4.5
  "Target WCAG AA contrast ratio for compact labels and badges.")

(defconst cfwm-theme--contrast-line 1.10
  "Minimum contrast ratio for a pane's 1px outline against its body.")

(defconst cfwm-theme--hues '(38 210 275 150 10 80)
  "Distinct chip hues spread around the colour wheel.")

(defvar cfwm-theme--palettes (make-hash-table :test #'eq)
  "Cached palettes keyed by top-level frame; invalidated on theme change.")

(defun cfwm-theme-clear-cache ()
  "Invalidate all cached frame palettes."
  (clrhash cfwm-theme--palettes))

(defun cfwm-theme--rgb (colour)
  "Return COLOUR as a list of three 0..1 floats, or nil.
Parses hex and `color-name-rgb-alist' directly so batch and terminal sessions
match graphical displays without quantisation."
  (when (stringp colour)
    (cond
     ((string-match "\\`#\\([0-9a-fA-F]+\\)\\'" colour)
      (let* ((hex (match-string 1 colour))
             (width (pcase (length hex) (3 1) (6 2) (9 3) (12 4) (_ 0))))
        (when (> width 0)
          (cl-loop for start from 0 below (length hex) by width
                   collect (/ (string-to-number (substring hex start (+ start width)) 16)
                              (float (1- (ash 1 (* 4 width)))))))))
     ((and (boundp 'color-name-rgb-alist)
           (assoc-string colour color-name-rgb-alist t))
      (let ((entry (assoc-string colour color-name-rgb-alist t)))
        (mapcar (lambda (channel) (/ (float channel) 65535.0))
                (cdr entry))))
     ((display-graphic-p)
      (ignore-errors (color-name-to-rgb colour))))))

(defun cfwm-theme--hex (rgb)
  "Return float RGB triple as a #RRGGBB string."
  (apply #'format "#%02x%02x%02x"
         (mapcar (lambda (channel)
                   (round (* 255 (max 0.0 (min 1.0 channel)))))
                 rgb)))

(defun cfwm-theme--mix (a b weight)
  "Return WEIGHT of RGB list A blended over (1 - WEIGHT) of RGB list B."
  (cl-loop for x in a
           for y in b
           collect (+ (* weight x) (* (- 1 weight) y))))

(defun cfwm-theme--mix-hex (colour-a colour-b weight &optional fallback)
  "Blend WEIGHT of COLOUR-A over (1 - WEIGHT) of COLOUR-B as #RRGGBB.
Returns FALLBACK (or COLOUR-A) when either colour cannot be parsed."
  (let ((a (cfwm-theme--rgb colour-a))
        (b (cfwm-theme--rgb colour-b)))
    (if (and a b)
        (cfwm-theme--hex (cfwm-theme--mix a b weight))
      (or fallback colour-a))))

(defun cfwm-theme--shift (rgb amount)
  "Return RGB with AMOUNT added to every channel, clamped to [0, 1]."
  (mapcar (lambda (channel) (max 0.0 (min 1.0 (+ channel amount)))) rgb))

(defun cfwm-theme--luminance (rgb)
  "Return the WCAG relative luminance of RGB."
  (when rgb
    (cl-destructuring-bind (r g b) rgb
      (cl-labels ((linear (value)
                          (if (<= value 0.03928)
                              (/ value 12.92)
                            (expt (/ (+ value 0.055) 1.055) 2.4))))
        (+ (* 0.2126 (linear r)) (* 0.7152 (linear g)) (* 0.0722 (linear b)))))))

(defun cfwm-theme--ratio (one other)
  "Return the WCAG contrast ratio between RGB lists ONE and OTHER."
  (let ((a (cfwm-theme--luminance one))
        (b (cfwm-theme--luminance other)))
    (/ (+ (max a b) 0.05) (+ (min a b) 0.05))))

(defun cfwm-theme--contrast (one other)
  "Return the WCAG contrast ratio between colours ONE and OTHER, from 1 to 21."
  (let ((a (cfwm-theme--rgb one))
        (b (cfwm-theme--rgb other)))
    (if (and a b) (cfwm-theme--ratio a b) 1.0)))

(defun cfwm-theme--contrast-ink (background &optional target)
  "Return high-contrast black or white ink readable on BACKGROUND."
  (let* ((black (cfwm-theme--contrast "#000000" background))
         (white (cfwm-theme--contrast "#ffffff" background))
         (seed (if (>= black white) "#000000" "#ffffff")))
    (cfwm-theme--readable seed background (or target cfwm-theme--contrast-body))))

(defun cfwm-theme--readable (ink background wanted)
  "Move INK toward black or white until its contrast on BACKGROUND meets WANTED."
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
    (while (and (< (cfwm-theme--ratio current background-rgb) wanted)
                (< weight 1.0))
      (setq weight (min 1.0 (+ weight 0.12))
            current (cfwm-theme--mix target ink-rgb weight)))
    (cfwm-theme--hex current)))

(defun cfwm-theme--lightness (colour delta)
  "Return COLOUR with its HSL lightness shifted by DELTA."
  (let* ((rgb (or (cfwm-theme--rgb colour) '(0.0 0.0 0.0)))
         (hsl (color-rgb-to-hsl (nth 0 rgb) (nth 1 rgb) (nth 2 rgb)))
         (light (max 0.0 (min 1.0 (+ (nth 2 hsl) delta))))
         (out (color-hsl-to-rgb (nth 0 hsl) (nth 1 hsl) light)))
    (cfwm-theme--hex (list (float (nth 0 out))
                           (float (nth 1 out))
                           (float (nth 2 out))))))

(defun cfwm-theme--chip (hue dark)
  "Return a hex chip colour for HUE tuned for DARK or light themes."
  (let ((rgb (color-hsl-to-rgb (/ (float hue) 360.0)
                               (if dark 0.58 0.62)
                               (if dark 0.62 0.44))))
    (cfwm-theme--hex (list (float (nth 0 rgb))
                           (float (nth 1 rgb))
                           (float (nth 2 rgb))))))

(defun cfwm-theme--palette-for (background foreground &optional accent)
  "Return the palette for BACKGROUND and FOREGROUND, using ACCENT when readable."
  (let* ((bg (or (cfwm-theme--rgb background) '(1.0 1.0 1.0)))
         (fg (or (cfwm-theme--rgb foreground) '(0.0 0.0 0.0)))
         (dark (< (cfwm-theme--luminance bg) 0.5))
         (surface (cfwm-theme--hex (cfwm-theme--shift bg (if dark 0.045 0.0))))
         (canvas (cfwm-theme--lightness surface (if dark -0.055 -0.09)))
         (bar (cfwm-theme--lightness surface (if dark -0.03 -0.04)))
         (line (let ((candidate (cfwm-theme--lightness surface (if dark 0.06 -0.055))))
                 (if (>= (cfwm-theme--contrast candidate surface)
                         cfwm-theme--contrast-line)
                     candidate
                   (cfwm-theme--readable candidate surface cfwm-theme--contrast-line))))
         (ink (cfwm-theme--readable (cfwm-theme--hex fg) surface
                                    cfwm-theme--contrast-small))
         (ink-muted (cfwm-theme--readable
                     (cfwm-theme--hex (cfwm-theme--mix fg (cfwm-theme--rgb bar) 0.35))
                     bar cfwm-theme--contrast-small))
         (chips (cl-loop for hue in cfwm-theme--hues
                         collect (cfwm-theme--chip hue dark)))
         (accent-rgb (and accent (cfwm-theme--rgb accent)))
         (accent-hex (and accent-rgb (cfwm-theme--hex accent-rgb)))
         (chosen (or (and accent-hex
                          (let ((readable (cfwm-theme--readable
                                           accent-hex surface
                                           cfwm-theme--contrast-small)))
                            (when (>= (cfwm-theme--contrast readable surface)
                                      cfwm-theme--contrast-small)
                              readable)))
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
  "Return the palette for FRAME, derived from its top-level frame's theme."
  (let* ((source (cfwm--top-frame frame))
         (bg-attr (ignore-errors (face-attribute 'default :background source)))
         (bg-param (frame-parameter source 'background-color))
         (background (or (and (stringp bg-attr) bg-attr)
                         (and (stringp bg-param) bg-param)
                         "#ffffff"))
         (fg-attr (ignore-errors (face-attribute 'default :foreground source)))
         (fg-param (frame-parameter source 'foreground-color))
         (foreground (or (and (stringp fg-attr) fg-attr)
                         (and (stringp fg-param) fg-param)
                         "#000000"))
         (accent (ignore-errors (face-attribute 'link :foreground source t))))
    (cfwm-theme--palette-for background foreground
                             (and (stringp accent) accent))))

(defun cfwm-theme-cached-palette (&optional frame)
  "Return the cached palette for FRAME's top-level frame, computing if needed."
  (let ((source (cfwm--top-frame frame)))
    (or (gethash source cfwm-theme--palettes)
        (puthash source (childframe-wm-palette source) cfwm-theme--palettes))))

(defun cfwm-theme--chip-pair (palette index)
  "Return (COLOUR . INK) for chip INDEX of PALETTE."
  (let* ((chips (plist-get palette :chips))
         (colour (nth (mod index (length chips)) chips)))
    (cons colour (cfwm-theme--contrast-ink colour))))

(defun cfwm-theme--chip-index (name count)
  "Return a stable chip index for NAME among COUNT chips."
  (if (or (null name) (zerop count))
      0
    (mod (cl-loop for char across name sum char) count)))

(provide 'childframe-wm-theme)
;;; childframe-wm-theme.el ends here
