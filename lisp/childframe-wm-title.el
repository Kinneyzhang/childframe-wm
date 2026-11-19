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
(declare-function cfwm-surface--palette "childframe-wm-surface" (&optional frame))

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

(declare-function childframe-wm-palette "childframe-wm-surface" (&optional frame))
(declare-function childframe-wm-palette-chip "childframe-wm-theme" (palette index))
(declare-function childframe-wm-palette-chip-index "childframe-wm-theme" (name count))

(defun cfwm-title--block (title frame)
  "Return (COLOUR . INK) for a tab named TITLE on FRAME.
The colour comes from the frame's palette, so the same tab keeps its hue in a
light theme and in a dark one while the chip itself stays readable."
  (let* ((palette (cfwm-surface--palette frame))
         (count (length (plist-get palette :chips))))
    (childframe-wm-palette-chip palette (childframe-wm-palette-chip-index title count))))

(defun cfwm-title--dim (colour &optional frame)
  "Return COLOUR mixed most of the way to FRAME's background.
A tab that is not the one being shown keeps its own hue, just quieter, so the
strip still says which tabs are there without competing with the active one."
  (let* ((frame (or frame (selected-frame)))
         (background (or (ignore-errors (face-attribute 'header-line :background nil frame))
                         (ignore-errors (face-attribute 'default :background nil frame))
                         "#202020"))
         (a (ignore-errors (color-name-to-rgb colour)))
         (b (ignore-errors (color-name-to-rgb background))))
    (if (not (and a b))
        colour
      (apply #'format "#%02x%02x%02x"
             (cl-loop for x in a
                      for y in b
                      collect (round (+ (* 0.72 x) (* 0.28 y))))))))

(defun cfwm-title--bar (frame)
  "Return the colour of FRAME's title bar, one step off the body.
The row has to read as a bar of its own: tabs on a strip that is the same
colour as the text underneath look like text rather than controls."
  (let* ((background (or (ignore-errors (face-attribute 'default :background nil frame))
                         "#303030"))
         (rgb (ignore-errors (color-name-to-rgb background)))
         (light (and rgb (> (apply #'+ rgb) 1.6))))
    (if rgb
        (apply #'format "#%02x%02x%02x"
               (mapcar (lambda (channel)
                         (round (* 255 (max 0.0 (min 1.0
                                                    (+ channel (if light -0.06 0.05)))))))
                       rgb))
      background)))

(declare-function cfwm--window-tabs "childframe-wm-record" (window))
(declare-function cfwm--window-active-tab "childframe-wm-record" (window))
(declare-function cfwm--tab-id "childframe-wm-record" (tab))
(declare-function cfwm--tab-title "childframe-wm-record" (tab))
(declare-function childframe-wm-tab-select "childframe-wm" (controller id tab-id))
(declare-function childframe-wm-tab-close "childframe-wm" (controller id &optional tab-id))
(declare-function cfwm--window-record "childframe-wm" (controller id))
(declare-function cfwm-surface--title-bar "childframe-wm-surface" (&optional frame))
(declare-function cfwm-drag-tab "childframe-wm-drag" (event))

(defconst cfwm-title--grip "\u2261"
  "The handle that moves the whole pane, left of the tabs.
A single-tab pane has almost no blank space beside its tab, so the two drags the
row has to offer need a piece of the row that belongs to neither of them.")

(defun cfwm-title--tab-at (pane x)
  "Return (TAB-ID . INDEX) for the tab at pixel X in PANE's title row.
PANE is the window record, not an Emacs window: the row is drawn from the
record's tabs and measured in the pane's own frame.  INDEX counts from zero
among the tabs that are actually drawn, so a drop can ask where between them the
pointer is.  Returns nil on the grip or on the blank part of the row, which is
where a pane drag starts instead."
  (let* ((tabs (cfwm--window-tabs pane))
         (frame (cfwm--window-frame pane))
         (char (if (framep frame) (frame-char-width frame) (frame-char-width)))
         (cursor (* char (string-width (concat cfwm-title--grip " "))))
         (found nil))
    (cl-loop for tab in tabs
             for index from 0
             for label = (cfwm-title--tab-label tab)
             for width = (* char (string-width label))
             when (and (<= cursor x) (< x (+ cursor width)))
             do (setq found (cons (cfwm--tab-id tab) index))
             while (not found)
             do (setq cursor (+ cursor width)))
    found))

(defvar cfwm-title--tab-map
  (let ((map (make-sparse-keymap)))
    (define-key map [down-mouse-1] #'cfwm-drag-tab)
    (define-key map [mouse-2] #'cfwm-title--tab-close)
    map)
  "Key map that turns a press on a tab into a switch to that tab.")

(defun cfwm-title--tab-press (event)
  "Switch to the tab EVENT pressed.
The tab under the pointer is read from the text property the row was built
with, so the hit test and the drawing cannot disagree."
  (interactive "e")
  (let* ((start (event-start event))
         (window (posn-window start))
         (string (car (posn-string start)))
         (index (cdr (posn-string start)))
         (id (and (stringp string) (get-text-property index 'cfwm-tab-id string)))
         (frame (and (window-live-p window) (window-frame window)))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (pane (and frame (frame-parameter frame 'cfwm-window-id))))
    (when (and id controller pane)
      (childframe-wm-tab-select controller pane id))))

(defun cfwm-title--tab-close (event)
  "Close the tab EVENT pressed, the way a middle click closes a browser tab."
  (interactive "e")
  (let* ((start (event-start event))
         (window (posn-window start))
         (string (car (posn-string start)))
         (index (cdr (posn-string start)))
         (id (and (stringp string) (get-text-property index 'cfwm-tab-id string)))
         (frame (and (window-live-p window) (window-frame window)))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (pane (and frame (frame-parameter frame 'cfwm-window-id))))
    (when (and id controller pane)
      (childframe-wm-tab-close controller pane id))))

(defvar cfwm-title--pending nil
  "Where a dragged tab would be inserted, as (FRAME . INDEX).
The row is rebuilt with a marker at that boundary, because the tabs live inside
one overlay string: a separate overlay cannot be placed between them.")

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
             (room (- cells (1+ (string-width (or ext ""))) 1)))
        (if (and ext (> room 2))
            (concat (truncate-string-to-width name room nil nil "\u2026") ext)
          (truncate-string-to-width name cells nil nil "\u2026")))))))

(defun cfwm-title--tab-label (tab &optional frame cells)
  "Return TAB's name on a block, in the ink that reads on it.
CELLS is the widest the name may be: a tab never takes more than its share of
the row, so a long file name cannot push its neighbours out of sight."
  (let* ((name (cfwm-title--fit-name (cfwm--tab-title tab)
                                    (or cells cfwm-title--tab-width)))
         (block (cfwm-title--block (cfwm--tab-title tab) frame))
         (colour (car block)))
    (propertize (format " %s " name)
                'face (list :background colour
                            :foreground (cdr block)
                            :weight 'bold)
                'cfwm-tab-id (cfwm--tab-id tab)
                'local-map cfwm-title--tab-map
                'help-echo "点一下切到这个标签；中键关掉它")))

(defun cfwm-title--idle (label frame)
  "Return LABEL painted as a tab that is not the one being shown.
The chip keeps its hue and loses its insistence, and the label takes the
palette's muted ink so it stays readable on the title strip in either theme."
  (let* ((face (get-text-property 0 'face label))
         (colour (plist-get face :background))
         (palette (cfwm-surface--palette frame)))
    (propertize (substring-no-properties label)
                'face (list :background (cfwm-title--dim colour frame)
                            :foreground (plist-get palette :ink-muted))
                'cfwm-tab-id (get-text-property 0 'cfwm-tab-id label)
                'local-map cfwm-title--tab-map
                'help-echo "点一下切到这个标签；中键关掉它")))

(defun cfwm-title-string (window columns &optional focus frame)
  "Return the tab row for WINDOW in COLUMNS cells.
The row is the pane's control surface: the grip that moves the pane, then one
block per tab with the active one lit.  Tabs that do not fit fold into a count,
because a tab that silently vanishes is worse than one that is summarised.

The row stops one cell short of COLUMNS: the caller appends a newline, and a
line whose last cell is filled wraps, which puts a blank row under every title."
  (let* ((frame (or frame (window-frame window)))
         (palette (cfwm-surface--palette frame))
         (columns (max 1 (1- columns)))
         (tabs (cfwm--window-tabs window))
         (active (cfwm--window-active-tab window))
         (grip (propertize (concat cfwm-title--grip " ")
                           'face (if focus
                                     (list :foreground (plist-get palette :ink))
                                   'cfwm-title-punch)))
         (budget (max 0 (- columns (string-width grip) 5)))
         ;; a tab may take a third of the row at most, so two long names cannot
         ;; crowd out every other tab of the pane
         (cap (max 6 (min cfwm-title--tab-width (/ columns 3))))
         (used 0)
         (shown nil)
         (hidden 0))
    (dolist (tab tabs)
      (let* ((label (cfwm-title--tab-label tab frame cap))
             (width (string-width label)))
        (if (and (zerop hidden) (<= (+ used width) budget))
            (progn (push (cons (cfwm--tab-id tab) label) shown)
                   (setq used (+ used width)))
          (setq hidden (1+ hidden)))))
    (let* ((cells (nreverse shown))
           (tail (when (> hidden 0)
                   (propertize (format " +%d " hidden)
                               'face (list :background (plist-get palette :bar)
                                           :foreground (plist-get palette :ink-muted)))))
           (marker (and (consp cfwm-title--pending)
                        (eq (car cfwm-title--pending) frame)
                        (cdr cfwm-title--pending)))
           (body (let ((index 0))
                   (mapconcat (lambda (cell)
                                (prog1
                                    (concat (when (and marker (= marker index))
                                              (propertize "▏"
                                                          'face (list
                                                                 :background
                                                                 (cfwm-title--bar frame)
                                                                 :foreground
                                                                 (plist-get
                                                                  (get-text-property
                                                                   0 'face (cdr cell))
                                                                  :background))))
                                            (if (eq (car cell) active)
                                                (cdr cell)
                                              (cfwm-title--idle (cdr cell) frame)))
                                  (setq index (1+ index))))
                              cells "")))
           (tail-marker (and marker (>= marker (length cells))
                             (propertize "▏" 'face (list :background
                                                         (cfwm-title--bar frame)
                                                         :foreground "gray70")))))
      (cfwm-title--grabbable
       ;; the row face is *appended*, not written over: a single `propertize'
       ;; across the whole row would replace the chips' own faces and the tabs
       ;; would come out as plain text on the strip.  Appending keeps the chip
       ;; as the more specific face and still paints the padding and the
       ;; newline, which has to carry the face or the last cell of the row shows
       ;; the frame's own background as a stray light block.
       (let* ((palette (cfwm-surface--palette frame))
              (text (concat grip
                            body
                            (or tail-marker "")
                            (or tail "")
                            (make-string (max 0 (- columns
                                                   (string-width grip)
                                                   (string-width body)
                                                   (string-width (or tail-marker ""))
                                                   (string-width (or tail ""))))
                                         ?\s)
                            "\n")))
         (add-face-text-property 0 (length text)
                                 (list :background (cfwm-title--bar frame)
                                       :foreground (if focus
                                                       (plist-get palette :ink)
                                                     (plist-get palette :ink-muted))
                                       :extend t)
                                 t text)
         text)))))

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
