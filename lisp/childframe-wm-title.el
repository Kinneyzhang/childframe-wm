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

(defun cfw-title-string (title columns &optional system focus hover)
  "Return the title row for TITLE in COLUMNS character cells.
SYSTEM is a layout key or nil for the current one.  FOCUS says whether the
window has the keyboard; macOS greys its round controls when it does not.
HOVER says the pointer rests on the control group, which reveals its symbols."
  (let* ((zone (cfw-title-zone system))
         (width (string-width title)))
    (pcase (plist-get zone :controls)
      ('left (cfw-title--macos title width columns zone focus hover))
      ('right (cfw-title--windows title width columns zone))
      (_ (cfw-title--centred title columns)))))

(defun cfw-title--pad (columns width)
  "Character padding that centres a WIDTH-wide title in COLUMNS."
  (max 0 (/ (- columns width) 2)))

(defun cfw-title--centred (title columns)
  (concat (make-string (cfw-title--pad columns (string-width title)) ?\s)
          (propertize title 'face 'bold)))

(defun cfw-title--macos (title width columns zone focus hover)
  "Round controls at the left and TITLE centred, the macOS layout."
  (let* ((order (plist-get zone :order))
         (gap (plist-get zone :gap))
         (rendered (+ (* 1.0 (length order)) (* gap (1- (length order)))))
         ;; The leading space is part of the left offset too.
         (pad (max 1 (round (- (cfw-title--pad columns width) rendered 1)))))
    (concat " " (cfw-title--round-controls zone focus hover)
            (make-string pad ?\s)
            (propertize title 'face 'bold))))

(defun cfw-title--round-controls (zone focus &optional hover)
  "Return the round controls for ZONE.
HOVER reveals the symbol of each control."
  (let ((gap (propertize " " 'display
                         (list 'space :relative-width (plist-get zone :gap)))))
    (mapconcat (lambda (control)
                 (cfw-title--button (if hover
                                        (cdr (assq control cfw-title--round-hover))
                                      "●")
                                    (if focus
                                        (or (cdr (assq control cfw-title--round))
                                            cfw-title--round-idle)
                                      cfw-title--round-idle)
                                    control))
               (plist-get zone :order)
               gap)))

(defun cfw-title--windows (title width columns zone)
  "TITLE at the left and caption buttons at the right, the Windows layout."
  (let* ((buttons (mapconcat (lambda (control)
                               (cfw-title--button (cdr (assq control cfw-title--glyphs))
                                                  nil control
                                                  (cdr (assq control cfw-title--caption-hover))))
                             (plist-get zone :order)
                             ""))
         (pad (max 1 (- columns width (string-width buttons) 1))))
    (concat " " (propertize title 'face 'bold)
            (make-string pad ?\s)
            buttons)))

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
