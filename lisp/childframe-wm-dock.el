;;; childframe-wm-dock.el --- Productized top-bar taskbar for childframe-wm -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the top-bar taskbar of the window manager.
;;
;; Adaptive layout:
;;
;; 1. Standalone 3-zone bar (when `childframe-wm-dock-mode' enabled `tab-bar-mode'
;;    itself and no extra native Emacs tabs exist):
;;
;;      [ main ]  docs  +        README.md  [ *scratch* ]        平铺 ▾   主窗
;;      ├─ Workspaces ──┤        ├──── Active panes ────┤        ├─ Controls ─┤
;;
;; 2. Coexist right-aligned bar (when the user already runs native Emacs
;;    `tab-bar-mode' or opens multiple native tabs): preserves native tabs on
;;    the left and renders the same refined flat pills cleanly on the right.
;;
;; Mouse semantics (all left clicks fire on `mouse-1' release so child-frame
;; focus never bounces back to the parent frame, and right clicks open native
;; context menus instead of Emacs's tab-bar menu):
;;
;; - Workspace pill: left switch (or exit home), middle delete, right menu
;;   (rename, new, delete, jump to any pane inside that workspace).
;; - `+' button: prompt for a new workspace name (RET accepts default).
;; - Pane pill: left focus/restore (or minimize if already focused; cleanly
;;   exits solo/home states), middle close, right menu (focus/minimize,
;;   float/tile, solo, swap master, move workspace, close).
;; - `+N ▾' overflow pill: click to pick any folded pane.
;; - Layout split button (`平铺 ▾' / `浮动 ▾'): left on label toggles tiled vs
;;   floating; left on `▾' or right anywhere opens the layout & arrange menu
;;   (master/grid/columns presets, balance, toggle float, undo); middle balances.
;; - Home pill (`主窗'): toggles hiding/restoring the active workspace's panes,
;;   highlighted strictly when `cfwm-home-state' is active.

;;; Code:

(require 'cl-lib)
(require 'tab-bar)
(require 'childframe-wm-theme)

(declare-function childframe-wm-restore "childframe-wm" (controller id))
(declare-function childframe-wm-minimize "childframe-wm" (controller id))
(declare-function childframe-wm-focus "childframe-wm" (controller id))
(declare-function childframe-wm-close "childframe-wm" (controller id))
(declare-function childframe-wm-open-buffer "childframe-wm" (buffer))
(declare-function childframe-wm-open-file "childframe-wm" (file))
(declare-function childframe-wm-set-layout "childframe-wm" (controller layout))
(declare-function childframe-wm-set-floating "childframe-wm" (controller id floating))
(declare-function childframe-wm-toggle-float "childframe-wm" (&optional controller id))
(declare-function childframe-wm-arrange "childframe-wm" (style &optional controller))
(declare-function childframe-wm-balance "childframe-wm" (&optional controller))
(declare-function childframe-wm-undo "childframe-wm" (&optional controller))
(declare-function childframe-wm-swap-master "childframe-wm" (controller id))
(declare-function childframe-wm-toggle-maximize-focused "childframe-wm" ())
(declare-function childframe-wm-move-workspace "childframe-wm" (controller id workspace))
(declare-function childframe-wm-switch-workspace "childframe-wm" (controller workspace))
(declare-function childframe-wm-add-workspace "childframe-wm" (controller name))
(declare-function childframe-wm-rename-workspace "childframe-wm" (controller from to))
(declare-function childframe-wm-delete-workspace "childframe-wm" (controller workspace &optional target))
(declare-function childframe-wm-home "childframe-wm" ())
(declare-function childframe-wm-layout-cycle "childframe-wm" ())
(declare-function cfwm-layout-label "childframe-wm" (layout))
(declare-function cfwm--stable-windows "childframe-wm" (controller))
(declare-function cfwm--window-record "childframe-wm" (controller id))
(declare-function cfwm--window-id "childframe-wm-record" (window))
(declare-function cfwm--window-title "childframe-wm-record" (window))
(declare-function cfwm--window-state "childframe-wm-record" (window))
(declare-function cfwm--window-workspace "childframe-wm-record" (window))
(declare-function cfwm--window-tabs "childframe-wm-record" (window))
(declare-function cfwm--window-floating "childframe-wm-record" (window))
(declare-function cfwm--window-popup "childframe-wm-record" (window))
(declare-function cfwm--focused "childframe-wm" (controller))
(declare-function cfwm--current-pane "childframe-wm" (controller))
(declare-function cfwm--home-active-p "childframe-wm" (controller))
(declare-function cfwm--solo-active-p "childframe-wm" (controller))
(declare-function cfwm--exit-solo "childframe-wm" (controller &optional focus-id))
(declare-function cfwm--live-frame-p "childframe-wm-record" (frame))
(declare-function cfwm--top-frame "childframe-wm" (&optional frame))
(declare-function cfwm--controller-active "childframe-wm" (controller))
(declare-function cfwm--controller-workspaces "childframe-wm" (controller))
(declare-function cfwm--controller-stack "childframe-wm" (controller))
(declare-function cfwm--controller-layout "childframe-wm" (controller))
(declare-function cfwm--controller-parent "childframe-wm" (controller))
(declare-function cfwm-surface--theme-changed "childframe-wm-surface" (&rest _))
(defvar childframe-wm-default-controller)
(defvar childframe-wm-tile-style)

;;;; Faces

(defface cfwm-dock-entry
  '((t :inherit tab-bar))
  "An open, unfocused pane in the active workspace."
  :group 'childframe-wm)

(defface cfwm-dock-entry-focused
  '((t :inherit tab-bar-tab :weight bold))
  "The currently focused pane in the active workspace."
  :group 'childframe-wm)

(defface cfwm-dock-entry-minimized
  '((t :inherit (tab-bar shadow) :slant italic))
  "A minimized pane in the active workspace."
  :group 'childframe-wm)

(defface cfwm-dock-entry-overflow
  '((t :inherit (tab-bar shadow)))
  "The overflow dropdown pill for folded panes."
  :group 'childframe-wm)

(defface cfwm-dock-ws-active
  '((t :inherit tab-bar-tab :weight bold))
  "The active workspace pill."
  :group 'childframe-wm)

(defface cfwm-dock-ws-inactive
  '((t :inherit tab-bar))
  "An inactive workspace pill."
  :group 'childframe-wm)

(defface cfwm-dock-layout
  '((t :inherit tab-bar-tab :weight bold))
  "The layout control pill in `tiled' mode."
  :group 'childframe-wm)

(defface cfwm-dock-layout-floating
  '((t :inherit tab-bar-tab :weight bold))
  "The layout control pill when the workspace is in global `floating' mode."
  :group 'childframe-wm)

(defface cfwm-dock-home
  '((t :inherit tab-bar))
  "The home/desktop toggle button when panes are shown."
  :group 'childframe-wm)

(defface cfwm-dock-home-active
  '((t :inherit tab-bar-tab :weight bold))
  "The home/desktop toggle button while panes are parked at home."
  :group 'childframe-wm)

(defface cfwm-dock-separator
  '((t :inherit (tab-bar shadow)))
  "Subtle vertical divider between dock sections."
  :group 'childframe-wm)

;;;; Layout metrics & state

(defconst childframe-wm-dock--title-width 16
  "Characters of a pane title kept before truncation.")

(defconst childframe-wm-dock--add-tab-width 3
  "Cells the native tab bar's add button needs.")

(defconst childframe-wm-dock--tab-cells 18
  "Cells reserved per real native tab in coexist mode.")

(defconst cfwm-dock--zone-gap-cells 2
  "Minimum character-cell gap separating zones in standalone 3-zone mode.")

(defun cfwm-dock--zone-gap (frame)
  "Return the minimum pixel gap between dock zones on FRAME."
  (* cfwm-dock--zone-gap-cells (max 1 (frame-char-width frame))))

(defvar cfwm-dock--owns-tab-bar nil
  "Non-nil when the dock turned `tab-bar-mode' on itself.")

(defvar cfwm-dock--added-align-right nil
  "Non-nil when the dock inserted `tab-bar-format-align-right' in coexist mode.")

(defvar cfwm-dock--saved-tab-bar-format nil
  "Original `tab-bar-format' saved when the dock takes over standalone mode.")

(defvar cfwm-dock--standalone-active nil
  "Non-nil when `tab-bar-format' currently holds the 3-zone standalone format.")

(defvar cfwm-dock--pressed nil
  "Dock target plist recorded on `down-mouse-1' until `mouse-1' completes.")

(defvar cfwm-dock--consumed-mouse-3 nil
  "Non-nil when `down-mouse-3' opened a dock menu so `mouse-3' is ignored.")

;;;; Styling

(defun cfwm-dock--bar-background (frame palette)
  "Return the true tab-bar background on FRAME, falling back to PALETTE's bar."
  (let ((tb (and (cfwm--live-frame-p frame)
                 (face-background 'tab-bar frame t))))
    (if (and (stringp tb) (cfwm-theme--rgb tb))
        tb
      (plist-get palette :bar))))

(defun cfwm-dock--restyle (&optional frame)
  "Align dock faces cleanly with FRAME's current theme palette."
  (let* ((top (cfwm--top-frame (or frame (selected-frame))))
         (palette (childframe-wm-palette (and (cfwm--live-frame-p top) top)))
         (dark (plist-get palette :dark))
         (bar-bg (cfwm-dock--bar-background top palette))
         (surface (plist-get palette :surface))
         (line (plist-get palette :line))
         (ink (plist-get palette :ink))
         (muted (plist-get palette :ink-muted))
         (accent (plist-get palette :accent))
         ;; Lift the focused pane pill subtly off the bar so it reads cleanly
         ;; without harsh box borders.
         (pill-bg (let* ((s (cfwm-theme--rgb surface))
                         (b (cfwm-theme--rgb bar-bg)))
                    (if (and s b)
                        (let ((lifted (cfwm-theme--lightness
                                       bar-bg (if dark 0.08 -0.07))))
                          (if (> (childframe-wm-palette-contrast surface bar-bg)
                                 (childframe-wm-palette-contrast lifted bar-bg))
                              surface
                            lifted))
                      surface)))
         (ws-bg (let ((a (cfwm-theme--rgb accent))
                      (b (cfwm-theme--rgb bar-bg)))
                  (if (and a b)
                      (cfwm-theme--hex (cfwm-theme--mix a b (if dark 0.28 0.20)))
                    pill-bg)))
         (overflow-bg (let ((a (cfwm-theme--rgb pill-bg))
                            (b (cfwm-theme--rgb bar-bg)))
                        (if (and a b)
                            (cfwm-theme--hex (cfwm-theme--mix a b 0.55))
                          bar-bg)))
         (entry-fg (let ((a (cfwm-theme--rgb ink))
                         (b (cfwm-theme--rgb muted)))
                     (cfwm-theme--readable
                      (if (and a b)
                          (cfwm-theme--hex (cfwm-theme--mix a b 0.45))
                        muted)
                      bar-bg 4.5)))
         (muted-fg (cfwm-theme--readable muted bar-bg 4.5))
         (pill-fg (cfwm-theme--readable ink pill-bg 4.5))
         (ws-fg (cfwm-theme--readable ink ws-bg 4.5))
         (overflow-fg (cfwm-theme--readable muted overflow-bg 4.5)))
    (set-face-attribute 'cfwm-dock-entry nil
                        :inherit 'tab-bar
                        :background bar-bg
                        :foreground entry-fg
                        :weight 'normal
                        :slant 'normal
                        :underline nil
                        :box nil)
    (set-face-attribute 'cfwm-dock-entry-focused nil
                        :inherit 'tab-bar
                        :background pill-bg
                        :foreground pill-fg
                        :weight 'bold
                        :slant 'normal
                        :underline (list :color accent :position t)
                        :box nil)
    (set-face-attribute 'cfwm-dock-entry-minimized nil
                        :inherit 'tab-bar
                        :background bar-bg
                        :foreground muted-fg
                        :slant 'italic
                        :weight 'normal
                        :underline nil
                        :box nil)
    (set-face-attribute 'cfwm-dock-entry-overflow nil
                        :inherit 'tab-bar
                        :background overflow-bg
                        :foreground overflow-fg
                        :weight 'normal
                        :slant 'normal
                        :underline nil
                        :box nil)
    (set-face-attribute 'cfwm-dock-ws-active nil
                        :inherit 'tab-bar
                        :background ws-bg
                        :foreground ws-fg
                        :weight 'bold
                        :slant 'normal
                        :underline nil
                        :box nil)
    (set-face-attribute 'cfwm-dock-ws-inactive nil
                        :inherit 'tab-bar
                        :background bar-bg
                        :foreground muted-fg
                        :weight 'normal
                        :slant 'normal
                        :underline nil
                        :box nil)
    (set-face-attribute 'cfwm-dock-layout nil
                        :inherit 'tab-bar
                        :background pill-bg
                        :foreground pill-fg
                        :weight 'bold
                        :slant 'normal
                        :underline nil
                        :box nil)
    (set-face-attribute 'cfwm-dock-layout-floating nil
                        :inherit 'tab-bar
                        :background ws-bg
                        :foreground ws-fg
                        :weight 'bold
                        :slant 'normal
                        :underline nil
                        :box nil)
    (set-face-attribute 'cfwm-dock-home nil
                        :inherit 'tab-bar
                        :background bar-bg
                        :foreground muted-fg
                        :weight 'normal
                        :slant 'normal
                        :underline nil
                        :box nil)
    (set-face-attribute 'cfwm-dock-home-active nil
                        :inherit 'tab-bar
                        :background ws-bg
                        :foreground ws-fg
                        :weight 'bold
                        :slant 'normal
                        :underline nil
                        :box nil)
    (set-face-attribute 'cfwm-dock-separator nil
                        :inherit 'tab-bar
                        :background bar-bg
                        :foreground line
                        :weight 'normal
                        :underline nil
                        :box nil)))

;;;; Controller lookup & helpers

(defun cfwm-dock--frame ()
  "Return the top-level frame whose tab bar is being formatted."
  (or (frame-parent (selected-frame)) (selected-frame)))

(defun cfwm-dock--controller (&optional frame)
  "Return the live controller attached to FRAME (default selected top frame)."
  (let ((frame (or frame (cfwm-dock--frame))))
    (or (and (cfwm--live-frame-p frame)
             (frame-parameter frame 'cfwm-controller))
        (and (boundp 'childframe-wm-default-controller)
             childframe-wm-default-controller
             (let ((owner (cfwm--controller-parent
                           childframe-wm-default-controller)))
               (or (null owner)
                   (not (cfwm--live-frame-p owner))
                   (eq owner frame)))
             childframe-wm-default-controller))))

(defun cfwm-dock--standalone-p (&optional frame)
  "Return non-nil when the dock owns the full top bar on FRAME."
  (let ((frame (or frame (cfwm-dock--frame))))
    (and cfwm-dock--standalone-active
         (<= (length (ignore-errors (tab-bar-tabs frame))) 1))))

(defun cfwm-dock--width (entries)
  "Return the approximate pixel width ENTRIES occupy in the tab bar."
  (apply #'+ 0 (mapcar (lambda (entry)
                         (let ((label (nth 2 entry)))
                           (if (stringp label)
                               (if (display-graphic-p)
                                   (string-pixel-width label)
                                 (* (frame-char-width) (string-width label)))
                             0)))
                       entries)))

(defun cfwm-dock--reserved-width (frame)
  "Return the pixels native Emacs tabs need on FRAME in coexist mode."
  (* (frame-char-width frame)
     (+ childframe-wm-dock--add-tab-width
        (* childframe-wm-dock--tab-cells
           (length (ignore-errors (tab-bar-tabs frame)))))))

(defun cfwm-dock--entry-workspace (entry)
  "Return the workspace symbol attached to dock ENTRY, or nil."
  (let ((label (nth 2 entry)))
    (and (stringp label) (> (length label) 0)
         (get-text-property 0 'cfwm-workspace label))))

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

;;;; Building dock zones

(defun cfwm-dock--workspace-items (controller)
  "Return workspace buttons for CONTROLLER plus the `+' creation button."
  (let ((active (cfwm--controller-active controller))
        (all-wins (cfwm--stable-windows controller)))
    (append
     (mapcar (lambda (workspace)
               (let* ((count (length (seq-filter
                                      (lambda (w)
                                        (eq (cfwm--window-workspace w) workspace))
                                      all-wins)))
                      (is-active (eq workspace active)))
                 (list (intern (format "cfwm-dock-ws-%s" workspace))
                       'menu-item
                       (propertize (format " %s " workspace)
                                   'face (if is-active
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
         (home-active (cfwm--home-active-p controller))
         (minimized (eq (cfwm--window-state window) 'minimized))
         (focused (and (not home-active)
                       (not minimized)
                       (eq id (cfwm--focused controller))))
         (floating (and (eq (cfwm--controller-layout controller) 'tiled)
                        (or (cfwm--window-floating window)
                            (cfwm--window-popup window))))
         (tabs-n (length (cfwm--window-tabs window)))
         (name (truncate-string-to-width
                title childframe-wm-dock--title-width nil nil "…"))
         (prefix (cond (minimized "− ")
                       (floating "◇ ")
                       (t "")))
         (suffix (if (> tabs-n 1) (format "·%d" tabs-n) ""))
         (face (cond (minimized 'cfwm-dock-entry-minimized)
                     (focused 'cfwm-dock-entry-focused)
                     (t 'cfwm-dock-entry)))
         (state-desc (cond (minimized "已最小化")
                           (floating "浮动")
                           (focused "当前聚焦")
                           (t "打开")))
         (click-hint (cond (minimized "恢复并聚焦")
                           (focused "最小化收起")
                           (t "聚焦"))))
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
          :help (format "%s（%s）— 左键%s，中键关闭，右键菜单"
                        title state-desc click-hint))))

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
  "Select pane entries from WINDOWS fitting within BUDGET pixels.
Keeps most-recently-focused panes first, renders survivors in stable open
order, and folds any remaining panes into a clickable `+N ▾' pill."
  (when (and windows (> budget 0))
    (let* ((all-entries (mapcar (lambda (w) (cons (cfwm--window-id w)
                                                  (cfwm-dock--pane-entry controller w)))
                                windows))
           (gap-entry (cfwm-dock--spacer 'cfwm-dock-pane-gap 1))
           (gap-w (cfwm-dock--width (list gap-entry)))
           (full-w (+ (cfwm-dock--width (mapcar #'cdr all-entries))
                      (* gap-w (max 0 (1- (length all-entries)))))))
      (if (<= full-w budget)
          (cfwm-dock--intersperse (mapcar #'cdr all-entries) 'cfwm-dock-pgap)
        (let* ((recent (cfwm--controller-stack controller))
               (ranked (sort (copy-sequence windows)
                             (lambda (a b)
                               (let ((pa (cl-position (cfwm--window-id a) recent))
                                     (pb (cl-position (cfwm--window-id b) recent)))
                                 (< (or pa most-positive-fixnum)
                                    (or pb most-positive-fixnum))))))
               (ov-reserve (cfwm-dock--width
                            (list (cfwm-dock--overflow-entry controller '(w0)))))
               (pane-budget (max 0 (- budget ov-reserve gap-w)))
               (kept-ids nil)
               (used 0))
          (dolist (win ranked)
            (let* ((id (cfwm--window-id win))
                   (entry (cdr (assq id all-entries)))
                   (w (+ (cfwm-dock--width (list entry))
                         (if kept-ids gap-w 0))))
              (when (<= (+ used w) pane-budget)
                (push id kept-ids)
                (setq used (+ used w)))))
          (let* ((shown (cl-loop for pair in all-entries
                                 when (memq (car pair) kept-ids)
                                 collect (cdr pair)))
                 (hidden (cl-loop for pair in all-entries
                                  unless (memq (car pair) kept-ids)
                                  collect (car pair)))
                 (with-gaps (cfwm-dock--intersperse shown 'cfwm-dock-pgap)))
            (if hidden
                (append with-gaps
                        (when with-gaps (list (cfwm-dock--spacer 'cfwm-dock-ov-gap 1)))
                        (list (cfwm-dock--overflow-entry controller hidden)))
              with-gaps)))))))

(defun cfwm-dock--intersperse (entries prefix)
  "Insert 1-space seamless gaps between ENTRIES with unique keys from PREFIX."
  (let ((out nil)
        (idx 0))
    (dolist (entry entries)
      (when out
        (setq idx (1+ idx))
        (push (cfwm-dock--spacer (intern (format "%s-%d" prefix idx)) 1) out))
      (push entry out))
    (nreverse out)))

(defun cfwm-dock--control-items (controller)
  "Return the right-edge control entries: layout split button and home pill."
  (let* ((layout (cfwm--controller-layout controller))
         (name (cfwm-layout-label layout))
         (layout-face (if (eq layout 'floating)
                          'cfwm-dock-layout-floating
                        'cfwm-dock-layout))
         (home-active (cfwm--home-active-p controller))
         (layout-body
          (list 'cfwm-dock-layout 'menu-item
                (propertize (format " %s " name)
                            'face layout-face
                            'pointer 'hand
                            'cfwm-dock t
                            'cfwm-dock-kind 'layout-toggle
                            'cfwm-controller controller)
                #'ignore
                :help (format "当前布局：%s — 左键切换平铺/浮动，中键均衡，右键打开布局菜单" name)))
         (layout-caret
          (list 'cfwm-dock-layout-menu 'menu-item
                (propertize "▾ "
                            'face layout-face
                            'pointer 'hand
                            'cfwm-dock t
                            'cfwm-dock-kind 'layout-menu
                            'cfwm-controller controller)
                #'ignore
                :help "打开布局与重排菜单（主副栏 / 网格 / 多列 / 均衡 / 浮起）"))
         (home-btn
          (list 'cfwm-dock-home 'menu-item
                (propertize " 主窗 "
                            'face (if home-active
                                      'cfwm-dock-home-active
                                    'cfwm-dock-home)
                            'pointer 'hand
                            'cfwm-dock t
                            'cfwm-dock-kind 'home
                            'cfwm-controller controller)
                #'ignore
                :help (if home-active
                          "当前在主窗口 — 左键恢复全部窗格"
                        "收起窗格回到主窗口（再点恢复）"))))
    (list layout-body
          layout-caret
          (cfwm-dock--spacer 'cfwm-dock-ctrl-gap 1)
          home-btn
          (cfwm-dock--spacer 'cfwm-dock-right-pad 1))))

(defun cfwm-dock--workspaces-by-priority (controller &optional buttons)
  "Return workspace BUTTONS of CONTROLLER ordered active first and `+' last."
  (let* ((buttons (or buttons (cfwm-dock--workspace-items controller)))
         (active (cfwm--controller-active controller))
         (rank (lambda (entry)
                 (cond
                  ((eq (cfwm-dock--entry-workspace entry) active) 0)
                  ((eq (car entry) 'cfwm-dock-ws-add) 2)
                  (t 1)))))
    (seq-sort (lambda (one other)
                (< (funcall rank one) (funcall rank other)))
              buttons)))

(defun cfwm-dock--fit-workspaces (controller budget)
  "Return workspace pills fitting within BUDGET pixels, in declaration order."
  (let* ((all-buttons (cfwm-dock--workspace-items controller))
         (active-ws (cfwm--controller-active controller))
         (gap-w (cfwm-dock--width (list (cfwm-dock--spacer 'cfwm-dock-ws-g 1))))
         (chosen-keys nil)
         (active-visible nil)
         (used 0))
    (dolist (entry (cfwm-dock--workspaces-by-priority controller all-buttons))
      (let* ((w (+ (cfwm-dock--width (list entry)) (if chosen-keys gap-w 0)))
             (ws (cfwm-dock--entry-workspace entry))
             (is-active (and ws (eq ws active-ws)))
             (is-add (eq (car entry) 'cfwm-dock-ws-add)))
        (when (and (or (not is-add) active-visible)
                   (<= (+ used w) budget))
          (push (car entry) chosen-keys)
          (setq used (+ used w))
          (when is-active (setq active-visible t)))))
    (cfwm-dock--intersperse
     (seq-filter (lambda (entry) (memq (car entry) chosen-keys)) all-buttons)
     'cfwm-dock-wgap)))

;;;; Formatting entry points

(defun cfwm-dock--active-windows (controller)
  "Return CONTROLLER's windows belonging to its active workspace in stable order."
  (let ((active (cfwm--controller-active controller)))
    (seq-filter (lambda (w) (eq (cfwm--window-workspace w) active))
                (cfwm--stable-windows controller))))

(defun cfwm-dock--center-spacer (frame left-px mid-px right-px frame-px)
  "Return a spacer entry positioning the middle pane zone optically centred."
  (let* ((gap (cfwm-dock--zone-gap frame))
         (ideal (/ (- frame-px mid-px) 2))
         (min-x (+ left-px gap))
         (max-x (- frame-px right-px mid-px gap))
         (target (max min-x (min ideal max-x))))
    (if (display-graphic-p)
        (list 'cfwm-dock-center-align 'menu-item
              (propertize " "
                          'face 'cfwm-dock-ws-inactive
                          'display `(space :align-to (,target))
                          'cfwm-dock t
                          'cfwm-dock-kind 'blank)
              #'ignore)
      (cfwm-dock--spacer 'cfwm-dock-center-align 2))))

(defun cfwm-dock-format-left ()
  "Standalone `tab-bar-format' entry for the left (workspaces) and middle (panes).
If the user opens more than one native Emacs tab, falls back to displaying
native tabs on the left while `cfwm-dock-format-right' switches to compact mode."
  (let* ((frame (cfwm-dock--frame))
         (controller (cfwm-dock--controller frame)))
    (cond
     ((> (length (ignore-errors (tab-bar-tabs frame))) 1)
      (append (tab-bar-format-tabs) (tab-bar-format-add-tab)))
     ((null controller) nil)
     (t
      (let* ((frame-px (frame-pixel-width frame))
             (gap (cfwm-dock--zone-gap frame))
             (controls (cfwm-dock--control-items controller))
             (right-px (cfwm-dock--width controls))
             (left-pad (list (cfwm-dock--spacer 'cfwm-dock-left-pad 1)))
             (pad-px (cfwm-dock--width left-pad))
             (ws-budget (max 0 (- frame-px right-px pad-px gap)))
             (workspaces (cfwm-dock--fit-workspaces controller ws-budget))
             (left-items (append left-pad workspaces))
             (left-px (cfwm-dock--width left-items))
             (mid-budget (max 0 (- frame-px left-px right-px (* 2 gap))))
             (panes (cfwm-dock--fit-panes controller
                                          (cfwm-dock--active-windows controller)
                                          mid-budget))
             (mid-px (cfwm-dock--width panes)))
        (append left-items
                (when panes
                  (cons (cfwm-dock--center-spacer frame left-px mid-px right-px frame-px)
                        panes))))))))

(defun cfwm-dock-format-right ()
  "Standalone `tab-bar-format' entry for the right control zone.
When multiple native Emacs tabs are present, renders the full compact right bar."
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
         (used (+ (cfwm-dock--width controls)
                  (cfwm-dock--width (list sep-ctrl))))
         (ws-budget (max 0 (- budget used)))
         (workspaces (cfwm-dock--fit-workspaces controller ws-budget))
         (_ (setq used (+ used (cfwm-dock--width workspaces))))
         (pane-budget (max 0 (- budget used (cfwm-dock--width (list sep-pane)))))
         (panes (cfwm-dock--fit-panes controller
                                      (cfwm-dock--active-windows controller)
                                      pane-budget)))
    (append panes
            (when (and panes workspaces) (list sep-pane))
            workspaces
            (when (or panes workspaces) (list sep-ctrl))
            controls)))

(defun childframe-wm-dock-tabs ()
  "Return the dock's `tab-bar-format' entries for the selected frame."
  (cfwm-dock-tabs))

(defun cfwm-dock-tabs ()
  "Return all visible dock `tab-bar-format' entries for the selected frame."
  (let* ((frame (cfwm-dock--frame))
         (controller (cfwm-dock--controller frame)))
    (when controller
      (if (cfwm-dock--standalone-p frame)
          (append (cfwm-dock-format-left) (cfwm-dock-format-right))
        (cfwm-dock--coexist-entries controller frame)))))

(defun cfwm-dock-labels ()
  "Return the dock's button labels as one string, without text properties.
Empty when no controller is active."
  (let ((entries (cfwm-dock-tabs)))
    (substring-no-properties
     (mapconcat (lambda (entry)
                  (if (eq (nth 1 entry) 'menu-item) (nth 2 entry) ""))
                entries ""))))

;;;; Mouse hit-testing

(defun cfwm-dock--event-info (event)
  "Return property plist for the dock button hit by EVENT, or nil."
  (let* ((posn (event-start event))
         (ps (posn-string posn))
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

(defun cfwm--dock-item-p (event)
  "Return non-nil when EVENT clicked any button belonging to the dock."
  (and (cfwm-dock--event-info event) t))

(defun cfwm--dock-target ()
  "Return (CONTROLLER . ID) for the pane button under `last-command-event'."
  (let ((info (cfwm-dock--event-info last-command-event)))
    (when (and info (eq (plist-get info :kind) 'pane))
      (cons (plist-get info :controller) (plist-get info :id)))))

(defun cfwm-dock--workspace-target ()
  "Return (CONTROLLER . WORKSPACE) for the workspace button under click."
  (let ((info (cfwm-dock--event-info last-command-event)))
    (when (and info (eq (plist-get info :kind) 'workspace))
      (cons (plist-get info :controller) (plist-get info :workspace)))))

(defun cfwm-dock--same-target-p (a b)
  "Return non-nil when dock event plists A and B name the same control."
  (and a b
       (eq (plist-get a :kind) (plist-get b :kind))
       (eq (plist-get a :id) (plist-get b :id))
       (eq (plist-get a :workspace) (plist-get b :workspace))))

;;;; Actions

(defun cfwm-dock--activate-pane (controller id)
  "Focus or toggle-minimize pane ID in CONTROLLER cleanly.
Restores cleanly from home or solo states so other panes are never stranded."
  (let ((window (and controller id (cfwm--window-record controller id))))
    (when window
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
        (childframe-wm-focus controller id))))))

(defun childframe-wm-dock-activate ()
  "Focus or toggle the pane whose dock button was clicked."
  (interactive)
  (let ((target (cfwm--dock-target)))
    (when (and (car target) (cdr target))
      (cfwm-dock--activate-pane (car target) (cdr target)))))

(defun cfwm-dock--switch-workspace (controller workspace)
  "Switch CONTROLLER to WORKSPACE, exiting home if clicking the active one."
  (when (and controller workspace)
    (if (and (eq workspace (cfwm--controller-active controller))
             (cfwm--home-active-p controller))
        (childframe-wm-home)
      (childframe-wm-switch-workspace controller workspace))))

(defun childframe-wm-dock-switch-workspace ()
  "Switch to the workspace whose button was clicked."
  (interactive)
  (let ((target (cfwm-dock--workspace-target)))
    (when (and (car target) (cdr target))
      (cfwm-dock--switch-workspace (car target) (cdr target)))))

(defun cfwm-dock--fresh-workspace-name (controller)
  "Return an unused default workspace name string for CONTROLLER."
  (let* ((existing (cfwm--controller-workspaces controller))
         (n (1+ (length existing)))
         (name (format "work%d" n)))
    (while (memq (intern name) existing)
      (setq n (1+ n)
            name (format "work%d" n)))
    name))

(defun cfwm-dock--prompt-new-workspace (controller)
  "Prompt for a workspace name (with default) and create it in CONTROLLER."
  (when controller
    (let* ((default (cfwm-dock--fresh-workspace-name controller))
           (raw (if noninteractive
                    default
                  (string-trim
                   (read-string (format "新建工作区名称（回车默认 %s）: " default)
                                nil nil default))))
           (name (intern (if (string-empty-p raw) default raw))))
      (childframe-wm-add-workspace controller name)
      (message "已切换到新工作区 %s（可打开缓冲区或点击其他工作区返回）" name)
      name)))

(defun childframe-wm-dock-new-workspace ()
  "Create a new workspace and switch to it."
  (interactive)
  (let ((controller (cfwm-dock--controller)))
    (when controller
      (cfwm-dock--prompt-new-workspace controller))))

(defun cfwm-dock--prompt-rename-workspace (controller workspace)
  "Prompt for a new name for WORKSPACE in CONTROLLER."
  (let* ((raw (string-trim
               (read-string (format "重命名工作区 %s 为: " workspace)
                            (symbol-name workspace)))))
    (when (string-empty-p raw)
      (user-error "工作区名称不能为空"))
    (childframe-wm-rename-workspace controller workspace (intern raw))))

(defun cfwm-dock--confirm-delete-workspace (controller workspace)
  "Delete WORKSPACE from CONTROLLER, asking when it holds panes."
  (let* ((spaces (cfwm--controller-workspaces controller))
         (count (length (seq-filter
                         (lambda (w) (eq (cfwm--window-workspace w) workspace))
                         (cfwm--stable-windows controller)))))
    (if (not (cdr spaces))
        (message "只有一个工作区，无法删除")
      (when (or (= count 0)
                noninteractive
                (y-or-n-p (format "删除工作区 %s（%d 个窗格将移至相邻工作区）? "
                                  workspace count)))
        (let ((dest (childframe-wm-delete-workspace controller workspace)))
          (message "已删除工作区 %s，当前工作区：%s" workspace dest))))))

;;;; Native popup context menus

(defun cfwm-dock--run-menu (event title items)
  "Display popup menu TITLE with ITEMS at EVENT and run the selected callback.
ITEMS is a list of `(LABEL . FN)' pairs or `:sep' dividers; items with a nil
FN are displayed disabled."
  (let ((menu (make-sparse-keymap title))
        (idx 0))
    (dolist (item items)
      (setq idx (1+ idx))
      (let ((sym (intern (format "cfwm-menu-%d" idx))))
        (if (eq item :sep)
            (define-key-after menu (vector sym) '(menu-item "--"))
          (let ((label (car item))
                (fn (cdr item)))
            (if (functionp fn)
                (define-key-after menu (vector sym)
                  `(menu-item ,label ,fn))
              (define-key-after menu (vector sym)
                `(menu-item ,label ignore :enable nil)))))))
    (let ((chosen (x-popup-menu event menu)))
      (when chosen
        (let ((cmd (lookup-key menu (apply #'vector chosen))))
          (when (and (functionp cmd) (not (eq cmd #'ignore)))
            (funcall cmd)))))))

(defun cfwm-dock--layout-menu (event controller)
  "Show the layout & arrange popup menu at EVENT for CONTROLLER."
  (let* ((layout (cfwm--controller-layout controller))
         (cur-id (cfwm--current-pane controller))
         (cur-win (and cur-id (cfwm--window-record controller cur-id)))
         (cur-float (and cur-win
                         (or (cfwm--window-floating cur-win)
                             (cfwm--window-popup cur-win))))
         (style childframe-wm-tile-style)
         (items
          (delq
           nil
           (list
            (cons (if (eq layout 'tiled)
                      "切换为全局浮动模式"
                    "切换为平铺模式")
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
                  (lambda () (ignore-errors (childframe-wm-undo controller))))))))
    (cfwm-dock--run-menu event "布局与重排" items)))

(defun cfwm-dock--pane-menu (event controller id)
  "Show the context menu for pane ID of CONTROLLER at EVENT."
  (let ((window (cfwm--window-record controller id)))
    (when window
      (let* ((minimized (eq (cfwm--window-state window) 'minimized))
             (floating (or (cfwm--window-floating window)
                           (cfwm--window-popup window)))
             (solo (cfwm--solo-active-p controller))
             (cur-ws (cfwm--window-workspace window))
             (others (remq cur-ws (cfwm--controller-workspaces controller)))
             (items
              (append
               (list
                (cons (if minimized "恢复并聚焦" "最小化收起")
                      (lambda ()
                        (if minimized
                            (childframe-wm-restore controller id)
                          (childframe-wm-minimize controller id))))
                (cons (if floating "沉回平铺布局" "单独浮起窗格")
                      (lambda ()
                        (childframe-wm-set-floating controller id (not floating))))
                (cons (if solo "恢复全部窗格" "独显此窗格")
                      (lambda ()
                        (childframe-wm-focus controller id)
                        (childframe-wm-toggle-maximize-focused)))
                (when (and (eq (cfwm--controller-layout controller) 'tiled)
                           (not floating))
                  (cons "设为主窗格"
                        (lambda () (childframe-wm-swap-master controller id)))))
               (when others
                 (cons :sep
                       (mapcar (lambda (ws)
                                 (cons (format "移动到工作区 %s" ws)
                                       (lambda ()
                                         (childframe-wm-move-workspace controller id ws))))
                               others)))
               (list :sep
                     (cons "关闭窗格"
                           (lambda () (childframe-wm-close controller id)))))))
        (cfwm-dock--run-menu event (cfwm--window-title window)
                             (delq nil items))))))

(defun cfwm-dock--workspace-menu (event controller workspace)
  "Show the context menu for WORKSPACE of CONTROLLER at EVENT."
  (let* ((active (cfwm--controller-active controller))
         (panes (seq-filter (lambda (w) (eq (cfwm--window-workspace w) workspace))
                            (cfwm--stable-windows controller)))
         (can-delete (cdr (cfwm--controller-workspaces controller)))
         (items
          (append
           (delq
            nil
            (list
             (unless (eq workspace active)
               (cons (format "切换到 %s" workspace)
                     (lambda () (childframe-wm-switch-workspace controller workspace))))
             (cons "重命名工作区…"
                   (lambda ()
                     (run-at-time 0 nil #'cfwm-dock--prompt-rename-workspace
                                  controller workspace)))
             (cons "新建工作区…"
                   (lambda ()
                     (run-at-time 0 nil #'cfwm-dock--prompt-new-workspace controller)))
             (if can-delete
                 (cons "删除此工作区"
                       (lambda ()
                         (run-at-time 0 nil #'cfwm-dock--confirm-delete-workspace
                                      controller workspace)))
               (cons "删除此工作区（仅剩 1 个）" nil))))
           (when panes
             (cons :sep
                   (mapcar (lambda (w)
                             (let ((wid (cfwm--window-id w))
                                   (minp (eq (cfwm--window-state w) 'minimized)))
                               (cons (format "%s%s"
                                             (if minp "− " "")
                                             (cfwm--window-title w))
                                     (lambda ()
                                       (childframe-wm-restore controller wid)))))
                           panes))))))
    (cfwm-dock--run-menu event (format "工作区 %s" workspace) items)))

(defun cfwm-dock--overflow-menu (event controller hidden-ids)
  "Show the dropdown menu of folded panes HIDDEN-IDS at EVENT."
  (let ((items
         (delq nil
               (mapcar (lambda (wid)
                         (let ((w (cfwm--window-record controller wid)))
                           (when w
                             (cons (format "%s%s"
                                           (cond
                                            ((eq (cfwm--window-state w) 'minimized) "− ")
                                            ((or (cfwm--window-floating w)
                                                 (cfwm--window-popup w)) "◇ ")
                                            (t ""))
                                           (cfwm--window-title w))
                                   (lambda ()
                                     (cfwm-dock--activate-pane controller wid))))))
                       hidden-ids))))
    (when items
      (cfwm-dock--run-menu event "折叠的窗格" items))))

(defun cfwm-dock--home-menu (event controller)
  "Show the context menu for the home control at EVENT."
  (let* ((at-home (cfwm--home-active-p controller))
         (items
          (list
           (cons (if at-home "恢复当前工作区窗格" "收起窗格回到主窗口")
                 #'childframe-wm-home)
           :sep
           (cons "在新窗格打开缓冲区…"
                 (lambda () (run-at-time 0 nil #'call-interactively #'childframe-wm-open-buffer)))
           (cons "在新窗格打开文件…"
                 (lambda () (run-at-time 0 nil #'call-interactively #'childframe-wm-open-file))))))
    (cfwm-dock--run-menu event "主窗口与打开" items)))

;;;; Mouse command dispatch

(defun cfwm-dock--dispatch-click (info event)
  "Execute the primary left-click action described by INFO at EVENT."
  (let ((kind (plist-get info :kind))
        (controller (or (plist-get info :controller) (cfwm-dock--controller))))
    (pcase kind
      ('pane
       (cfwm-dock--activate-pane controller (plist-get info :id)))
      ('workspace
       (cfwm-dock--switch-workspace controller (plist-get info :workspace)))
      ('ws-add
       (if noninteractive
           (cfwm-dock--prompt-new-workspace controller)
         (run-at-time 0 nil #'cfwm-dock--prompt-new-workspace controller)))
      ('overflow
       (cfwm-dock--overflow-menu event controller (plist-get info :overflow-ids)))
      ('layout-toggle
       (when controller
         (let ((next (if (eq (cfwm--controller-layout controller) 'tiled)
                         'floating
                       'tiled)))
           (childframe-wm-set-layout controller next)
           (message "布局：%s" (cfwm-layout-label next)))))
      ('layout-menu
       (when controller
         (cfwm-dock--layout-menu event controller)))
      ('home
       (childframe-wm-home))
      (_ nil))))

(defun cfwm-dock--mouse-down-1 (event)
  "Record a press on a dock button without stealing child-frame focus on press.
Non-dock native tab clicks pass straight through to `tab-bar-mouse-down-1'."
  (interactive "e")
  (let ((info (cfwm-dock--event-info event)))
    (if info
        (setq cfwm-dock--pressed info)
      (setq cfwm-dock--pressed nil)
      (when (fboundp 'tab-bar-mouse-down-1)
        (tab-bar-mouse-down-1 event)))))

(defun cfwm-dock--mouse-1 (event)
  "Execute the dock click action cleanly on mouse release.
Non-dock native tab clicks pass straight through to `tab-bar-mouse-1'."
  (interactive "e")
  (let ((info (or (cfwm-dock--event-info event) cfwm-dock--pressed)))
    (setq cfwm-dock--pressed nil)
    (if info
        (cfwm-dock--dispatch-click info event)
      (when (fboundp 'tab-bar-mouse-1)
        (tab-bar-mouse-1 event)))))

(defun cfwm-dock--drag-mouse-1 (event)
  "Handle slight pointer motion during a dock click instead of dragging tabs.
Non-dock native tab drags pass straight through to `tab-bar-mouse-move-tab'."
  (interactive "e")
  (let ((pressed cfwm-dock--pressed)
        (start-info (cfwm-dock--event-info event)))
    (setq cfwm-dock--pressed nil)
    (cond
     ((or pressed start-info)
      (let* ((end-posn (event-end event))
             (end-info (and end-posn
                            (cfwm-dock--event-info (list 'mouse-1 end-posn))))
             (target (or pressed start-info)))
        (when (or (null end-info) (cfwm-dock--same-target-p target end-info))
          (cfwm-dock--dispatch-click target event))))
     ((fboundp 'tab-bar-mouse-move-tab)
      (tab-bar-mouse-move-tab event)))))

(defun childframe-wm-dock-close-clicked (event)
  "Handle middle-click on dock buttons, or pass through to close a native tab.
Pane -> close pane; workspace -> delete workspace; layout -> balance."
  (interactive "e")
  (let ((info (cfwm-dock--event-info event)))
    (cond
     ((and info (eq (plist-get info :kind) 'pane))
      (childframe-wm-close (plist-get info :controller) (plist-get info :id)))
     ((and info (eq (plist-get info :kind) 'workspace))
      (cfwm-dock--confirm-delete-workspace
       (plist-get info :controller) (plist-get info :workspace)))
     ((and info (memq (plist-get info :kind) '(layout-toggle layout-menu)))
      (childframe-wm-balance (plist-get info :controller)))
     (info nil)
     ((fboundp 'tab-bar-mouse-close-tab)
      (tab-bar-mouse-close-tab event)))))

(defun cfwm-dock--context-menu (event)
  "Show a dock context menu on right-click, or fall back to native tab-bar menu."
  (interactive "e")
  (let ((info (cfwm-dock--event-info event)))
    (if (null info)
        (progn
          (setq cfwm-dock--consumed-mouse-3 nil)
          (when (fboundp 'tab-bar-mouse-context-menu)
            (tab-bar-mouse-context-menu event)))
      (setq cfwm-dock--consumed-mouse-3 t)
      (let ((kind (plist-get info :kind))
            (controller (or (plist-get info :controller) (cfwm-dock--controller))))
        (when controller
          (pcase kind
            ('pane
             (cfwm-dock--pane-menu event controller (plist-get info :id)))
            ('workspace
             (cfwm-dock--workspace-menu event controller (plist-get info :workspace)))
            ((or 'layout-toggle 'layout-menu)
             (cfwm-dock--layout-menu event controller))
            ('overflow
             (cfwm-dock--overflow-menu event controller (plist-get info :overflow-ids)))
            ('home
             (cfwm-dock--home-menu event controller))
            ('ws-add
             (run-at-time 0 nil #'cfwm-dock--prompt-new-workspace controller))
            (_
             (cfwm-dock--layout-menu event controller))))))))

(defun cfwm-dock--mouse-3-up (event)
  "Consume `mouse-3' release after a dock context menu handled `down-mouse-3'."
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
  "Key map active while `childframe-wm-dock-mode' is enabled.")

;;;; Enable / disable lifecycle

(defun cfwm-dock-enabled-p ()
  "Return non-nil when the dock is installed in `tab-bar-format'."
  (or (memq 'childframe-wm-dock-tabs tab-bar-format)
      (memq 'cfwm-dock-format-left tab-bar-format)
      (memq 'cfwm-dock-format-right tab-bar-format)))

(defun childframe-wm-dock-enable ()
  "Install the dock in the tab bar and redraw it.
When `tab-bar-mode' was not already active, enables it and installs the clean
3-zone standalone top bar (workspaces left, panes centred, layout & home right).
When the user already uses `tab-bar-mode', preserves their existing
`tab-bar-format' (including any `tab-bar-format-align-right') and appends the
compact dock at the right edge."
  (require 'tab-bar)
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
  "Remove the dock from the tab bar and restore the previous configuration."
  (if cfwm-dock--standalone-active
      (progn
        (setq tab-bar-format (or cfwm-dock--saved-tab-bar-format
                                 (default-value 'tab-bar-format))
              cfwm-dock--standalone-active nil
              cfwm-dock--saved-tab-bar-format nil))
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
