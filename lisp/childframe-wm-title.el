;;; childframe-wm-title.el --- Title bar strings per window system -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the pane's top strip is both its title row and its tab bar,
;; rendered in the pane window's native `tab-line' chrome so it is completely
;; decoupled from buffer text, scrolling, `text-scale-mode', heading faces and
;; line wrapping.  Layout calculation (`cfwm-title--layout') is shared between
;; painting (`cfwm-title-string') and pointer hit-testing (`cfwm-title--tab-at')
;; while direct clicks on `tab-line' also carry text properties (`cfwm-hit',
;; `cfwm-tab-id', `cfwm-tab-index') for exact font-independent hit-testing.
;;
;; No extra grip icon is drawn: dragging a single-tab chip or any blank space
;; on the title bar moves/rearranges the whole pane, while dragging a chip on a
;; multi-tab pane moves/reorders that tab.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-theme)

(declare-function cfwm-surface--palette "childframe-wm-surface" (&optional frame))
(declare-function cfwm--window-tabs "childframe-wm-record" (window))
(declare-function cfwm--window-active-tab "childframe-wm-record" (window))
(declare-function cfwm--window-frame "childframe-wm-record" (window))
(declare-function cfwm--window-floating "childframe-wm-record" (window))
(declare-function cfwm--window-popup "childframe-wm-record" (window))
(declare-function cfwm--controller-layout "childframe-wm" (controller))
(declare-function cfwm--tab-id "childframe-wm-record" (tab))
(declare-function cfwm--tab-title "childframe-wm-record" (tab))
(declare-function cfwm--tab-buffer "childframe-wm-record" (tab))

(defvar childframe-wm-title-style)

(defun cfwm-title-system (&optional style)
  "Resolve STYLE to a layout key: `ns', `w32' or `tty'.
STYLE defaults to `childframe-wm-title-style'.  `auto' derives the key from the
window system so every graphical display (macOS, Windows, X11, PGTK) gets the
tab strip; explicit `ns' or `w32' wins on any platform; nil means no title bar,
which this module reports as `tty'."
  (let ((value (cond (style style)
                     ((boundp 'childframe-wm-title-style)
                      childframe-wm-title-style)
                     (t 'auto))))
    (cond
     ((memq value '(ns w32 tty)) value)
     ((null value) 'tty)
     (t (pcase (window-system)
          ('ns 'ns)
          ('w32 'w32)
          ((pred identity) 'ns)
          (_ (if (eq system-type 'windows-nt) 'w32 'tty)))))))

(defun cfwm-title--bar (frame)
  "Return the colour of FRAME's title bar from its palette."
  (plist-get (cfwm-surface--palette frame) :bar))

(defun cfwm-title--block (title frame)
  "Return (COLOUR . INK) for a tab named TITLE on FRAME.
The colour comes from the frame's palette, so the same tab keeps its hue in a
light theme and in a dark one while the chip itself stays readable."
  (let* ((palette (cfwm-surface--palette frame))
         (count (length (plist-get palette :chips))))
    (childframe-wm-palette-chip palette (childframe-wm-palette-chip-index title count))))

(defun cfwm-title--mix-bar (colour weight &optional frame)
  "Return WEIGHT of COLOUR mixed over (1 - WEIGHT) of FRAME's title-bar colour."
  (let* ((frame (or frame (selected-frame)))
         (background (or (cfwm-title--bar frame) "#202020"))
         (a (cfwm-theme--rgb colour))
         (b (cfwm-theme--rgb background)))
    (if (and a b)
        (cfwm-theme--hex (cfwm-theme--mix a b weight))
      colour)))

(defun cfwm-title--dim (colour &optional frame)
  "Return COLOUR mixed toward FRAME's title-bar background.
A tab that is not the one being shown keeps its own hue, just quieter, so the
strip still says which tabs are there without competing with the active one."
  (cfwm-title--mix-bar colour 0.24 frame))

(defconst cfwm-title--lead " "
  "One-cell left padding aligning the first tab chip with pane fringe padding.")

(defconst cfwm-title--float-lead " ◇ "
  "Leading prefix drawn on a pane individually floated above a tiled workspace.")

(defun cfwm-title--floating-badge-p (pane frame)
  "Return non-nil when PANE should show a floating badge on FRAME."
  (let* ((controller (and (framep frame) (frame-live-p frame)
                          (frame-parameter frame 'cfwm-controller)))
         (layout (and controller (cfwm--controller-layout controller))))
    (and (not (eq layout 'floating))
         (or (cfwm--window-floating pane)
             (cfwm--window-popup pane)))))

(defvar cfwm-title--pending nil
  "Where a dragged tab would be inserted, as (FRAME . INDEX).
The row is rebuilt with a marker at that boundary, because the tabs live inside
one `tab-line' string.")

(defconst cfwm-title--tab-width 20
  "Most characters one tab keeps before its name is truncated.")

(defun cfwm-title--fit-name (name cells)
  "Return NAME cut to CELLS columns, keeping a file's extension visible.
`notes-from-the-meeting.md' cut into the middle of its extension reads as a
different file, so the extension is kept and the stem gives way."
  (let ((width (string-width name)))
    (cond
     ((<= width cells) name)
     ((<= cells 1) (truncate-string-to-width name cells nil nil "\u2026"))
     (t
      (let* ((dot (and (string-match "\\.\\([^.]\\{1,6\\}\\)\\'" name)
                       (match-beginning 0)))
             (ext (and dot (> dot 0) (substring name dot)))
             ;; `truncate-string-to-width' fits the ellipsis within `room' itself
             (room (- cells (string-width (or ext "")))))
        (if (and ext (> room 2))
            (concat (truncate-string-to-width name room nil nil "\u2026") ext)
          (truncate-string-to-width name cells nil nil "\u2026")))))))

