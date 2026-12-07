;;; childframe-wm-dock.el --- Three-zone top-bar taskbar for childframe-wm -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: adaptive top-bar taskbar rendered in Emacs's `tab-bar'.
;;
;; - Standalone 3-zone mode (when the dock enabled `tab-bar-mode' and no extra
;;   native Emacs tabs exist): workspaces left, active panes optically centred
;;   with `+N ▾' overflow menu, layout split button & home pill right.
;; - Coexist mode (when native `tab-bar-mode' is already active or multiple
;;   native tabs exist): preserves native tabs on the left and aligns the same
;;   flat pills on the right.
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

(defface cfwm-dock-entry-minimized '((t :inherit (tab-bar shadow) :slant italic))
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

(defface cfwm-dock-layout '((t :inherit tab-bar-tab :weight bold))
  "The layout split-button pill in `tiled' mode."
  :group 'childframe-wm)

(defface cfwm-dock-layout-floating '((t :inherit tab-bar-tab :weight bold))
  "The layout split-button pill in global `floating' mode."
  :group 'childframe-wm)

(defface cfwm-dock-home '((t :inherit tab-bar))
  "The home toggle button while panes are visible."
  :group 'childframe-wm)

(defface cfwm-dock-home-active '((t :inherit tab-bar-tab :weight bold))
  "The home toggle button while panes are parked at home."
  :group 'childframe-wm)

(defface cfwm-dock-separator '((t :inherit (tab-bar shadow)))
  "Subtle vertical divider between dock sections."
  :group 'childframe-wm)

;;;; Metrics and state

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

(defun cfwm-dock--set-face (face bg fg &optional weight slant underline)
  "Apply flat pill styling attributes BG, FG, WEIGHT, SLANT, UNDERLINE to FACE."
  (set-face-attribute face nil
                      :inherit 'tab-bar
                      :background bg
                      :foreground fg
                      :weight (or weight 'normal)
                      :slant (or slant 'normal)
                      :underline underline
                      :box nil))

(defun cfwm-dock--restyle (&optional frame)
  "Align all dock faces with FRAME's current theme palette."
  (let* ((top (cfwm--top-frame (or frame (selected-frame))))
         (palette (cfwm-theme-cached-palette (and (cfwm--live-frame-p top) top)))
         (dark (plist-get palette :dark))
         (bar-bg (cfwm-dock--bar-background top palette))
         (surface (plist-get palette :surface))
         (line (plist-get palette :line))
         (ink (plist-get palette :ink))
         (muted (plist-get palette :ink-muted))
         (accent (plist-get palette :accent))
         (pill-bg (if (and (cfwm-theme--rgb surface) (cfwm-theme--rgb bar-bg))
                      (let ((lifted (cfwm-theme--lightness bar-bg (if dark 0.08 -0.07))))
                        (if (> (childframe-wm-palette-contrast surface bar-bg)
                               (childframe-wm-palette-contrast lifted bar-bg))
                            surface lifted))
                    surface))
         (ws-bg (cfwm-theme--mix-hex accent bar-bg (if dark 0.28 0.20) pill-bg))
         (ov-bg (cfwm-theme--mix-hex pill-bg bar-bg 0.55 bar-bg))
         (entry-fg (cfwm-theme--readable
                    (cfwm-theme--mix-hex ink muted 0.45 muted) bar-bg 4.5))
         (muted-fg (cfwm-theme--readable muted bar-bg 4.5))
         (pill-fg (cfwm-theme--readable ink pill-bg 4.5))
         (ws-fg (cfwm-theme--readable ink ws-bg 4.5))
         (ov-fg (cfwm-theme--readable muted ov-bg 4.5)))
    (dolist (spec
             `((cfwm-dock-entry           ,bar-bg ,entry-fg)
               (cfwm-dock-entry-focused   ,pill-bg ,pill-fg bold normal
                                          (:color ,accent :position t))
               (cfwm-dock-entry-minimized ,bar-bg ,muted-fg normal italic)
               (cfwm-dock-entry-overflow  ,ov-bg ,ov-fg)
               (cfwm-dock-ws-active       ,ws-bg ,ws-fg bold)
               (cfwm-dock-ws-inactive     ,bar-bg ,muted-fg)
               (cfwm-dock-layout          ,pill-bg ,pill-fg bold)
               (cfwm-dock-layout-floating ,ws-bg ,ws-fg bold)
               (cfwm-dock-home            ,bar-bg ,muted-fg)
               (cfwm-dock-home-active     ,ws-bg ,ws-fg bold)
               (cfwm-dock-separator       ,bar-bg ,line)))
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

(defun cfwm-dock--standalone-p (&optional frame)
  "Return non-nil when the dock owns the full top bar on FRAME."
  (let ((frame (or frame (cfwm-dock--frame))))
    (and cfwm-dock--standalone-active
         (<= (length (ignore-errors (tab-bar-tabs frame))) 1))))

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

(defun cfwm-dock--pane-prefix (window)
  "Return the compact status prefix (`− ', `◇ ', or empty) for WINDOW."
  (cond
   ((eq (cfwm--window-state window) 'minimized) "− ")
   ((cfwm--window-float-flag-p window) "◇ ")
   (t "")))

(defun cfwm-dock--spacer (&optional key width)
  "Return a seamless blank spacer entry of WIDTH spaces (default 1)."
  (list (or key 'cfwm-dock-spacer) 'menu-item
        (propertize (make-string (or width 1) ?\s)
                    'face 'cfwm-dock-ws-inactive
                    'cfwm-dock t
                    'cfwm-dock-kind 'blank)
        #'ignore))

(defun cfwm-dock--separator (&optional key)
  "Return a subtle vertical divider entry named KEY."
  (list (or key 'cfwm-dock-separator) 'menu-item
        (propertize " │ "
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

(defun cfwm-dock--workspace-items (controller)
  "Return workspace pills for CONTROLLER plus the `+' creation button."
  (let ((active (cfwm--controller-active controller)))
    (append
     (mapcar (lambda (workspace)
               (let ((count (length (cfwm-dock--workspace-windows controller workspace))))
                 (list (intern (format "cfwm-dock-ws-%s" workspace))
                       'menu-item
                       (propertize (format " %s " workspace)
                                   'face (if (eq workspace active)
                                             'cfwm-dock-ws-active
                                           'cfwm-dock-ws-inactive)
                                   'pointer 'hand
                                   'cfwm-dock t
                                   'cfwm-dock-kind 'workspace
                                   'cfwm-controller controller
                                   'cfwm-workspace workspace)
                       #'ignore
                       :help (format "工作区 %s（%d 个窗格）— 左键切换，中键删除，右键菜单"
                                     workspace count))))
             (cfwm--controller-workspaces controller))
     (list (list 'cfwm-dock-ws-add 'menu-item
                 (propertize " + "
                             'face 'cfwm-dock-ws-inactive
                             'pointer 'hand
                             'cfwm-dock t
                             'cfwm-dock-kind 'ws-add
                             'cfwm-controller controller)
                 #'ignore
                 :help "新建工作区（左键输入名称）")))))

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
         (prefix (cond (minimized "− ") (floating "◇ ") (t "")))
         (suffix (if (> tabs-n 1) (format "·%d" tabs-n) ""))
         (face (cond (minimized 'cfwm-dock-entry-minimized)
                     (focused 'cfwm-dock-entry-focused)
                     (t 'cfwm-dock-entry)))
         (state (cond (minimized "已最小化") (floating "浮动")
                      (focused "当前聚焦") (t "打开")))
         (hint (cond (minimized "恢复并聚焦") (focused "最小化收起") (t "聚焦"))))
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
          :help (format "%s（%s）— 左键%s，中键关闭，右键菜单" title state hint))))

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
        :help (format "还有 %d 个窗格（点击展开列表）" (length hidden-ids))))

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
  "Return the right-zone controls: layout split button and home toggle."
  (let* ((layout (cfwm--controller-layout controller))
         (name (cfwm-layout-label layout))
         (lface (if (eq layout 'floating) 'cfwm-dock-layout-floating 'cfwm-dock-layout))
         (home-active (cfwm--home-active-p controller)))
    (list
     (list 'cfwm-dock-layout 'menu-item
           (propertize (format " %s " name) 'face lface 'pointer 'hand
                       'cfwm-dock t 'cfwm-dock-kind 'layout-toggle
                       'cfwm-controller controller)
           #'ignore
           :help (format "当前布局：%s — 左键切换平铺/浮动，中键均衡，右键打开布局菜单" name))
     (list 'cfwm-dock-layout-menu 'menu-item
           (propertize "▾ " 'face lface 'pointer 'hand
                       'cfwm-dock t 'cfwm-dock-kind 'layout-menu
                       'cfwm-controller controller)
           #'ignore
           :help "打开布局与重排菜单（主副栏 / 网格 / 多列 / 均衡 / 浮起）")
     (cfwm-dock--spacer 'cfwm-dock-ctrl-gap 1)
     (list 'cfwm-dock-home 'menu-item
           (propertize " 主窗 "
                       'face (if home-active 'cfwm-dock-home-active 'cfwm-dock-home)
                       'pointer 'hand 'cfwm-dock t 'cfwm-dock-kind 'home
                       'cfwm-controller controller)
           #'ignore
           :help (if home-active "当前在主窗口 — 左键恢复全部窗格"
                   "收起窗格回到主窗口（再点恢复）"))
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
     ((> (length (ignore-errors (tab-bar-tabs frame))) 1)
      (append (tab-bar-format-tabs) (tab-bar-format-add-tab)))
     ((null controller) nil)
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
         (controller (cfwm-dock--controller frame)))
    (when controller
      (if (> (length (ignore-errors (tab-bar-tabs frame))) 1)
          (cfwm-dock--coexist-entries controller frame)
        (cfwm-dock--control-items controller)))))

(defun cfwm-dock--coexist-entries (controller frame)
  "Return right-aligned compact dock entries for coexist mode on FRAME."
  (let* ((budget (max 0 (- (frame-pixel-width frame)
                           (cfwm-dock--reserved-width frame))))
         (controls (cfwm-dock--control-items controller))
         (sep-ctrl (cfwm-dock--separator 'cfwm-dock-sep-ctrl))
         (sep-pane (cfwm-dock--separator 'cfwm-dock-sep-panes))
         (used (+ (cfwm-dock--width controls) (cfwm-dock--width (list sep-ctrl))))
         (workspaces (cfwm-dock--fit-workspaces controller (max 0 (- budget used))))
         (pane-budget (max 0 (- budget used (cfwm-dock--width workspaces)
                                (cfwm-dock--width (list sep-pane)))))
         (panes (cfwm-dock--fit-panes
                 controller
                 (cfwm-dock--workspace-windows controller (cfwm--controller-active controller))
                 pane-budget)))
    (append panes
            (when (and panes workspaces) (list sep-pane))
            workspaces
            (when (or panes workspaces) (list sep-ctrl))
            controls)))

(defun childframe-wm-dock-tabs ()
  "Return all visible dock `tab-bar-format' entries for the selected frame."
  (let* ((frame (cfwm-dock--frame))
         (controller (cfwm-dock--controller frame)))
    (when controller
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
                      (read-string (format "新建工作区名称（回车默认 %s）: " default)
                                   nil nil default))))
              (name (intern (if (string-empty-p raw) default raw))))
         (childframe-wm-add-workspace controller name)
         (message "已切换到新工作区 %s（可打开缓冲区或点击其他工作区返回）" name)
         name)))))

(defun cfwm-dock--prompt-rename-workspace (controller workspace)
  "Prompt for a new name for WORKSPACE in CONTROLLER."
  (when controller
    (cfwm-input-run-prompt
     (cfwm--controller-parent controller)
     (lambda ()
       (let ((raw (string-trim
                   (read-string (format "重命名工作区 %s 为: " workspace)
                                (symbol-name workspace)))))
         (when (string-empty-p raw) (user-error "工作区名称不能为空"))
         (childframe-wm-rename-workspace controller workspace (intern raw)))))))

(defun cfwm-dock--confirm-delete-workspace (controller workspace)
  "Delete WORKSPACE from CONTROLLER, confirming when it contains panes."
  (when controller
    (let ((spaces (cfwm--controller-workspaces controller))
          (count (length (cfwm-dock--workspace-windows controller workspace))))
      (if (not (cdr spaces))
          (message "只有一个工作区，无法删除")
        (cfwm-input-run-prompt
         (cfwm--controller-parent controller)
         (lambda ()
           (when (or (= count 0) noninteractive
                     (y-or-n-p (format "删除工作区 %s（%d 个窗格将移至相邻工作区）? "
                                       workspace count)))
             (let ((dest (childframe-wm-delete-workspace controller workspace)))
               (message "已删除工作区 %s，当前工作区：%s" workspace dest)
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
                 (cons (if (eq layout 'tiled) "切换为全局浮动模式" "切换为平铺模式")
                       (lambda ()
                         (childframe-wm-set-layout
                          controller (if (eq layout 'tiled) 'floating 'tiled))))
                 :sep
                 (cons (format "%s排成主副栏 (master)"
                               (if (and (eq layout 'tiled) (eq style 'master)) "✓ " "  "))
                       (lambda () (childframe-wm-arrange 'master controller)))
                 (cons (format "%s排成网格 (grid)"
                               (if (and (eq layout 'tiled) (eq style 'grid)) "✓ " "  "))
                       (lambda () (childframe-wm-arrange 'grid controller)))
                 (cons (format "%s排成多列 (columns)"
                               (if (and (eq layout 'tiled) (eq style 'columns)) "✓ " "  "))
                       (lambda () (childframe-wm-arrange 'columns controller)))
                 (cons "  均衡窗格比例"
                       (lambda () (childframe-wm-balance controller)))
                 :sep
                 (when cur-win
                   (cons (if cur-float "当前窗格沉回平铺" "当前窗格浮起")
                         (lambda ()
                           (childframe-wm-set-floating controller cur-id (not cur-float)))))
                 (cons "撤销上次布局"
                       (lambda ()
                         (condition-case err
                             (childframe-wm-undo controller)
                           (user-error
                            (message "%s" (error-message-string err))))))))))
    (cfwm-dock--run-menu event "布局与重排" items)))

(defun cfwm-dock--pane-menu (event controller id)
  "Show the context menu for pane ID of CONTROLLER at EVENT."
  (when-let* ((window (cfwm--window-record controller id)))
    (let* ((minimized (eq (cfwm--window-state window) 'minimized))
           (float-flag (cfwm--window-float-flag-p window))
           (floating-now (cfwm--window-floating-p controller window))
           (maximized (and floating-now (cfwm--window-saved window)))
           (solo (cfwm--solo-active-p controller))
           (others (remq (cfwm--window-workspace window)
                         (cfwm--controller-workspaces controller)))
           (items
            (append
             (list
              (cons (if minimized "恢复并聚焦" "最小化收起")
                    (lambda ()
                      (if minimized
                          (cfwm-dock--activate-pane controller id)
                        (childframe-wm-minimize controller id))))
              (cons (if float-flag "沉回平铺布局" "单独浮起窗格")
                    (lambda ()
                      (childframe-wm-set-floating controller id (not float-flag))))
              (if floating-now
                  (cons (if maximized "取消最大化" "最大化窗格")
                        (lambda () (childframe-wm-toggle-maximize controller id)))
                (cons (if solo "恢复全部窗格" "独显此窗格")
                      (lambda ()
                        (let ((childframe-wm-default-controller controller))
                          (childframe-wm-focus controller id)
                          (childframe-wm-toggle-maximize-focused)))))
              (when (and (eq (cfwm--controller-layout controller) 'tiled) (not float-flag))
                (cons "设为主窗格" (lambda () (childframe-wm-swap-master controller id)))))
             (when others
               (cons :sep
                     (mapcar (lambda (ws)
                               (cons (format "移动到工作区 %s" ws)
                                     (lambda ()
                                       (childframe-wm-move-workspace controller id ws))))
                             others)))
             (list :sep
                   (cons "关闭窗格" (lambda () (childframe-wm-close controller id)))))))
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
                    (cons (format "切换到 %s" workspace)
                          (lambda () (childframe-wm-switch-workspace controller workspace))))
                  (cons "重命名工作区…"
                        (lambda () (cfwm-dock--schedule-prompt
                                    controller #'cfwm-dock--prompt-rename-workspace
                                    controller workspace)))
                  (cons "新建工作区…"
                        (lambda () (cfwm-dock--schedule-prompt
                                    controller #'cfwm-dock--prompt-new-workspace
                                    controller)))
                  (if can-delete
                      (cons "删除此工作区"
                            (lambda () (cfwm-dock--schedule-prompt
                                        controller #'cfwm-dock--confirm-delete-workspace
                                        controller workspace)))
                    (cons "删除此工作区（仅剩 1 个）" nil))))
           (when panes
             (cons :sep
                   (mapcar (lambda (w)
                             (let ((wid (cfwm--window-id w)))
                               (cons (format "%s%s"
                                             (cfwm-dock--pane-prefix w)
                                             (cfwm--window-title w))
                                     (lambda ()
                                       (if (and (eq workspace (cfwm--controller-active controller))
                                                (cfwm--solo-active-p controller)
                                                (eq (cfwm--window-state w) 'minimized))
                                           (cfwm--exit-solo controller wid)
                                         (childframe-wm-restore controller wid))))))
                           panes))))))
    (cfwm-dock--run-menu event (format "工作区 %s" workspace) items)))

(defun cfwm-dock--overflow-menu (event controller hidden-ids)
  "Show the dropdown menu of folded panes HIDDEN-IDS at EVENT."
  (when-let* ((items
               (delq nil
                     (mapcar (lambda (wid)
                               (when-let* ((w (cfwm--window-record controller wid)))
                                 (cons (format "%s%s"
                                               (cfwm-dock--pane-prefix w)
                                               (cfwm--window-title w))
                                       (lambda () (cfwm-dock--activate-pane controller wid)))))
                             hidden-ids))))
    (cfwm-dock--run-menu event "折叠的窗格" items)))

(defun cfwm-dock--home-menu (event controller)
  "Show the context menu for the home control at EVENT."
  (cfwm-dock--run-menu
   event "主窗口与打开"
   (list (cons (if (cfwm--home-active-p controller)
                   "恢复当前工作区窗格"
                 "收起窗格回到主窗口")
               (lambda ()
                 (let ((childframe-wm-default-controller controller))
                   (childframe-wm-home))))
         :sep
         (cons "在新窗格打开缓冲区…"
               (lambda ()
                 (cfwm-dock--schedule-prompt
                  controller
                  (lambda ()
                    (let ((childframe-wm-default-controller controller))
                      (call-interactively #'childframe-wm-open-buffer))))))
         (cons "在新窗格打开文件…"
               (lambda ()
                 (cfwm-dock--schedule-prompt
                  controller
                  (lambda ()
                    (let ((childframe-wm-default-controller controller))
                      (call-interactively #'childframe-wm-open-file)))))))))

;;;; Mouse dispatch

(defun cfwm-dock--dispatch-click (info event)
  "Execute the primary left-click action for INFO at EVENT."
  (let ((kind (plist-get info :kind))
        (controller (or (plist-get info :controller) (cfwm-dock--controller))))
    (pcase kind
      ('pane (cfwm-dock--activate-pane controller (plist-get info :id)))
      ('workspace (cfwm-dock--switch-workspace controller (plist-get info :workspace)))
      ('ws-add
       (cfwm-dock--schedule-prompt controller #'cfwm-dock--prompt-new-workspace controller))
      ('overflow (cfwm-dock--overflow-menu event controller (plist-get info :overflow-ids)))
      ('layout-toggle
       (when controller
         (let ((next (if (eq (cfwm--controller-layout controller) 'tiled) 'floating 'tiled)))
           (childframe-wm-set-layout controller next)
           (message "布局：%s" (cfwm-layout-label next)))))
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

(defun childframe-wm-dock-close-clicked (event)
  "Handle middle-click on dock buttons, or pass through to native tab bar."
  (interactive "e")
  (let ((info (cfwm-dock--event-info event)))
    (cond
     ((and info (eq (plist-get info :kind) 'pane))
      (childframe-wm-close (plist-get info :controller) (plist-get info :id)))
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

(defvar childframe-wm-dock-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map [tab-bar down-mouse-1] #'cfwm-dock--mouse-down-1)
    (define-key map [tab-bar mouse-1] #'cfwm-dock--mouse-1)
    (define-key map [tab-bar drag-mouse-1] #'cfwm-dock--drag-mouse-1)
    (define-key map [tab-bar mouse-2] #'childframe-wm-dock-close-clicked)
    (define-key map [tab-bar down-mouse-3] #'cfwm-dock--context-menu)
    (define-key map [tab-bar mouse-3] #'cfwm-dock--mouse-3-up)
    map)
  "Keymap active while `childframe-wm-dock-mode' is enabled.")

;;;; Enable / disable lifecycle

(defun childframe-wm-dock-enable ()
  "Install the adaptive dock in `tab-bar-format' and redraw."
  (unless (bound-and-true-p tab-bar-mode)
    (setq cfwm-dock--owns-tab-bar t)
    (tab-bar-mode 1))
  (cfwm-dock--restyle)
  (when (fboundp 'cfwm-surface--theme-changed)
    (add-hook 'enable-theme-functions #'cfwm-surface--theme-changed)
    (add-hook 'disable-theme-functions #'cfwm-surface--theme-changed))
  (let ((cleaned (seq-remove
                  (lambda (item)
                    (memq item '(childframe-wm-dock-tabs
                                 cfwm-dock-format-left
                                 cfwm-dock-format-right)))
                  tab-bar-format)))
    (if (and cfwm-dock--owns-tab-bar
             (<= (length (ignore-errors (tab-bar-tabs))) 1))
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
  (force-mode-line-update t))

(defun childframe-wm-dock-disable ()
  "Remove the dock from `tab-bar-format' and restore the prior tab-bar setup."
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
    (tab-bar-mode -1))
  (setq cfwm-dock--pressed nil
        cfwm-dock--consumed-mouse-3 nil)
  (force-mode-line-update t))

(provide 'childframe-wm-dock)
;;; childframe-wm-dock.el ends here
