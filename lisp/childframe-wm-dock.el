;;; childframe-wm-dock.el --- Three-zone top-bar taskbar for childframe-wm -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: adaptive top-bar taskbar rendered in Emacs's `tab-bar'.
;;
;; - Standalone 3-zone mode (when the dock enabled `tab-bar-mode' and no extra
;;   native Emacs tabs exist): numbered accent workspaces left, active panes
;;   optically centred with `+N ▾' overflow menu, outlined toolbar controls &
;;   home toggle right.
;; - Coexist mode (when native `tab-bar-mode' is already active, multiple native
;;   tabs exist, or custom `tab-bar-format' widgets are present): preserves
;;   native tabs on the left and aligns a compact hierarchy on the right:
;;   `[1:main ▾] › panes │ controls'.
;;
;; All left clicks dispatch on `mouse-1' release (tolerating slight
;; `drag-mouse-1' jitter), middle clicks close/delete/balance, and right clicks
;; open native context menus.

;;; Code:

(require 'cl-lib)
(require 'tab-bar)
(require 'childframe-wm-record)
(require 'childframe-wm-theme)
(require 'childframe-wm-core)
(require 'childframe-wm-undo)
(require 'childframe-wm-commands)
(require 'childframe-wm-minibuffer)

(declare-function cfwm-surface--theme-changed "childframe-wm-surface" (&rest _))

;;;; Faces

(defface cfwm-dock-entry '((t :inherit tab-bar))
  "An open, unfocused pane pill in the active workspace."
  :group 'childframe-wm)

(defface cfwm-dock-entry-focused '((t :inherit tab-bar-tab :weight bold))
  "The currently focused pane pill in the active workspace."
  :group 'childframe-wm)

(defface cfwm-dock-entry-minimized '((t :inherit (tab-bar shadow) :slant italic :underline nil))
  "A minimized pane pill in the active workspace."
  :group 'childframe-wm)

(defface cfwm-dock-entry-overflow '((t :inherit (tab-bar shadow)))
  "The clickable `+N ▾' overflow dropdown pill for folded panes."
  :group 'childframe-wm)

(defface cfwm-dock-ws-active '((t :inherit tab-bar-tab :weight bold))
  "The active workspace pill."
  :group 'childframe-wm)

(defface cfwm-dock-ws-inactive '((t :inherit tab-bar))
  "An inactive workspace pill."
  :group 'childframe-wm)

(defface cfwm-dock-layout '((t :inherit tab-bar))
  "The layout split-button control in `tiled' mode."
  :group 'childframe-wm)

(defface cfwm-dock-layout-floating '((t :inherit tab-bar :weight semibold))
  "The layout split-button control in global `floating' mode."
  :group 'childframe-wm)

(defface cfwm-dock-home '((t :inherit tab-bar))
  "The home toggle button while panes are visible."
  :group 'childframe-wm)

(defface cfwm-dock-home-active '((t :inherit tab-bar :weight bold))
  "The home toggle button while panes are parked at home."
  :group 'childframe-wm)

(defface cfwm-dock-separator '((t :inherit (tab-bar shadow)))
  "Subtle vertical divider between dock sections."
  :group 'childframe-wm)

;;;; Metrics and state

(defvar cfwm-dock--owns-tab-bar)

(defcustom childframe-wm-dock-style 'auto
  "How `childframe-wm-mode' integrates the on-demand taskbar with `tab-bar'.
`auto' (default) uses the three-zone standalone bar when `childframe-wm'
enabled `tab-bar-mode' itself, only one native tab exists, and `tab-bar-format'
contains no extra custom items; otherwise it coexists on the right.
`standalone' uses the three-zone bar whenever at most one native tab exists
(yielding automatically when multiple native tabs are open).
`coexist' always preserves the user's `tab-bar-format' and aligns the taskbar
on the right.
nil disables the top taskbar completely (falling back to the mode-line layout
indicator)."
  :type '(choice (const :tag "Automatic" auto)
                 (const :tag "Standalone 3-zone bar" standalone)
                 (const :tag "Always coexist on right" coexist)
                 (const :tag "Disabled" nil))
  :set (lambda (sym val)
         (set-default sym val)
         (when (fboundp 'cfwm-dock-sync)
           (cfwm-dock-sync 'remount))
         (force-mode-line-update t))
  :group 'childframe-wm)

(defcustom childframe-wm-home-label "Home"
  "Display label shown on the taskbar's home toggle button."
  :type 'string
  :group 'childframe-wm)

(defconst cfwm-dock--stock-tab-bar-items
  '(tab-bar-format-history
    tab-bar-format-tabs
    tab-bar-format-tabs-groups
    tab-bar-separator
    tab-bar-format-add-tab
    tab-bar-format-align-right)
  "Built-in `tab-bar-format' items that do not add extra user widgets.")

(defconst childframe-wm-dock--title-width 16
  "Characters of a pane title kept before truncation.")

(defconst childframe-wm-dock--add-tab-width 3
  "Cells reserved for the native tab bar's add button.")

(defconst childframe-wm-dock--tab-cells 18
  "Cells reserved per native tab in coexist mode.")

(defconst cfwm-dock--zone-gap-cells 2
  "Minimum character-cell gap between zones in standalone 3-zone mode.")

(defvar cfwm-dock--owns-tab-bar nil
  "Non-nil when the dock enabled `tab-bar-mode' itself.")

(defvar cfwm-dock--added-align-right nil
  "Non-nil when the dock inserted `tab-bar-format-align-right' in coexist mode.")

(defvar cfwm-dock--saved-tab-bar-format nil
  "Original `tab-bar-format' saved before entering standalone 3-zone mode.")

(defvar cfwm-dock--standalone-active nil
  "Non-nil when `tab-bar-format' currently holds the 3-zone standalone layout.")

(defvar cfwm-dock--pressed nil
  "Target plist captured on `down-mouse-1' until `mouse-1' completes.")

(defvar cfwm-dock--consumed-mouse-3 nil
  "Non-nil when `down-mouse-3' opened a dock menu so `mouse-3' is ignored.")

;;;; Styling

(defun cfwm-dock--bar-background (frame palette)
  "Return the effective tab-bar background on FRAME, falling back to PALETTE."
  (let ((tb (and (cfwm--live-frame-p frame) (face-background 'tab-bar frame t))))
    (if (and (stringp tb) (cfwm-theme--rgb tb)) tb (plist-get palette :bar))))

(defun cfwm-dock--set-face (face bg fg &optional weight slant underline box)
  "Apply styling attributes BG, FG, WEIGHT, SLANT, UNDERLINE, BOX to FACE."
  (set-face-attribute face nil
                      :inherit 'tab-bar
                      :background bg
                      :foreground fg
                      :weight (or weight 'normal)
                      :slant (or slant 'normal)
                      :underline underline
                      :box box))

(defun cfwm-dock--restyle (&optional frame)
  "Align all dock faces with FRAME's current theme palette.
Three semantic roles stay visually distinct in every theme:
- Active workspace: solid vivid accent badge with inverted ink, no underline.
- Focused pane: neutral elevated card with bold ink and bottom accent underline.
- Layout & home controls: transparent bar background with hairline border."
  (let* ((top (cfwm--top-frame (or frame (selected-frame))))
         (palette (cfwm-theme-cached-palette (and (cfwm--live-frame-p top) top)))
         (dark (plist-get palette :dark))
         (bar-bg (cfwm-dock--bar-background top palette))
         (surface (plist-get palette :surface))
         (line (plist-get palette :line))
         (ink (plist-get palette :ink))
         (muted (plist-get palette :ink-muted))
         (accent (plist-get palette :accent))
         ;; Role 1 (Workspace): vivid solid accent badge, unmistakable hue vs neutral card
         (ws-bg (cfwm-theme--mix-hex accent bar-bg (if dark 0.86 0.92) accent))
         (ws-fg (cfwm-theme--contrast-ink ws-bg 5.5))
         ;; Role 2 (Pane): only neutral raised card + bottom underline in the bar
         (pill-bg (if (and (cfwm-theme--rgb surface) (cfwm-theme--rgb bar-bg))
                      (let ((lifted (cfwm-theme--lightness bar-bg (if dark 0.08 -0.07))))
                        (if (> (cfwm-theme--contrast surface bar-bg)
                               (cfwm-theme--contrast lifted bar-bg))
                            surface lifted))
                    surface))
         (pill-fg (cfwm-theme--readable ink pill-bg 4.5))
         (entry-fg (cfwm-theme--readable
                    (cfwm-theme--mix-hex ink muted 0.80 ink) bar-bg 4.5))
         (open-line (cfwm-theme--mix-hex muted bar-bg (if dark 0.48 0.42) line))
         (min-fg (cfwm-theme--readable
                  (cfwm-theme--mix-hex muted bar-bg (if dark 0.72 0.78) muted)
                  bar-bg 3.0))
         ;; Role 3 (Controls & dividers): transparent bar-bg + legible hairline border
         (muted-fg (cfwm-theme--readable muted bar-bg 4.5))
         (accent-fg (cfwm-theme--readable accent bar-bg 4.5))
         (ctrl-border (cfwm-theme--readable
                       (cfwm-theme--mix-hex muted bar-bg (if dark 0.60 0.55) line)
                       bar-bg 2.2))
         (sep-fg (cfwm-theme--readable
                  (cfwm-theme--mix-hex muted bar-bg (if dark 0.80 0.75) muted)
                  bar-bg 3.2))
         (ctrl-box `(:line-width (-1 . -1) :color ,ctrl-border))
         (accent-box `(:line-width (-1 . -1) :color ,accent-fg)))
    (dolist (spec
             `((cfwm-dock-entry           ,bar-bg ,entry-fg normal normal
                                          (:color ,open-line :position t) nil)
               (cfwm-dock-entry-focused   ,pill-bg ,pill-fg bold normal
                                          (:color ,accent :position t) nil)
               (cfwm-dock-entry-minimized ,bar-bg ,min-fg normal italic nil nil)
               (cfwm-dock-entry-overflow  ,bar-bg ,muted-fg normal normal nil ,ctrl-box)
               (cfwm-dock-ws-active       ,ws-bg ,ws-fg bold normal nil nil)
               (cfwm-dock-ws-inactive     ,bar-bg ,muted-fg normal normal nil nil)
               (cfwm-dock-layout          ,bar-bg ,entry-fg normal normal nil ,ctrl-box)
               (cfwm-dock-layout-floating ,bar-bg ,accent-fg bold normal nil ,accent-box)
               (cfwm-dock-home            ,bar-bg ,muted-fg normal normal nil nil)
               (cfwm-dock-home-active     ,bar-bg ,accent-fg bold normal nil ,accent-box)
               (cfwm-dock-separator       ,bar-bg ,sep-fg normal normal nil nil)))
      (apply #'cfwm-dock--set-face spec))))

;;;; Lookup and layout measurement

(defun cfwm-dock--frame ()
  "Return the top-level frame whose tab bar is being formatted."
  (or (frame-parent (selected-frame)) (selected-frame)))

(defun cfwm-dock--zone-gap (frame)
  "Return the minimum pixel gap separating dock zones on FRAME."
  (* cfwm-dock--zone-gap-cells (max 1 (frame-char-width frame))))

(defun cfwm-dock--controller (&optional frame)
  "Return the live controller attached to top-level FRAME."
  (let ((frame (or frame (cfwm-dock--frame))))
    (or (and (cfwm--live-frame-p frame)
             (frame-parameter frame 'cfwm-controller))
        (and (boundp 'childframe-wm-default-controller)
             childframe-wm-default-controller
             (let ((owner (cfwm--controller-parent childframe-wm-default-controller)))
               (or (null owner) (not (cfwm--live-frame-p owner)) (eq owner frame)))
             childframe-wm-default-controller))))

(defun cfwm-dock--active-controllers ()
  "Return live controllers bound to any top-level frame or default controller."
  (let ((found nil))
    (dolist (frame (frame-list))
      (when (and (cfwm--live-frame-p frame) (not (frame-parent frame)))
        (when-let* ((ctrl (cfwm-dock--controller frame)))
          (when (cfwm--controller-p ctrl)
            (cl-pushnew ctrl found :test #'eq)))))
    (when (and (boundp 'childframe-wm-default-controller)
               (cfwm--controller-p childframe-wm-default-controller))
      (cl-pushnew childframe-wm-default-controller found :test #'eq))
    found))

(defun cfwm-dock--has-panes-p ()
  "Return non-nil when any active controller currently manages at least one pane."
  (cl-some (lambda (controller)
             (> (hash-table-count (cfwm--controller-windows controller)) 0))
           (cfwm-dock--active-controllers)))

(defun cfwm-dock--has-custom-tab-bar-p (items)
  "Return non-nil when `tab-bar-format' ITEMS contains custom user widgets."
  (cl-some (lambda (item)
             (not (memq item cfwm-dock--stock-tab-bar-items)))
           items))

(defun cfwm-dock--yield-to-native-p (frame)
  "Return non-nil when standalone 3-zone mode should yield to native tab bar."
  (or (eq childframe-wm-dock-style 'coexist)
      (> (length (ignore-errors (tab-bar-tabs frame))) 1)))

(defun cfwm-dock--standalone-p (&optional frame)
  "Return non-nil when the dock owns the full top bar on FRAME."
  (let ((frame (or frame (cfwm-dock--frame))))
    (and cfwm-dock--standalone-active
         (not (cfwm-dock--yield-to-native-p frame)))))

(defun cfwm-dock--split-saved-format ()
  "Split `cfwm-dock--saved-tab-bar-format' around `tab-bar-format-align-right'."
  (let* ((saved (or cfwm-dock--saved-tab-bar-format
                    '(tab-bar-format-tabs tab-bar-format-add-tab)))
         (pos (cl-position 'tab-bar-format-align-right saved)))
    (if pos
        (cons (cl-subseq saved 0 pos) (cl-subseq saved (1+ pos)))
      (cons saved nil))))

(defun cfwm-dock--eval-format-items (items)
  "Evaluate saved `tab-bar-format' ITEMS into a flat list of menu-item entries."
  (cl-loop for item in items
           append
           (cond
            ((eq item 'tab-bar-format-align-right) nil)
            ((functionp item)
             (let ((res (ignore-errors (funcall item))))
               (cond ((and (consp res) (eq (nth 1 res) 'menu-item)) (list res))
                     ((listp res) res)
                     (t nil))))
            ((and (consp item) (eq (nth 1 item) 'menu-item)) (list item))
            ((and (symbolp item) (boundp item) (stringp (symbol-value item)))
             (list (list item 'menu-item (symbol-value item) #'ignore)))
            (t nil))))

(defun cfwm-dock--width (entries)
  "Return the pixel width of tab-bar ENTRIES."
  (apply #'+ 0 (mapcar (lambda (entry)
                         (let ((label (nth 2 entry)))
                           (if (stringp label)
                               (if (display-graphic-p)
                                   (string-pixel-width label)
                                 (* (frame-char-width) (string-width label)))
                             0)))
                       entries)))

(defun cfwm-dock--reserved-width (frame)
  "Return the pixel width reserved for native Emacs tabs on FRAME."
  (* (frame-char-width frame)
     (+ childframe-wm-dock--add-tab-width
        (* childframe-wm-dock--tab-cells
           (length (ignore-errors (tab-bar-tabs frame)))))))

(defun cfwm-dock--entry-workspace (entry)
  "Return the workspace symbol stored on dock ENTRY, or nil."
  (let ((label (nth 2 entry)))
    (and (stringp label) (> (length label) 0)
         (get-text-property 0 'cfwm-workspace label))))

(defun cfwm-dock--workspace-windows (controller workspace)
  "Return CONTROLLER's windows in WORKSPACE in stable creation order."
  (seq-filter (lambda (w) (eq (cfwm--window-workspace w) workspace))
              (cfwm--stable-windows controller)))

(defun cfwm-dock--menu-pane-label (window)
  "Return a plain-text menu label describing WINDOW's title and state."
  (concat (when (cfwm--window-float-flag-p window) "◇ ")
          (cfwm--window-title window)
          (when (eq (cfwm--window-state window) 'minimized) " (minimized)")))

(defun cfwm-dock--spacer (&optional key width)
  "Return a seamless blank spacer entry of WIDTH spaces (default 1)."
  (list (or key 'cfwm-dock-spacer) 'menu-item
        (propertize (make-string (or width 1) ?\s)
                    'face 'cfwm-dock-ws-inactive
                    'cfwm-dock t
                    'cfwm-dock-kind 'blank)
        #'ignore))

(defun cfwm-dock--separator (&optional key glyph)
  "Return a visible divider entry named KEY displaying GLYPH (default `│')."
  (list (or key 'cfwm-dock-separator) 'menu-item
        (propertize (format " %s " (or glyph "│"))
                    'face 'cfwm-dock-separator
                    'cfwm-dock t
                    'cfwm-dock-kind 'blank)
        #'ignore))

(defun cfwm-dock--intersperse (entries prefix)
  "Insert 1-space seamless gaps between ENTRIES with unique keys from PREFIX."
  (let ((out nil) (idx 0))
    (dolist (entry entries)
      (when out
        (setq idx (1+ idx))
        (push (cfwm-dock--spacer (intern (format "%s-%d" prefix idx)) 1) out))
      (push entry out))
    (nreverse out)))

;;;; Building dock zones

(defun cfwm-dock--workspace-index (controller workspace)
  "Return the 1-based position of WORKSPACE in CONTROLLER."
  (1+ (or (cl-position workspace (cfwm--controller-workspaces controller)) 0)))

(defun cfwm-dock--workspace-items (controller)
  "Return numbered workspace badges for CONTROLLER plus the `+' creation button."
  (let ((active (cfwm--controller-active controller))
        (idx 0))
    (append
     (mapcar (lambda (workspace)
               (setq idx (1+ idx))
               (let ((count (length (cfwm-dock--workspace-windows controller workspace))))
                 (list (intern (format "cfwm-dock-ws-%s" workspace))
                       'menu-item
                       (propertize (format " %d:%s " idx workspace)
                                   'face (if (eq workspace active)
                                             'cfwm-dock-ws-active
                                           'cfwm-dock-ws-inactive)
                                   'pointer 'hand
                                   'cfwm-dock t
                                   'cfwm-dock-kind 'workspace
                                   'cfwm-controller controller
                                   'cfwm-workspace workspace)
                       #'ignore
                       :help (format "Workspace %d: %s (%d pane%s) — Left-click: switch, middle-click: delete, right-click: menu"
                                     idx workspace count (if (= count 1) "" "s")))))
             (cfwm--controller-workspaces controller))
     (list (list 'cfwm-dock-ws-add 'menu-item
                 (propertize " + "
                             'face 'cfwm-dock-ws-inactive
                             'pointer 'hand
                             'cfwm-dock t
                             'cfwm-dock-kind 'ws-add
                             'cfwm-controller controller)
                 #'ignore
                 :help "Create a new workspace")))))

(defun cfwm-dock--workspace-switcher-entry (controller)
  "Return the compact accent workspace selector `[N:name ▾]' for coexist mode."
  (let* ((active (cfwm--controller-active controller))
         (idx (cfwm-dock--workspace-index controller active))
         (total (length (cfwm--controller-workspaces controller)))
         (panes (length (cfwm-dock--workspace-windows controller active))))
    (list 'cfwm-dock-ws-switcher 'menu-item
          (propertize (format " %d:%s ▾ " idx active)
                      'face 'cfwm-dock-ws-active
                      'pointer 'hand
                      'cfwm-dock t
                      'cfwm-dock-kind 'ws-switcher
                      'cfwm-controller controller
                      'cfwm-workspace active)
          #'ignore
          :help (format "Workspace %d: %s (%d pane%s, %d workspace%s) — Click: switch or manage workspaces"
                        idx active panes (if (= panes 1) "" "s")
                        total (if (= total 1) "" "s")))))

(defun cfwm-dock--pane-entry (controller window)
  "Return the flat pill entry for WINDOW of CONTROLLER."
  (let* ((id (cfwm--window-id window))
         (title (cfwm--window-title window))
         (minimized (eq (cfwm--window-state window) 'minimized))
         (focused (and (not (cfwm--home-active-p controller))
                       (not minimized)
                       (eq id (cfwm--focused controller))))
         (floating (and (eq (cfwm--controller-layout controller) 'tiled)
                        (cfwm--window-float-flag-p window)))
         (tabs-n (length (cfwm--window-tabs window)))
         (name (truncate-string-to-width title childframe-wm-dock--title-width nil nil "…"))
         (prefix (if (and (not minimized) floating) "◇ " ""))
         (suffix (if (> tabs-n 1) (format "·%d" tabs-n) ""))
         (face (cond (minimized 'cfwm-dock-entry-minimized)
                     (focused 'cfwm-dock-entry-focused)
                     (t 'cfwm-dock-entry)))
         (state (cond (minimized "minimized") (floating "floating")
                      (focused "focused") (t "open")))
         (hint (cond (minimized "restore") (focused "minimize") (t "focus"))))
    (list (intern (format "cfwm-dock-%s" id))
          'menu-item
          (propertize (format " %s%s%s " prefix name suffix)
                      'face face
                      'pointer 'hand
                      'cfwm-dock t
                      'cfwm-dock-kind 'pane
                      'cfwm-controller controller
                      'cfwm-window-id id)
          #'ignore
          :help (format "%s (%s) — Left-click: %s, middle-click: close, right-click: menu" title state hint))))

(defun cfwm-dock--overflow-entry (controller hidden-ids)
  "Return a clickable `+N ▾' pill for HIDDEN-IDS of CONTROLLER."
  (list 'cfwm-dock-overflow 'menu-item
        (propertize (format " +%d ▾ " (length hidden-ids))
                    'face 'cfwm-dock-entry-overflow
                    'pointer 'hand
                    'cfwm-dock t
                    'cfwm-dock-kind 'overflow
                    'cfwm-controller controller
                    'cfwm-overflow-ids hidden-ids)
        #'ignore
        :help (format "%d more pane%s (click to list)"
                      (length hidden-ids)
                      (if (= (length hidden-ids) 1) "" "s"))))

(defun cfwm-dock--fit-panes (controller windows budget)
  "Fit pane pills from WINDOWS into BUDGET pixels, folding overflow into `+N ▾'."
  (when (and windows (> budget 0))
    (let* ((all (mapcar (lambda (w) (cons (cfwm--window-id w)
                                          (cfwm-dock--pane-entry controller w)))
                        windows))
           (gap-w (cfwm-dock--width (list (cfwm-dock--spacer 'cfwm-dock-pane-gap 1))))
           (full-w (+ (cfwm-dock--width (mapcar #'cdr all))
                      (* gap-w (max 0 (1- (length all)))))))
      (if (<= full-w budget)
          (cfwm-dock--intersperse (mapcar #'cdr all) 'cfwm-dock-pgap)
        (let* ((recent (cfwm--controller-stack controller))
               (ranked (sort (copy-sequence windows)
                             (lambda (a b)
                               (< (or (cl-position (cfwm--window-id a) recent) most-positive-fixnum)
                                  (or (cl-position (cfwm--window-id b) recent) most-positive-fixnum)))))
               (ov-w (cfwm-dock--width (list (cfwm-dock--overflow-entry controller '(w0)))))
               (pane-budget (max 0 (- budget ov-w gap-w)))
               (kept-ids nil) (used 0))
          (dolist (win ranked)
            (let* ((id (cfwm--window-id win))
                   (w (+ (cfwm-dock--width (list (cdr (assq id all))))
                         (if kept-ids gap-w 0))))
              (when (<= (+ used w) pane-budget)
                (push id kept-ids)
                (setq used (+ used w)))))
          (let* ((shown (cl-loop for p in all when (memq (car p) kept-ids) collect (cdr p)))
                 (hidden (cl-loop for p in all unless (memq (car p) kept-ids) collect (car p)))
                 (with-gaps (cfwm-dock--intersperse shown 'cfwm-dock-pgap)))
            (if hidden
                (append with-gaps
                        (when with-gaps (list (cfwm-dock--spacer 'cfwm-dock-ov-gap 1)))
                        (list (cfwm-dock--overflow-entry controller hidden)))
              with-gaps)))))))

(defun cfwm-dock--control-items (controller)
  "Return the right-zone controls: outlined layout split button and ghost home."
  (let* ((layout (cfwm--controller-layout controller))
         (name (cfwm--layout-label layout))
         (glyph (if (eq layout 'floating) "◇ " "⊞ "))
         (label (if (string-match-p "\\`[[:alnum:]]" name)
                    (concat glyph name)
                  name))
         (lface (if (eq layout 'floating) 'cfwm-dock-layout-floating 'cfwm-dock-layout))
         (home-active (cfwm--home-active-p controller)))
    (list
     (list 'cfwm-dock-layout 'menu-item
           (propertize (format " %s " label) 'face lface 'pointer 'hand
                       'cfwm-dock t 'cfwm-dock-kind 'layout-toggle
                       'cfwm-controller controller)
           #'ignore
           :help (format "Layout: %s — Left-click: toggle tiled/floating, middle-click: balance, right-click: menu" name))
     (list 'cfwm-dock-layout-menu 'menu-item
           (propertize " ▾ " 'face lface 'pointer 'hand
                       'cfwm-dock t 'cfwm-dock-kind 'layout-menu
                       'cfwm-controller controller)
           #'ignore
           :help "Open layout and arrange menu (master / grid / columns / balance / float)")
     (cfwm-dock--spacer 'cfwm-dock-ctrl-gap 1)
     (list 'cfwm-dock-home 'menu-item
           (propertize (format " %s " childframe-wm-home-label)
                       'face (if home-active 'cfwm-dock-home-active 'cfwm-dock-home)
                       'pointer 'hand 'cfwm-dock t 'cfwm-dock-kind 'home
                       'cfwm-controller controller)
           #'ignore
           :help (if home-active "Showing parent frame — click to restore panes"
                   "Hide panes to show parent frame (click again to restore)"))
     (cfwm-dock--spacer 'cfwm-dock-right-pad 1))))

(defun cfwm-dock--fit-workspaces (controller budget)
  "Fit workspace pills into BUDGET pixels (active prioritized, declaration order)."
  (let* ((all (cfwm-dock--workspace-items controller))
         (active-ws (cfwm--controller-active controller))
         (rank (lambda (e)
                 (cond ((eq (cfwm-dock--entry-workspace e) active-ws) 0)
                       ((eq (car e) 'cfwm-dock-ws-add) 2)
                       (t 1))))
         (prioritized (seq-sort (lambda (a b) (< (funcall rank a) (funcall rank b))) all))
         (gap-w (cfwm-dock--width (list (cfwm-dock--spacer 'cfwm-dock-ws-g 1))))
         (chosen nil) (active-shown nil) (used 0))
    (dolist (entry prioritized)
      (let* ((w (+ (cfwm-dock--width (list entry)) (if chosen gap-w 0)))
             (is-active (eq (cfwm-dock--entry-workspace entry) active-ws))
             (is-add (eq (car entry) 'cfwm-dock-ws-add)))
        (when (and (or (not is-add) active-shown) (<= (+ used w) budget))
          (push (car entry) chosen)
          (setq used (+ used w))
          (when is-active (setq active-shown t)))))
    (cfwm-dock--intersperse
     (seq-filter (lambda (e) (memq (car e) chosen)) all)
     'cfwm-dock-wgap)))

;;;; Tab-bar formatting entry points

(defun cfwm-dock--center-spacer (frame left-px mid-px right-px frame-px)
  "Return a spacer entry positioning the pane zone optically centred on FRAME."
  (let* ((gap (cfwm-dock--zone-gap frame))
         (target (max (+ left-px gap)
                      (min (/ (- frame-px mid-px) 2)
                           (- frame-px right-px mid-px gap)))))
    (if (display-graphic-p)
        (list 'cfwm-dock-center-align 'menu-item
              (propertize " " 'face 'cfwm-dock-ws-inactive
                          'display `(space :align-to (,target))
                          'cfwm-dock t 'cfwm-dock-kind 'blank)
              #'ignore)
      (cfwm-dock--spacer 'cfwm-dock-center-align 2))))

(defun cfwm-dock-format-left ()
  "Standalone `tab-bar-format' entry for the left (workspaces) and middle (panes)."
  (let* ((frame (cfwm-dock--frame))
         (controller (cfwm-dock--controller frame)))
    (cond
     ((or (null controller)
          (= (hash-table-count (cfwm--controller-windows controller)) 0)
          (cfwm-dock--yield-to-native-p frame))
      (cfwm-dock--eval-format-items (car (cfwm-dock--split-saved-format))))
     (t
      (let* ((frame-px (frame-pixel-width frame))
             (gap (cfwm-dock--zone-gap frame))
             (right-px (cfwm-dock--width (cfwm-dock--control-items controller)))
             (left-pad (list (cfwm-dock--spacer 'cfwm-dock-left-pad 1)))
             (ws-budget (max 0 (- frame-px right-px (cfwm-dock--width left-pad) gap)))
             (left-items (append left-pad (cfwm-dock--fit-workspaces controller ws-budget)))
             (left-px (cfwm-dock--width left-items))
             (mid-budget (max 0 (- frame-px left-px right-px (* 2 gap))))
             (panes (cfwm-dock--fit-panes
                     controller
                     (cfwm-dock--workspace-windows controller (cfwm--controller-active controller))
                     mid-budget)))
        (append left-items
                (when panes
                  (cons (cfwm-dock--center-spacer
                         frame left-px (cfwm-dock--width panes) right-px frame-px)
                        panes))))))))

(defun cfwm-dock-format-right ()
  "Standalone `tab-bar-format' entry for the right control zone."
  (let* ((frame (cfwm-dock--frame))
         (controller (cfwm-dock--controller frame))
         (has-panes (and controller
                         (> (hash-table-count (cfwm--controller-windows controller)) 0))))
    (cond
     ((not has-panes)
      (cfwm-dock--eval-format-items (cdr (cfwm-dock--split-saved-format))))
     ((cfwm-dock--yield-to-native-p frame)
      (append (cfwm-dock--eval-format-items (cdr (cfwm-dock--split-saved-format)))
              (cfwm-dock--coexist-entries controller frame)))
     (t
      (cfwm-dock--control-items controller)))))

(defun cfwm-dock--coexist-entries (controller frame)
  "Return right-aligned hierarchical dock entries for coexist mode on FRAME.
Layout order follows container-to-content hierarchy:
  [N:workspace ▾]  ›  panes  │  [⊞ Layout | ▾]  Home"
  (let* ((budget (max 0 (- (frame-pixel-width frame)
                           (cfwm-dock--reserved-width frame))))
         (controls (cfwm-dock--control-items controller))
         (switcher (cfwm-dock--workspace-switcher-entry controller))
         (sep-ws (cfwm-dock--separator 'cfwm-dock-sep-panes "›"))
         (sep-ctrl (cfwm-dock--separator 'cfwm-dock-sep-ctrl "│"))
         (fixed (+ (cfwm-dock--width (list switcher sep-ctrl))
                   (cfwm-dock--width controls)))
         (pane-budget (max 0 (- budget fixed (cfwm-dock--width (list sep-ws)))))
         (panes (cfwm-dock--fit-panes
                 controller
                 (cfwm-dock--workspace-windows controller (cfwm--controller-active controller))
                 pane-budget)))
    (append (list switcher)
            (when panes (cons sep-ws panes))
            (list sep-ctrl)
            controls)))

(defun childframe-wm-dock-tabs ()
  "Return all visible dock `tab-bar-format' entries for the selected frame."
  (let* ((frame (cfwm-dock--frame))
         (controller (cfwm-dock--controller frame)))
    (when (and controller
               (> (hash-table-count (cfwm--controller-windows controller)) 0))
      (if (cfwm-dock--standalone-p frame)
          (append (cfwm-dock-format-left) (cfwm-dock-format-right))
        (cfwm-dock--coexist-entries controller frame)))))

(defun childframe-wm-dock-labels ()
  "Return the dock's button labels as one plain string."
  (substring-no-properties
   (mapconcat (lambda (entry) (if (eq (nth 1 entry) 'menu-item) (nth 2 entry) ""))
              (childframe-wm-dock-tabs) "")))

(defun childframe-wm-dock-enabled-p ()
  "Return non-nil when the dock is currently installed in `tab-bar-format'."
  (and (or (memq 'childframe-wm-dock-tabs tab-bar-format)
           (memq 'cfwm-dock-format-left tab-bar-format)
           (memq 'cfwm-dock-format-right tab-bar-format))
       t))

;;;; Hit-testing and actions

(defun cfwm-dock--event-info (event)
  "Return target plist for the dock button hit by EVENT, or nil."
  (let* ((ps (posn-string (event-start event)))
         (str (car-safe ps))
         (raw-idx (cdr-safe ps)))
    (when (and (stringp str) (> (length str) 0) (integerp raw-idx))
      (let ((idx (max 0 (min raw-idx (1- (length str))))))
        (when (get-text-property idx 'cfwm-dock str)
          (list :kind (get-text-property idx 'cfwm-dock-kind str)
                :controller (get-text-property idx 'cfwm-controller str)
                :id (get-text-property idx 'cfwm-window-id str)
                :workspace (get-text-property idx 'cfwm-workspace str)
                :overflow-ids (get-text-property idx 'cfwm-overflow-ids str)))))))

(defun cfwm-dock--same-target-p (a b)
  "Return non-nil when dock target plists A and B name the same control."
  (and a b
       (eq (plist-get a :kind) (plist-get b :kind))
       (eq (plist-get a :id) (plist-get b :id))
       (eq (plist-get a :workspace) (plist-get b :workspace))))

(defun cfwm-dock--activate-pane (controller id)
  "Focus, restore, or toggle-minimize pane ID in CONTROLLER cleanly."
  (when-let* ((window (and controller id (cfwm--window-record controller id))))
    (cond
     ((cfwm--home-active-p controller)
      (childframe-wm-home)
      (childframe-wm-focus controller id))
     ((and (cfwm--solo-active-p controller)
           (eq (cfwm--window-state window) 'minimized))
      (cfwm--exit-solo controller id))
     ((eq (cfwm--window-state window) 'minimized)
      (childframe-wm-restore controller id))
     ((eq id (cfwm--current-pane controller))
      (childframe-wm-minimize controller id))
     (t
      (childframe-wm-focus controller id)))))

(defun cfwm-dock--switch-workspace (controller workspace)
  "Switch CONTROLLER to WORKSPACE, exiting home if clicking the active one."
  (when (and controller workspace)
    (if (and (eq workspace (cfwm--controller-active controller))
             (cfwm--home-active-p controller))
        (childframe-wm-home)
      (childframe-wm-switch-workspace controller workspace))))

(defun cfwm-dock--fresh-workspace-name (controller)
  "Return an unused default workspace name string for CONTROLLER."
  (let* ((existing (cfwm--controller-workspaces controller))
         (n (1+ (length existing)))
         (name (format "work%d" n)))
    (while (memq (intern name) existing)
      (setq n (1+ n) name (format "work%d" n)))
    name))

(defun cfwm-dock--schedule-prompt (controller fn &rest args)
  "Schedule interactive prompt FN with ARGS safely over CONTROLLER's parent."
  (apply #'cfwm-input-schedule-prompt
         (and controller (cfwm--controller-parent controller))
         fn args))

(defun cfwm-dock--prompt-new-workspace (controller)
  "Prompt for a workspace name (with default) and create it in CONTROLLER."
  (when controller
    (cfwm-input-run-prompt
     (cfwm--controller-parent controller)
     (lambda ()
       (let* ((default (cfwm-dock--fresh-workspace-name controller))
              (raw (if noninteractive
                       default
                     (string-trim
                      (read-string (format "New workspace name (default %s): " default)
                                   nil nil default))))
              (name (intern (if (string-empty-p raw) default raw))))
         (childframe-wm-add-workspace controller name)
         (message "Switched to new workspace %s" name)
         name)))))

(defun cfwm-dock--prompt-rename-workspace (controller workspace)
  "Prompt for a new name for WORKSPACE in CONTROLLER."
  (when controller
    (cfwm-input-run-prompt
     (cfwm--controller-parent controller)
     (lambda ()
       (let ((raw (string-trim
                   (read-string (format "Rename workspace %s to: " workspace)
                                (symbol-name workspace)))))
         (when (string-empty-p raw) (user-error "Workspace name cannot be empty"))
         (childframe-wm-rename-workspace controller workspace (intern raw)))))))

(defun cfwm-dock--confirm-delete-workspace (controller workspace)
  "Delete WORKSPACE from CONTROLLER, confirming when it contains panes."
  (when controller
    (let ((spaces (cfwm--controller-workspaces controller))
          (count (length (cfwm-dock--workspace-windows controller workspace))))
      (if (not (cdr spaces))
          (message "Cannot delete the last workspace")
        (cfwm-input-run-prompt
         (cfwm--controller-parent controller)
         (lambda ()
           (when (or (= count 0) noninteractive
                     (y-or-n-p (format "Delete workspace %s (%d pane%s will move to another workspace)? "
                                       workspace count (if (= count 1) "" "s"))))
             (let ((dest (childframe-wm-delete-workspace controller workspace)))
               (message "Deleted workspace %s; active workspace: %s" workspace dest)
               dest))))))))

;;;; Context menus

(defun cfwm-dock--run-menu (event title items)
  "Display popup menu TITLE with ITEMS at EVENT and run the chosen callback."
  (let ((menu (make-sparse-keymap title)) (idx 0))
    (dolist (item items)
      (setq idx (1+ idx))
      (let ((sym (intern (format "cfwm-menu-%d" idx))))
        (if (eq item :sep)
            (define-key-after menu (vector sym) '(menu-item "--"))
          (define-key-after menu (vector sym)
            (if (functionp (cdr item))
                `(menu-item ,(car item) ,(cdr item))
              `(menu-item ,(car item) ignore :enable nil))))))
    (when-let* ((chosen (x-popup-menu event menu))
                (cmd (lookup-key menu (apply #'vector chosen))))
      (when (and (functionp cmd) (not (eq cmd #'ignore)))
        (funcall cmd)))))

(defun cfwm-dock--layout-menu (event controller)
  "Show the layout and arrange preset menu at EVENT for CONTROLLER."
  (let* ((layout (cfwm--controller-layout controller))
         (cur-id (cfwm--current-pane controller))
         (cur-win (and cur-id (cfwm--window-record controller cur-id)))
         (cur-float (cfwm--window-float-flag-p cur-win))
         (style childframe-wm-tile-style)
         (items
          (delq nil
                (list
                 (cons (if (eq layout 'tiled) "Switch to Floating Layout" "Switch to Tiled Layout")
                       (lambda ()
                         (childframe-wm-set-layout
                          controller (if (eq layout 'tiled) 'floating 'tiled))))
                 :sep
                 (cons (format "%sArrange: Master"
                               (if (and (eq layout 'tiled) (eq style 'master)) "✓ " "  "))
                       (lambda () (childframe-wm-arrange 'master controller)))
                 (cons (format "%sArrange: Grid"
                               (if (and (eq layout 'tiled) (eq style 'grid)) "✓ " "  "))
                       (lambda () (childframe-wm-arrange 'grid controller)))
                 (cons (format "%sArrange: Columns"
                               (if (and (eq layout 'tiled) (eq style 'columns)) "✓ " "  "))
                       (lambda () (childframe-wm-arrange 'columns controller)))
                 (cons "  Balance Split Ratios"
                       (lambda () (childframe-wm-balance controller)))
                 :sep
                 (when cur-win
                   (cons (if cur-float "Dock Focused Pane into Tiling" "Float Focused Pane")
                         (lambda ()
                           (childframe-wm-set-floating controller cur-id (not cur-float)))))
                 (cons "Undo Layout Change"
                       (lambda ()
                         (condition-case err
                             (childframe-wm-undo controller)
                           (user-error
                            (message "%s" (error-message-string err))))))
                 (cons "Redo Layout Change"
                       (lambda ()
                         (condition-case err
                             (childframe-wm-redo controller)
                           (user-error
                            (message "%s" (error-message-string err))))))))))
    (cfwm-dock--run-menu event "Layout & Arrange" items)))

(defun cfwm-dock--pane-menu (event controller id &optional tab-id)
  "Show the context menu for pane ID (optionally TAB-ID) of CONTROLLER at EVENT."
  (when-let* ((window (cfwm--window-record controller id)))
    (let* ((minimized (eq (cfwm--window-state window) 'minimized))
           (float-flag (cfwm--window-float-flag-p window))
           (floating-now (cfwm--window-floating-p controller window))
           (maximized (and floating-now (cfwm--window-saved window)))
           (solo (cfwm--solo-active-p controller))
           (multi-tab (> (length (cfwm--window-tabs window)) 1))
           (others (remq (cfwm--window-workspace window)
                         (cfwm--controller-workspaces controller)))
           (items
            (append
             (unless minimized
               (delq nil
                     (list
                      (cons "Open File in New Tab..."
                            (lambda ()
                              (cfwm-dock--schedule-prompt
                               controller
                               (lambda ()
                                 (let ((file (read-file-name "File for new tab: ")))
                                   (when (and file (cfwm--window-record controller id))
                                     (childframe-wm-tab-add
                                      controller id (find-file-noselect file))
                                     (childframe-wm-focus controller id)))))))
                      (cons "Open Buffer in New Tab..."
                            (lambda ()
                              (cfwm-dock--schedule-prompt
                               controller
                               (lambda ()
                                 (let* ((name (read-buffer "Buffer for the new tab: " nil t))
                                        (buf (and name (get-buffer name))))
                                   (when (and (buffer-live-p buf)
                                              (cfwm--window-record controller id))
                                     (childframe-wm-tab-add controller id buf)
                                     (childframe-wm-focus controller id)))))))
                      (when multi-tab
                        (cons "Close Tab"
                              (lambda () (childframe-wm-tab-close controller id tab-id))))
                      (when multi-tab
                        (cons "Close Other Tabs"
                              (lambda ()
                                (let ((childframe-wm-default-controller controller))
                                  (childframe-wm-focus controller id)
                                  (when tab-id
                                    (childframe-wm-tab-select controller id tab-id))
                                  (childframe-wm-tab-close-others-focused)))))
                      :sep
                      (cons "Split Right"
                            (lambda () (childframe-wm-split controller id 'right)))
                      (cons "Split Below"
                            (lambda () (childframe-wm-split controller id 'bottom)))
                      :sep)))
             (list
              (cons (if minimized "Restore and Focus" "Minimize Pane")
                    (lambda ()
                      (if minimized
                          (cfwm-dock--activate-pane controller id)
                        (childframe-wm-minimize controller id))))
              (cons (if float-flag "Dock into Tiling" "Float Pane")
                    (lambda ()
                      (childframe-wm-set-floating controller id (not float-flag))))
              (if floating-now
                  (cons (if maximized "Unmaximize Pane" "Maximize Pane")
                        (lambda () (childframe-wm-toggle-maximize controller id)))
                (cons (if solo "Restore All Panes" "Solo Pane")
                      (lambda ()
                        (let ((childframe-wm-default-controller controller))
                          (childframe-wm-focus controller id)
                          (childframe-wm-toggle-maximize-focused)))))
              (when (and (eq (cfwm--controller-layout controller) 'tiled) (not float-flag))
                (cons "Swap to Master" (lambda () (childframe-wm-swap-master controller id)))))
             (when others
               (cons :sep
                     (mapcar (lambda (ws)
                               (cons (format "Move to Workspace %s" ws)
                                     (lambda ()
                                       (childframe-wm-move-workspace controller id ws))))
                             others)))
             (list :sep
                   (cons "Close Pane" (lambda () (childframe-wm-close controller id)))))))
      (cfwm-dock--run-menu event (cfwm--window-title window) (delq nil items)))))

(defun cfwm-dock--workspace-menu (event controller workspace)
  "Show the context menu for WORKSPACE of CONTROLLER at EVENT."
  (let* ((active (cfwm--controller-active controller))
         (panes (cfwm-dock--workspace-windows controller workspace))
         (can-delete (cdr (cfwm--controller-workspaces controller)))
         (items
          (append
           (delq nil
                 (list
                  (unless (eq workspace active)
                    (cons (format "Switch to %s" workspace)
                          (lambda () (childframe-wm-switch-workspace controller workspace))))
                  (cons "Rename Workspace..."
                        (lambda () (cfwm-dock--schedule-prompt
                                    controller #'cfwm-dock--prompt-rename-workspace
                                    controller workspace)))
                  (cons "New Workspace..."
                        (lambda () (cfwm-dock--schedule-prompt
                                    controller #'cfwm-dock--prompt-new-workspace
                                    controller)))
                  (if can-delete
                      (cons "Delete Workspace"
                            (lambda () (cfwm-dock--schedule-prompt
                                        controller #'cfwm-dock--confirm-delete-workspace
                                        controller workspace)))
                    (cons "Delete Workspace (only one left)" nil))))
           (when panes
             (cons :sep
                   (mapcar (lambda (w)
                             (let ((wid (cfwm--window-id w)))
                               (cons (cfwm-dock--menu-pane-label w)
                                     (lambda ()
                                       (if (and (eq workspace (cfwm--controller-active controller))
                                                (cfwm--solo-active-p controller)
                                                (eq (cfwm--window-state w) 'minimized))
                                           (cfwm--exit-solo controller wid)
                                         (childframe-wm-restore controller wid))))))
                           panes))))))
    (cfwm-dock--run-menu event (format "Workspace %s" workspace) items)))

(defun cfwm-dock--overflow-menu (event controller hidden-ids)
  "Show the dropdown menu of folded panes HIDDEN-IDS at EVENT."
  (when-let* ((items
               (delq nil
                     (mapcar (lambda (wid)
                               (when-let* ((w (cfwm--window-record controller wid)))
                                 (cons (cfwm-dock--menu-pane-label w)
                                       (lambda () (cfwm-dock--activate-pane controller wid)))))
                             hidden-ids))))
    (cfwm-dock--run-menu event "Hidden Panes" items)))

(defun cfwm-dock--home-menu (event controller)
  "Show the context menu for the home control at EVENT."
  (cfwm-dock--run-menu
   event "Parent Frame & Open"
   (list (cons (if (cfwm--home-active-p controller)
                   "Restore Workspace Panes"
                 "Hide Panes to Parent Frame")
               (lambda ()
                 (let ((childframe-wm-default-controller controller))
                   (childframe-wm-home))))
         :sep
         (cons "Open Buffer in New Pane..."
               (lambda ()
                 (cfwm-dock--schedule-prompt
                  controller
                  (lambda ()
                    (let ((childframe-wm-default-controller controller))
                      (call-interactively #'childframe-wm-open-buffer))))))
         (cons "Open File in New Pane..."
               (lambda ()
                 (cfwm-dock--schedule-prompt
                  controller
                  (lambda ()
                    (let ((childframe-wm-default-controller controller))
                      (call-interactively #'childframe-wm-open-file)))))))))

;;;; Mouse dispatch

(defun cfwm-dock--workspace-switcher-menu (event controller)
  "Show the compact workspace switcher and management menu at EVENT."
  (let* ((active (cfwm--controller-active controller))
         (spaces (cfwm--controller-workspaces controller))
         (panes (cfwm-dock--workspace-windows controller active))
         (can-delete (cdr spaces))
         (idx 0)
         (space-items
          (mapcar (lambda (ws)
                    (setq idx (1+ idx))
                    (let ((n (length (cfwm-dock--workspace-windows controller ws))))
                      (cons (format "%s%d: %s (%d pane%s)"
                                    (if (eq ws active) "✓ " "  ")
                                    idx ws n (if (= n 1) "" "s"))
                            (lambda () (cfwm-dock--switch-workspace controller ws)))))
                  spaces))
         (items
          (append
           space-items
           (list :sep
                 (cons "New Workspace..."
                       (lambda () (cfwm-dock--schedule-prompt
                                   controller #'cfwm-dock--prompt-new-workspace
                                   controller)))
                 (cons (format "Rename %s..." active)
                       (lambda () (cfwm-dock--schedule-prompt
                                   controller #'cfwm-dock--prompt-rename-workspace
                                   controller active)))
                 (if can-delete
                     (cons (format "Delete %s" active)
                           (lambda () (cfwm-dock--schedule-prompt
                                       controller #'cfwm-dock--confirm-delete-workspace
                                       controller active)))
                   (cons "Delete Workspace (only one left)" nil)))
           (when panes
             (cons :sep
                   (mapcar (lambda (w)
                             (let ((wid (cfwm--window-id w)))
                               (cons (cfwm-dock--menu-pane-label w)
                                     (lambda () (cfwm-dock--activate-pane controller wid)))))
                           panes))))))
    (cfwm-dock--run-menu event "Workspaces" items)))

(defun cfwm-dock--cycle-workspace (controller)
  "Switch CONTROLLER to the next workspace in declaration order."
  (when controller
    (let* ((spaces (cfwm--controller-workspaces controller))
           (pos (cl-position (cfwm--controller-active controller) spaces)))
      (when (and pos (cdr spaces))
        (childframe-wm-switch-workspace
         controller (nth (mod (1+ pos) (length spaces)) spaces))))))

(defun cfwm-dock--dispatch-click (info event)
  "Execute the primary left-click action for INFO at EVENT."
  (let ((kind (plist-get info :kind))
        (controller (or (plist-get info :controller) (cfwm-dock--controller))))
    (pcase kind
      ('pane (cfwm-dock--activate-pane controller (plist-get info :id)))
      ('workspace (cfwm-dock--switch-workspace controller (plist-get info :workspace)))
      ('ws-switcher (when controller (cfwm-dock--workspace-switcher-menu event controller)))
      ('ws-add
       (cfwm-dock--schedule-prompt controller #'cfwm-dock--prompt-new-workspace controller))
      ('overflow (cfwm-dock--overflow-menu event controller (plist-get info :overflow-ids)))
      ('layout-toggle
       (when controller
         (let ((next (if (eq (cfwm--controller-layout controller) 'tiled) 'floating 'tiled)))
           (childframe-wm-set-layout controller next)
           (message "Layout: %s" (cfwm--layout-label next)))))
      ('layout-menu (when controller (cfwm-dock--layout-menu event controller)))
      ('home
       (let ((childframe-wm-default-controller (or controller childframe-wm-default-controller)))
         (childframe-wm-home))))))

(defun cfwm-dock--mouse-down-1 (event)
  "Record a press on a dock pill without stealing focus from child frames."
  (interactive "e")
  (let ((info (cfwm-dock--event-info event)))
    (if info
        (setq cfwm-dock--pressed info)
      (setq cfwm-dock--pressed nil)
      (when (fboundp 'tab-bar-mouse-down-1) (tab-bar-mouse-down-1 event)))))

(defun cfwm-dock--mouse-1 (event)
  "Dispatch a dock click cleanly on `mouse-1' release."
  (interactive "e")
  (let ((info (or (cfwm-dock--event-info event) cfwm-dock--pressed)))
    (setq cfwm-dock--pressed nil)
    (if info
        (cfwm-dock--dispatch-click info event)
      (when (fboundp 'tab-bar-mouse-1) (tab-bar-mouse-1 event)))))

(defun cfwm-dock--drag-mouse-1 (event)
  "Treat slight pointer jitter on a dock button as a normal click."
  (interactive "e")
  (let ((pressed cfwm-dock--pressed)
        (start-info (cfwm-dock--event-info event)))
    (setq cfwm-dock--pressed nil)
    (cond
     ((or pressed start-info)
      (let* ((end-posn (event-end event))
             (end-info (and end-posn (cfwm-dock--event-info (list 'mouse-1 end-posn))))
             (target (or pressed start-info)))
        (when (or (null end-info) (cfwm-dock--same-target-p target end-info))
          (cfwm-dock--dispatch-click target event))))
     ((fboundp 'tab-bar-mouse-move-tab)
      (tab-bar-mouse-move-tab event)))))

(defun cfwm-dock--close-clicked (event)
  "Handle middle-click on dock buttons, or pass through to native tab bar."
  (interactive "e")
  (let ((info (cfwm-dock--event-info event)))
    (cond
     ((and info (eq (plist-get info :kind) 'pane))
      (childframe-wm-close (plist-get info :controller) (plist-get info :id)))
     ((and info (eq (plist-get info :kind) 'ws-switcher))
      (cfwm-dock--cycle-workspace (plist-get info :controller)))
     ((and info (eq (plist-get info :kind) 'workspace))
      (let ((controller (plist-get info :controller)))
        (cfwm-dock--schedule-prompt
         controller #'cfwm-dock--confirm-delete-workspace
         controller (plist-get info :workspace))))
     ((and info (memq (plist-get info :kind) '(layout-toggle layout-menu)))
      (childframe-wm-balance (plist-get info :controller)))
     (info nil)
     ((fboundp 'tab-bar-mouse-close-tab)
      (tab-bar-mouse-close-tab event)))))

(defun cfwm-dock--context-menu (event)
  "Open a dock context menu on right-click, or fall back to native tab bar."
  (interactive "e")
  (let ((info (cfwm-dock--event-info event)))
    (if (null info)
        (progn
          (setq cfwm-dock--consumed-mouse-3 nil)
          (when (fboundp 'tab-bar-mouse-context-menu)
            (tab-bar-mouse-context-menu event)))
      (setq cfwm-dock--consumed-mouse-3 t)
      (when-let* ((controller (or (plist-get info :controller) (cfwm-dock--controller))))
        (pcase (plist-get info :kind)
          ('pane (cfwm-dock--pane-menu event controller (plist-get info :id)))
          ('workspace (cfwm-dock--workspace-menu event controller (plist-get info :workspace)))
          ('ws-switcher (cfwm-dock--workspace-switcher-menu event controller))
          ((or 'layout-toggle 'layout-menu) (cfwm-dock--layout-menu event controller))
          ('overflow (cfwm-dock--overflow-menu event controller (plist-get info :overflow-ids)))
          ('home (cfwm-dock--home-menu event controller))
          ('ws-add (cfwm-dock--schedule-prompt
                    controller #'cfwm-dock--prompt-new-workspace controller))
          (_ (cfwm-dock--layout-menu event controller)))))))

(defun cfwm-dock--mouse-3-up (event)
  "Consume `mouse-3' release after `down-mouse-3' opened a dock context menu."
  (interactive "e")
  (if cfwm-dock--consumed-mouse-3
      (setq cfwm-dock--consumed-mouse-3 nil)
    (ignore event)))

(defun cfwm-dock--bind-mouse (map)
  "Bind `tab-bar' taskbar mouse handlers onto MAP and return MAP."
  (define-key map [tab-bar down-mouse-1] #'cfwm-dock--mouse-down-1)
  (define-key map [tab-bar mouse-1] #'cfwm-dock--mouse-1)
  (define-key map [tab-bar drag-mouse-1] #'cfwm-dock--drag-mouse-1)
  (define-key map [tab-bar mouse-2] #'cfwm-dock--close-clicked)
  (define-key map [tab-bar down-mouse-3] #'cfwm-dock--context-menu)
  (define-key map [tab-bar mouse-3] #'cfwm-dock--mouse-3-up)
  map)

;;;; Enable / disable lifecycle

(defun cfwm-dock--strip-child-tab-bars ()
  "Keep `tab-bar-lines' at 0 on every `childframe-wm' child frame."
  (dolist (frame (frame-list))
    (when (and (cfwm--live-frame-p frame)
               (frame-parent frame)
               (frame-parameter frame 'cfwm-role)
               (not (eql (frame-parameter frame 'tab-bar-lines) 0)))
      (set-frame-parameter frame 'tab-bar-lines 0))))

(defun cfwm-dock--mount (&optional force)
  "Install the adaptive dock into `tab-bar-format' and redraw.
Does nothing when already installed unless FORCE is non-nil."
  (if (and (childframe-wm-dock-enabled-p) (not force))
      (cfwm-dock--strip-child-tab-bars)
    (unless (bound-and-true-p tab-bar-mode)
      (setq cfwm-dock--owns-tab-bar t)
      (tab-bar-mode 1))
    (cfwm-dock--strip-child-tab-bars)
    (cfwm-dock--restyle)
    (when (fboundp 'cfwm-surface--theme-changed)
      (add-hook 'enable-theme-functions #'cfwm-surface--theme-changed)
      (add-hook 'disable-theme-functions #'cfwm-surface--theme-changed))
    (let* ((base (if cfwm-dock--standalone-active
                     (or cfwm-dock--saved-tab-bar-format
                         (default-value 'tab-bar-format))
                   tab-bar-format))
           (cleaned (seq-remove
                     (lambda (item)
                       (memq item '(childframe-wm-dock-tabs
                                    cfwm-dock-format-left
                                    cfwm-dock-format-right)))
                     base)))
      (if (pcase childframe-wm-dock-style
            ('coexist nil)
            ('standalone t)
            (_ (and cfwm-dock--owns-tab-bar
                    (<= (length (ignore-errors (tab-bar-tabs))) 1)
                    (not (cfwm-dock--has-custom-tab-bar-p cleaned)))))
          (progn
            (unless cfwm-dock--standalone-active
              (setq cfwm-dock--saved-tab-bar-format (copy-sequence cleaned)))
            (setq cfwm-dock--standalone-active t
                  cfwm-dock--added-align-right nil
                  tab-bar-format '(cfwm-dock-format-left
                                   tab-bar-format-align-right
                                   cfwm-dock-format-right)))
        (setq cfwm-dock--standalone-active nil
              cfwm-dock--saved-tab-bar-format nil)
        (if (memq 'tab-bar-format-align-right cleaned)
            (setq cfwm-dock--added-align-right nil
                  tab-bar-format (append cleaned '(childframe-wm-dock-tabs)))
          (setq cfwm-dock--added-align-right t
                tab-bar-format (append cleaned
                                       '(tab-bar-format-align-right
                                         childframe-wm-dock-tabs))))))
    (force-mode-line-update t)))

(defun cfwm-dock--unmount ()
  "Remove the dock from `tab-bar-format' and restore the prior tab-bar setup."
  (when (childframe-wm-dock-enabled-p)
    (if cfwm-dock--standalone-active
        (setq tab-bar-format (or cfwm-dock--saved-tab-bar-format
                                 (default-value 'tab-bar-format))
              cfwm-dock--standalone-active nil
              cfwm-dock--saved-tab-bar-format nil)
      (setq tab-bar-format (seq-remove
                            (lambda (item)
                              (memq item '(childframe-wm-dock-tabs
                                           cfwm-dock-format-left
                                           cfwm-dock-format-right)))
                            tab-bar-format))
      (when cfwm-dock--added-align-right
        (setq cfwm-dock--added-align-right nil
              tab-bar-format (remove 'tab-bar-format-align-right tab-bar-format))))
    (when cfwm-dock--owns-tab-bar
      (setq cfwm-dock--owns-tab-bar nil)
      (when (<= (length (ignore-errors (tab-bar-tabs))) 1)
        (tab-bar-mode -1)))
    (when (and (fboundp 'cfwm-surface--theme-changed)
               (not (and (fboundp 'cfwm-surface--frames)
                         (cfwm-surface--frames))))
      (remove-hook 'enable-theme-functions #'cfwm-surface--theme-changed)
      (remove-hook 'disable-theme-functions #'cfwm-surface--theme-changed))
    (force-mode-line-update t))
  (setq cfwm-dock--pressed nil
        cfwm-dock--consumed-mouse-3 nil))

(defun cfwm-dock-sync (&optional remount)
  "Mount or unmount the dock on demand according to mode, style, and panes.
When REMOUNT is non-nil and the dock is already mounted, reinstall it to
apply style or format changes without losing tab-bar ownership."
  (if (and (bound-and-true-p childframe-wm-mode)
           childframe-wm-dock-style
           (cfwm-dock--has-panes-p))
      (cond
       ((not (childframe-wm-dock-enabled-p))
        (cfwm-dock--mount))
       (remount
        (let ((owned cfwm-dock--owns-tab-bar))
          (setq cfwm-dock--owns-tab-bar nil)
          (cfwm-dock--unmount)
          (setq cfwm-dock--owns-tab-bar owned)
          (cfwm-dock--mount t))))
    (cfwm-dock--unmount)))

(defun cfwm-dock--enable ()
  "Arm the on-demand taskbar and mount immediately if panes are already open."
  (cfwm-dock-sync 'remount))

(defun cfwm-dock--disable ()
  "Disarm and unmount the taskbar, restoring the prior tab-bar setup."
  (cfwm-dock--unmount))

(provide 'childframe-wm-dock)
;;; childframe-wm-dock.el ends here