(defun cfwm-title--tab-label (tab &optional frame cells index)
  "Return TAB's name on a block, in the ink that reads on it.
CELLS is the widest the name may be: a tab never takes more than its share of
the row, so a long file name cannot push its neighbours out of sight."
  (let* ((buf (cfwm--tab-buffer tab))
         (live (and (bufferp buf) (buffer-live-p buf)))
         (file (and live (buffer-file-name buf)))
         (modified (and file (buffer-modified-p buf)))
         (read-only (and live (buffer-local-value 'buffer-read-only buf)))
         (limit (or cells cfwm-title--tab-width))
         (badge (if modified "*" ""))
         (name (cfwm-title--fit-name (cfwm--tab-title tab)
                                     (max 1 (- limit (string-width badge)))))
         (block (cfwm-title--block (cfwm--tab-title tab) frame))
         (colour (car block))
         (detail (concat (or file (cfwm--tab-title tab))
                         (when modified " [已修改]")
                         (when read-only " [只读]"))))
    (propertize (format " %s%s " name badge)
                'face (list :inherit 'tab-line
                            :background colour
                            :foreground (cdr block)
                            :weight 'bold)
                'pointer 'hand
                'cfwm-hit 'tab
                'cfwm-tab-id (cfwm--tab-id tab)
                'cfwm-tab-index index
                'help-echo (format "%s — 单击切换，拖动重排，中键关闭" detail))))

(defun cfwm-title--soft (label frame)
  "Return active LABEL softly dimmed when its pane does not hold keyboard focus."
  (let* ((face (get-text-property 0 'face label))
         (colour (plist-get face :background))
         (soft-bg (cfwm-title--mix-bar colour 0.72 frame))
         (fg (cdr (childframe-wm-palette-chip (list :chips (list soft-bg)) 0))))
    (propertize (substring-no-properties label)
                'face (list :inherit 'tab-line
                            :background soft-bg
                            :foreground fg
                            :weight 'normal)
                'pointer 'hand
                'cfwm-hit 'tab
                'cfwm-tab-id (get-text-property 0 'cfwm-tab-id label)
                'cfwm-tab-index (get-text-property 0 'cfwm-tab-index label)
                'help-echo (get-text-property 0 'help-echo label))))

(defun cfwm-title--idle (label frame)
  "Return LABEL painted as a tab that is not the one being shown.
The chip keeps a quiet whisper of its hue, and its foreground is checked
against that dimmed chip colour so it always meets WCAG AA (4.5:1) contrast."
  (let* ((face (get-text-property 0 'face label))
         (colour (plist-get face :background))
         (palette (cfwm-surface--palette frame))
         (dim-bg (cfwm-title--dim colour frame))
         (fg (cfwm-theme--readable (plist-get palette :ink-muted)
                                   dim-bg cfwm-theme--contrast-small)))
    (propertize (substring-no-properties label)
                'face (list :inherit 'tab-line
                            :background dim-bg
                            :foreground fg
                            :weight 'normal)
                'pointer 'hand
                'cfwm-hit 'tab
                'cfwm-tab-id (get-text-property 0 'cfwm-tab-id label)
                'cfwm-tab-index (get-text-property 0 'cfwm-tab-index label)
                'help-echo (get-text-property 0 'help-echo label))))

(defun cfwm-title--layout (pane columns &optional frame)
  "Compute the visible tab strip layout for PANE in COLUMNS cells.
The active tab is always kept visible; remaining space is filled with other
tabs in strip order, and tabs that do not fit fold into a `+N' indicator.
Both `cfwm-title-string' and `cfwm-title--tab-at' read this layout so painting
and hit-testing always agree."
  (let* ((frame (or frame
                    (and (framep (cfwm--window-frame pane))
                         (cfwm--window-frame pane))
                    (selected-frame)))
         (usable (max 1 (or columns 80)))
         (lead-str (if (cfwm-title--floating-badge-p pane frame)
                       cfwm-title--float-lead
                     cfwm-title--lead))
         (grip-width (string-width lead-str))
         ;; a tab may take a third of the row at most, so two long names cannot
         ;; crowd out every other tab of the pane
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
         (chosen nil)
         (hidden 0))
    (if (<= total-width full-budget)
        (setq chosen items
              hidden 0)
      (let* ((overflow-budget (max 0 (- usable grip-width 5)))
             (active-item (or (cl-find active items :key (lambda (it) (plist-get it :id)))
                              (car items)))
             (selected (when active-item (list active-item)))
             (used (if active-item (plist-get active-item :width) 0)))
        (dolist (item items)
          (unless (eq item active-item)
            (let ((w (plist-get item :width)))
              (when (<= (+ used w) overflow-budget)
                (push item selected)
                (setq used (+ used w))))))
        ;; keep surviving tabs in their original strip order
        (setq chosen (cl-remove-if-not (lambda (item) (memq item selected)) items)
              hidden (max 0 (- (length items) (length chosen))))))
    (list :columns usable
          :lead lead-str
          :grip-width grip-width
          :cap cap
          :cells chosen
          :hidden hidden
          :tail (when (> hidden 0) (format " +%d " hidden)))))

(defun cfwm-title--tab-at (pane x columns &optional frame)
  "Return (TAB-ID . INDEX) or `overflow' for pixel X in PANE's title row.
PANE is the window record; COLUMNS is the row width in cells.  Hit-testing uses
`cfwm-title--layout' so hidden tabs are never hit and clicking `+N' returns
`overflow'.  Returns nil on leading or trailing blank space."
  (let* ((frame (or frame
                    (and (framep (cfwm--window-frame pane))
                         (cfwm--window-frame pane))
                    (selected-frame)))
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
        (let ((tail (plist-get layout :tail)))
          (when (and tail
                     (<= cursor x)
                     (< x (+ cursor (* char (string-width tail)))))
            'overflow)))))

(defun cfwm-title-string (window columns &optional focus frame)
  "Return the `tab-line' strip for WINDOW in COLUMNS cells.
The strip renders cleanly in the window's native `tab-line' chrome without a
grip icon: left padding aligned with pane body padding, then one chip per
visible tab (vivid and bold on the focused pane, softly muted on idle panes),
and a clickable `+N' indicator when tabs overflow.  Dragging blank bar space
or a solo tab moves/rearranges the whole pane."
  (let* ((frame (or frame
                    (and (framep (cfwm--window-frame window))
                         (cfwm--window-frame window))
                    (selected-frame)))
         (palette (cfwm-surface--palette frame))
         (bar (cfwm-title--bar frame))
         (layout (cfwm-title--layout window columns frame))
         (usable (plist-get layout :columns))
         (active (cfwm--window-active-tab window))
         (cells (plist-get layout :cells))
         (float-badge (cfwm-title--floating-badge-p window frame))
         (lead-str (or (plist-get layout :lead) cfwm-title--lead))
         (lead (propertize lead-str
                           'face (list :inherit 'tab-line
                                       :background bar
                                       :foreground (if float-badge
                                                       (plist-get palette :accent)
                                                     (plist-get palette :ink-muted)))
                           'cfwm-hit 'bar
                           'help-echo (if float-badge
                                          "浮动窗格 — 拖动标题栏移动位置"
                                        "拖动标题栏空白区重排或移动窗格")))
         (tail-str (plist-get layout :tail))
         (tail (when tail-str
                 (propertize tail-str
                             'face (list :inherit 'tab-line
                                         :background bar
                                         :foreground (plist-get palette :ink-muted))
                             'pointer 'hand
                             'cfwm-hit 'overflow
                             'help-echo "点击选择被折叠的标签")))
         (marker (and (consp cfwm-title--pending)
                      (eq (car cfwm-title--pending) frame)
                      (cdr cfwm-title--pending)))
         (body (mapconcat
                (lambda (item)
                  (let* ((idx (plist-get item :index))
                         (id (plist-get item :id))
                         (label (plist-get item :label)))
                    (concat
                     (when (and marker (= marker idx))
                       (propertize "▏"
                                   'face (list :inherit 'tab-line
                                               :background bar
                                               :foreground (plist-get
                                                            (get-text-property 0 'face label)
                                                            :background))))
                     (cond
                      ((and (eq id active) focus) label)
                      ((eq id active) (cfwm-title--soft label frame))
                      (t (cfwm-title--idle label frame))))))
                cells ""))
         (last-shown-index (if cells
                               (plist-get (car (last cells)) :index)
                             -1))
         (tail-marker (and marker (> marker last-shown-index)
                           (propertize "▏"
                                       'face (list :inherit 'tab-line
                                                   :background bar
                                                   :foreground (plist-get palette :accent)))))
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
                          'help-echo "拖动标题栏空白区重排或移动窗格")))
    (concat lead body (or tail-marker "") (or tail "") pad)))

(provide 'childframe-wm-title)
;;; childframe-wm-title.el ends here
