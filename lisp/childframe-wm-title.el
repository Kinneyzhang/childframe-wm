;;; childframe-wm-title.el --- Pane title and tab strip formatting -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: builds each pane's native `tab-line' title/tab strip and computes
;; its cell layout (`cfwm-title--layout') for both rendering (`cfwm-title-string')
;; and pointer hit-testing (`cfwm-title--tab-at').

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-theme)

(declare-function cfwm-surface--refresh-titles "childframe-wm-surface" ())

(defcustom childframe-wm-show-title-bar t
  "When non-nil, render each pane's native `tab-line' title and tab strip."
  :type 'boolean
  :set (lambda (sym val)
         (set-default sym val)
         (when (fboundp 'cfwm-surface--refresh-titles)
           (cfwm-surface--refresh-titles)))
  :group 'childframe-wm)

(defconst cfwm-title--lead " "
  "One-cell left padding aligning the first tab chip with pane fringe padding.")

(defconst cfwm-title--float-lead " ◇ "
  "Leading prefix drawn on a pane individually floated above a tiled workspace.")

(defconst cfwm-title--tab-width 20
  "Maximum character width of one tab name before truncation.")

(defvar cfwm-title--pending nil
  "Where a dragged tab would be inserted, as (FRAME . INDEX), or nil.")

(defun cfwm-title-enabled-p (&optional frame)
  "Return non-nil when FRAME should draw its native `tab-line' title strip."
  (and childframe-wm-show-title-bar
       (display-graphic-p (or frame (selected-frame)))))

(defun cfwm-title--pane-frame (pane &optional frame)
  "Return the display frame for PANE, preferring explicit FRAME."
  (or frame
      (and (framep (cfwm--window-frame pane)) (cfwm--window-frame pane))
      (selected-frame)))

(defun cfwm-title--bar (frame)
  "Return the title-bar background colour of FRAME's cached palette."
  (plist-get (cfwm-theme-cached-palette frame) :bar))

(defun cfwm-title--mix-bar (colour weight &optional frame)
  "Blend WEIGHT of COLOUR over (1 - WEIGHT) of FRAME's title-bar background."
  (let* ((frame (or frame (selected-frame)))
         (bar (or (cfwm-title--bar frame) "#202020")))
    (cfwm-theme--mix-hex colour bar weight colour)))

(defun cfwm-title--floating-badge-p (pane frame)
  "Return non-nil when PANE should show the `◇' floating badge on FRAME."
  (let* ((controller (and (cfwm--live-frame-p frame)
                          (frame-parameter frame 'cfwm-controller)))
         (layout (and controller (cfwm--controller-layout controller))))
    (and (not (eq layout 'floating))
         (cfwm--window-float-flag-p pane))))

(defun cfwm-title--fit-name (name cells)
  "Truncate NAME to CELLS columns while preserving a short file extension."
  (let ((width (string-width name)))
    (cond
     ((<= width cells) name)
     ((<= cells 1) (truncate-string-to-width name cells nil nil "\u2026"))
     (t
      (let* ((dot (and (string-match "\\.\\([^.]\\{1,6\\}\\)\\'" name)
                       (match-beginning 0)))
             (ext (and dot (> dot 0) (substring name dot)))
             (room (- cells (string-width (or ext "")))))
        (if (and ext (> room 2))
            (concat (truncate-string-to-width name room nil nil "\u2026") ext)
          (truncate-string-to-width name cells nil nil "\u2026")))))))

(defun cfwm-title--tab-label (tab &optional frame cells index)
  "Build the focused-pane active chip string for TAB on FRAME within CELLS."
  (let* ((buf (cfwm--tab-buffer tab))
         (live (and (bufferp buf) (buffer-live-p buf)))
         (file (and live (buffer-file-name buf)))
         (modified (and file (buffer-modified-p buf)))
         (read-only (and live (buffer-local-value 'buffer-read-only buf)))
         (limit (or cells cfwm-title--tab-width))
         (badge (if modified "*" ""))
         (name (cfwm-title--fit-name (cfwm--tab-title tab)
                                     (max 1 (- limit (string-width badge)))))
         (palette (cfwm-theme-cached-palette frame))
         (dark (plist-get palette :dark))
         (bar (or (plist-get palette :bar) "#202020"))
         (accent (or (plist-get palette :accent) "#5f91c2"))
         (bg (cfwm-theme--mix-hex accent bar (if dark 0.86 0.92) accent))
         (fg (cfwm-theme--contrast-ink bg 5.5))
         (detail (concat (or file (cfwm--tab-title tab))
                         (when modified " [modified]")
                         (when read-only " [read-only]"))))
    (propertize (format " %s%s " name badge)
                'face (list :inherit 'tab-line
                            :background bg
                            :foreground fg
                            :weight 'bold)
                'pointer 'hand
                'cfwm-hit 'tab
                'cfwm-tab-id (cfwm--tab-id tab)
                'cfwm-tab-index index
                'help-echo (format "%s — Click: switch, drag: reorder/split, middle-click: close, right-click: menu"
                                   detail))))

(defun cfwm-title--restyle-chip (label bg fg &optional weight)
  "Return a copy of chip LABEL painted with BG, FG and optional WEIGHT."
  (propertize (substring-no-properties label)
              'face (list :inherit 'tab-line
                          :background bg
                          :foreground fg
                          :weight (or weight 'normal))
              'pointer 'hand
              'cfwm-hit 'tab
              'cfwm-tab-id (get-text-property 0 'cfwm-tab-id label)
              'cfwm-tab-index (get-text-property 0 'cfwm-tab-index label)
              'help-echo (get-text-property 0 'help-echo label)))

(defun cfwm-title--soft (label frame)
  "Return calm neutral active-tab LABEL for an unfocused pane on FRAME."
  (let* ((palette (cfwm-theme-cached-palette frame))
         (surface (or (plist-get palette :surface) "#282c34"))
         (soft-bg (cfwm-title--mix-bar surface 0.78 frame))
         (fg (cfwm-theme--readable (plist-get palette :ink-muted)
                                   soft-bg cfwm-theme--contrast-small)))
    (cfwm-title--restyle-chip label soft-bg fg 'normal)))

(defun cfwm-title--idle (label frame &optional focus)
  "Return subdued inactive-tab LABEL on FRAME (slightly clearer when FOCUS)."
  (let* ((palette (cfwm-theme-cached-palette frame))
         (bar (or (plist-get palette :bar) "#202020"))
         (surface (or (plist-get palette :surface) bar))
         (dim-bg (if focus (cfwm-title--mix-bar surface 0.35 frame) bar))
         (fg (cfwm-theme--readable (plist-get palette :ink-muted)
                                   dim-bg (if focus cfwm-theme--contrast-small 3.4))))
    (cfwm-title--restyle-chip label dim-bg fg 'normal)))

(defun cfwm-title--select-visible (items active budget)
  "Select a subset of ITEMS fitting BUDGET columns, keeping ACTIVE first."
  (let* ((active-item (or (cl-find active items :key (lambda (it) (plist-get it :id)))
                          (car items)))
         (selected (when active-item (list active-item)))
         (used (if active-item (plist-get active-item :width) 0)))
    (dolist (item items)
      (unless (eq item active-item)
        (let ((w (plist-get item :width)))
          (when (<= (+ used w) budget)
            (push item selected)
            (setq used (+ used w))))))
    (cl-remove-if-not (lambda (item) (memq item selected)) items)))

(defun cfwm-title--layout (pane columns &optional frame)
  "Compute the visible tab strip layout for PANE in COLUMNS cells."
  (let* ((frame (cfwm-title--pane-frame pane frame))
         (usable (max 1 (or columns 80)))
         (lead-str (if (cfwm-title--floating-badge-p pane frame)
                       cfwm-title--float-lead
                     cfwm-title--lead))
         (grip-width (string-width lead-str))
         (cap (max 6 (min cfwm-title--tab-width (/ usable 3))))
         (tabs (cfwm--window-tabs pane))
         (active (cfwm--window-active-tab pane))
         (items (cl-loop for tab in tabs
                         for index from 0
                         for label = (cfwm-title--tab-label tab frame cap index)
                         collect (list :tab tab
                                       :id (cfwm--tab-id tab)
                                       :index index
                                       :label label
                                       :width (string-width label))))
         (total-width (cl-loop for item in items sum (plist-get item :width)))
         (full-budget (max 0 (- usable grip-width)))
         (chosen (if (<= total-width full-budget)
                     items
                   (cfwm-title--select-visible
                    items active (max 0 (- usable grip-width 5)))))
         (hidden (max 0 (- (length items) (length chosen)))))
    (list :columns usable
          :lead lead-str
          :grip-width grip-width
          :cap cap
          :cells chosen
          :hidden hidden
          :tail (when (> hidden 0) (format " +%d " hidden)))))

(defun cfwm-title--tab-at (pane x columns &optional frame)
  "Return (TAB-ID . INDEX) or `overflow' for pixel X in PANE's title row."
  (let* ((frame (cfwm-title--pane-frame pane frame))
         (char (frame-char-width frame))
         (layout (cfwm-title--layout pane columns frame))
         (cursor (* char (plist-get layout :grip-width)))
         (found nil))
    (cl-loop for item in (plist-get layout :cells)
             for width = (* char (plist-get item :width))
             when (and (<= cursor x) (< x (+ cursor width)))
             do (setq found (cons (plist-get item :id) (plist-get item :index)))
             while (not found)
             do (setq cursor (+ cursor width)))
    (or found
        (when-let* ((tail (plist-get layout :tail)))
          (when (and (<= cursor x) (< x (+ cursor (* char (string-width tail)))))
            'overflow)))))

(defun cfwm-title--marker (bar fg)
  "Return a 1-cell vertical insertion marker on BAR with foreground FG."
  (propertize "▏" 'face (list :inherit 'tab-line :background bar :foreground fg)))

(defun cfwm-title--render-cells (cells active focus frame bar marker)
  "Render visible tab CELLS for ACTIVE tab on FRAME with optional drag MARKER."
  (mapconcat
   (lambda (item)
     (let* ((idx (plist-get item :index))
            (id (plist-get item :id))
            (label (plist-get item :label)))
       (concat
        (when (and marker (= marker idx))
          (cfwm-title--marker
           bar (plist-get (get-text-property 0 'face label) :background)))
        (cond
         ((and (eq id active) focus) label)
         ((eq id active) (cfwm-title--soft label frame))
         (t (cfwm-title--idle label frame focus))))))
   cells ""))

(defun cfwm-title-string (window columns &optional focus frame)
  "Return the formatted `tab-line' title strip for WINDOW in COLUMNS cells."
  (let* ((frame (cfwm-title--pane-frame window frame))
         (palette (cfwm-theme-cached-palette frame))
         (bar (cfwm-title--bar frame))
         (layout (cfwm-title--layout window columns frame))
         (usable (plist-get layout :columns))
         (cells (plist-get layout :cells))
         (float-badge (cfwm-title--floating-badge-p window frame))
         (lead (propertize (or (plist-get layout :lead) cfwm-title--lead)
                           'face (list :inherit 'tab-line
                                       :background bar
                                       :foreground (if float-badge
                                                       (plist-get palette :accent)
                                                     (plist-get palette :ink-muted)))
                           'cfwm-hit 'bar
                           'help-echo (if float-badge
                                          "Floating pane — drag title bar to move"
                                        "Drag title bar to move or split pane")))
         (tail (when-let* ((tail-str (plist-get layout :tail)))
                 (propertize tail-str
                             'face (list :inherit 'tab-line
                                         :background bar
                                         :foreground (plist-get palette :ink-muted))
                             'pointer 'hand
                             'cfwm-hit 'overflow
                             'help-echo "Click to pick from hidden tabs")))
         (marker (and (consp cfwm-title--pending)
                      (eq (car cfwm-title--pending) frame)
                      (cdr cfwm-title--pending)))
         (body (cfwm-title--render-cells
                cells (cfwm--window-active-tab window) focus frame bar marker))
         (last-idx (if cells (plist-get (car (last cells)) :index) -1))
         (tail-marker (when (and marker (> marker last-idx))
                        (cfwm-title--marker bar (plist-get palette :accent))))
         (pad-len (max 0 (- usable
                            (string-width lead)
                            (string-width body)
                            (string-width (or tail-marker ""))
                            (string-width (or tail "")))))
         (pad (propertize (make-string pad-len ?\s)
                          'face (list :inherit 'tab-line
                                      :background bar
                                      :foreground (if focus
                                                      (plist-get palette :ink)
                                                    (plist-get palette :ink-muted)))
                          'cfwm-hit 'bar
                          'help-echo "Drag title bar to move or split pane")))
    (concat lead body (or tail-marker "") (or tail "") pad)))

(provide 'childframe-wm-title)
;;; childframe-wm-title.el ends here
