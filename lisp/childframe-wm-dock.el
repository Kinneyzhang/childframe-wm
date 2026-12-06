;;; childframe-wm-dock.el --- Show the windows in the tab bar -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the dock is the top-right taskbar of the window manager.
;;
;; Visual structure (right-aligned on the parent frame's `tab-bar', reading
;; left to right from specific panes -> workspace container -> global layout):
;;
;;   [active workspace's panes...]  │  [⌂] [◆ main(3)] [docs(1)] [+]  │  [平铺]
;;
;; - Far right: the active layout as a crisp two-character pill (`平铺', `分割',
;;   `浮动'); click to cycle layouts.
;; - Left of the layout pill: the workspace group (`⌂' home toggle, every
;;   workspace button with its pane count, and `+' to create a workspace).
;;   Clicking a workspace switches to it and immediately updates the pane strip
;;   to its left.
;; - Left of the workspace group: the panes of the currently active workspace,
;;   in stable open order (focused highlighted with `●', open with `•',
;;   minimized dimmed with `◦').  Left-click focuses/restores; middle-click
;;   closes.
;;
;; When the frame narrows, less-critical entries fold gracefully from left to
;; right: least-recently-focused panes drop first, then inactive workspaces and
;; `+', then the active workspace; `⌂' and the layout pill always remain.

;;; Code:

(require 'cl-lib)
(require 'tab-bar)
(require 'childframe-wm-theme)

(declare-function childframe-wm-restore "childframe-wm" (controller id))
(declare-function childframe-wm-close "childframe-wm" (controller id))
(declare-function cfwm--stable-windows "childframe-wm" (controller))
(declare-function cfwm--focused "childframe-wm" (controller))
(declare-function cfwm--window-id "childframe-wm-record" (window))
(declare-function cfwm--window-title "childframe-wm-record" (window))
(declare-function cfwm--window-state "childframe-wm-record" (window))
(declare-function cfwm--window-workspace "childframe-wm-record" (window))
(declare-function cfwm--window-tabs "childframe-wm-record" (window))
(declare-function cfwm--current-pane "childframe-wm" (controller))
(declare-function cfwm--live-frame-p "childframe-wm-record" (frame))
(declare-function cfwm--top-frame "childframe-wm" (&optional frame))
(defvar childframe-wm-default-controller)
(declare-function cfwm--controller-active "childframe-wm" (controller))
(declare-function cfwm--controller-workspaces "childframe-wm" (controller))
(declare-function cfwm--controller-stack "childframe-wm" (controller))
(declare-function cfwm--controller-layout "childframe-wm" (controller))
(declare-function cfwm--controller-parent "childframe-wm" (controller))
(declare-function cfwm-surface--theme-changed "childframe-wm-surface" (&rest _))
(declare-function childframe-wm-switch-workspace "childframe-wm" (controller workspace))
(declare-function childframe-wm-add-workspace "childframe-wm" (controller name))
(declare-function cfwm-layout-label "childframe-wm" (layout))
(declare-function childframe-wm-home "childframe-wm" ())
(declare-function childframe-wm-layout-cycle "childframe-wm" ())

(defface cfwm-dock-entry
  '((t :inherit tab-bar-tab-inactive))
  "A pane in the active workspace that does not currently have focus."
  :group 'childframe-wm)

(defface cfwm-dock-entry-focused
  '((t :inherit tab-bar-tab :weight bold))
  "The pane in the active workspace that currently holds keyboard focus."
  :group 'childframe-wm)

(defface cfwm-dock-entry-minimized
  '((t :inherit (tab-bar-tab-inactive shadow) :slant italic))
  "A minimized pane in the active workspace."
  :group 'childframe-wm)

(defface cfwm-dock-ws-active
  '((t :inherit tab-bar-tab :weight bold))
  "The active workspace chip in the dock."
  :group 'childframe-wm)

(defface cfwm-dock-ws-inactive
  '((t :inherit tab-bar-tab-inactive))
  "An inactive workspace chip in the dock."
  :group 'childframe-wm)

(defface cfwm-dock-layout
  '((t :inherit tab-bar-tab :weight bold))
  "The two-character layout status badge at the right end of the dock."
  :group 'childframe-wm)

(defface cfwm-dock-separator
  '((t :inherit (tab-bar shadow)))
  "Subtle vertical divider between dock sections."
  :group 'childframe-wm)

(defconst childframe-wm-dock--title-width 14
  "Characters of a pane title kept before truncation.")

(defconst childframe-wm-dock--add-tab-width 3
  "Cells the tab bar's add button needs.")

(defconst childframe-wm-dock--tab-cells 18
  "Cells kept free for every real tab so the dock never crowds user tabs.")

(defun cfwm-dock--restyle (&optional frame)
  "Align dock faces with FRAME's current theme palette."
  (let* ((top (cfwm--top-frame (or frame (selected-frame))))
         (palette (childframe-wm-palette (and (cfwm--live-frame-p top) top)))
         (bar (plist-get palette :bar))
         (surface (plist-get palette :surface))
         (line (plist-get palette :line))
         (ink (plist-get palette :ink))
         (muted (plist-get palette :ink-muted))
         (accent (plist-get palette :accent))
         (accent-ink (cdr (childframe-wm-palette-chip
                           (list :chips (list accent)) 0)))
         (ws-bg (let ((a (cfwm-theme--rgb accent))
                      (b (cfwm-theme--rgb bar)))
                  (if (and a b)
                      (cfwm-theme--hex (cfwm-theme--mix a b 0.26))
                    surface))))
    (set-face-attribute 'cfwm-dock-entry nil
                        :inherit 'tab-bar
                        :background bar
                        :foreground muted
                        :weight 'normal
                        :box nil)
    (set-face-attribute 'cfwm-dock-entry-focused nil
                        :inherit 'tab-bar
                        :background surface
                        :foreground ink
                        :weight 'bold
                        :box (list :line-width '(-1 . -1) :color line))
    (set-face-attribute 'cfwm-dock-entry-minimized nil
                        :inherit 'tab-bar
                        :background bar
                        :foreground muted
                        :slant 'italic
                        :weight 'normal
                        :box nil)
    (set-face-attribute 'cfwm-dock-ws-active nil
                        :inherit 'tab-bar
                        :background ws-bg
                        :foreground ink
                        :weight 'bold
                        :box (list :line-width '(-1 . -1) :color accent))
    (set-face-attribute 'cfwm-dock-ws-inactive nil
                        :inherit 'tab-bar
                        :background bar
                        :foreground muted
                        :weight 'normal
                        :box nil)
    (set-face-attribute 'cfwm-dock-layout nil
                        :inherit 'tab-bar
                        :background accent
                        :foreground accent-ink
                        :weight 'bold
                        :slant 'normal
                        :box nil)
    (set-face-attribute 'cfwm-dock-separator nil
                        :inherit 'tab-bar
                        :foreground line
                        :weight 'normal
                        :box nil)))

(defun cfwm-dock--entry-workspace (entry)
  "Return the workspace symbol attached to dock ENTRY, or nil."
  (let ((label (nth 2 entry)))
    (and (stringp label) (> (length label) 0)
         (get-text-property 0 'cfwm-workspace label))))

(defun cfwm-dock-labels ()
  "Return the dock's button labels as one string, without text properties.
Empty when no controller is active."
  (let ((entries (cfwm-dock-tabs)))
    (substring-no-properties
     (mapconcat (lambda (entry)
                  (if (eq (nth 1 entry) 'menu-item) (nth 2 entry) ""))
                entries ""))))

(defun childframe-wm-dock-tabs ()
  "Return the dock's `tab-bar-format' entries for the selected frame."
  (cfwm-dock-tabs))

(defun cfwm-dock-tabs ()
  "Return the dock of the selected frame's tab bar as `tab-bar-format' entries.
Left to right: [active workspace's panes] │ [⌂ workspaces +] │ [2-char layout].
When the frame narrows, least-recently-focused panes drop first, then inactive
workspaces and `+', then the active workspace; `⌂' and the layout pill always
stay visible."
  (let* ((frame (or (frame-parent (selected-frame)) (selected-frame)))
         (controller (or (frame-parameter frame 'cfwm-controller)
                         (and (boundp 'childframe-wm-default-controller)
                              childframe-wm-default-controller
                              (let ((owner (cfwm--controller-parent
                                            childframe-wm-default-controller)))
                                (or (null owner)
                                    (not (cfwm--live-frame-p owner))
                                    (eq owner frame)))
                              childframe-wm-default-controller))))
    (when controller
      (let* ((windows (seq-filter
                       (lambda (window)
                         (eq (cfwm--window-workspace window)
                             (cfwm--controller-active controller)))
                       (cfwm--stable-windows controller)))
             (budget (- (frame-pixel-width frame)
                        (cfwm-dock--reserved-width frame)))
             (used 0)
             (home (cfwm-dock--home frame))
             (gap-home (cfwm-dock--spacer 'cfwm-dock-gap-home))
             (layout (cfwm-dock--layout controller))
             (sep-ws-layout (cfwm-dock--separator 'cfwm-dock-sep-layout))
             (sep-panes-ws (cfwm-dock--separator 'cfwm-dock-sep-panes))
             (all-ws-buttons (cfwm-dock--workspaces controller))
             (chosen-ws-keys nil)
             (workspaces nil)
             (entries nil))
        ;; Home and the compact 2-char layout badge always stay visible.
        (setq used (+ (cfwm-dock--width home)
                      (cfwm-dock--width (list sep-ws-layout))
                      (cfwm-dock--width layout)))
        ;; Next priority: workspace switcher (active workspace first, `+' only
        ;; when the active workspace itself fits).
        (let ((active-visible nil)
              (active-ws (cfwm--controller-active controller))
              (gap-w (cfwm-dock--width (list gap-home))))
          (dolist (entry (cfwm-dock--workspaces-by-priority controller all-ws-buttons))
            (let* ((width (+ (cfwm-dock--width (list entry))
                             (if chosen-ws-keys 0 gap-w)))
                   (ws (cfwm-dock--entry-workspace entry))
                   (active (and ws (eq ws active-ws)))
                   (add (eq (car entry) 'cfwm-dock-ws-add)))
              (when (and (or (not add) active-visible)
                         (<= (+ used width) budget))
                (push (car entry) chosen-ws-keys)
                (setq used (+ used width))
                (when active (setq active-visible t))))))
        ;; Keep surviving workspace buttons in declaration order, with `+' last.
        (setq workspaces
              (seq-filter (lambda (entry) (memq (car entry) chosen-ws-keys))
                          all-ws-buttons))
        ;; Next priority: panes of the active workspace, most-recently-focused
        ;; kept first, then rendered in stable open order so buttons never jump.
        (let* ((recent (cfwm--controller-stack controller))
               (ranked (sort (copy-sequence windows)
                             (lambda (one other)
                               (let ((a (cl-position (cfwm--window-id one) recent))
                                     (b (cl-position (cfwm--window-id other) recent)))
                                 (< (or a most-positive-fixnum)
                                    (or b most-positive-fixnum))))))
               (sep-w (cfwm-dock--width (list sep-panes-ws))))
          (dolist (window ranked)
            (let* ((entry (cfwm-dock--entry controller window))
                   (width (+ (cfwm-dock--width (list entry))
                             (if entries 0 sep-w))))
              (when (<= (+ used width) budget)
                (push (cfwm--window-id window) entries)
                (setq used (+ used width))))))
        (setq entries
              (mapcar (lambda (window) (cfwm-dock--entry controller window))
                      (seq-filter (lambda (window)
                                    (memq (cfwm--window-id window) entries))
                                  windows)))
        ;; Order left -> right: [panes] │ [⌂  workspaces +] │ [平铺/分割/浮动]
        (append entries
                (when entries (list sep-panes-ws))
                home
                (when workspaces (list gap-home))
                workspaces
                (list sep-ws-layout)
                layout)))))

(defun cfwm-dock--width (entries)
  "Return the pixels ENTRIES need in the tab bar."
  (let ((pad (if (display-graphic-p) 2 0)))
    (apply #'+ 0 (mapcar (lambda (entry)
                           (let ((label (nth 2 entry)))
                             (if (stringp label)
                                 (+ pad (string-pixel-width label))
                               0)))
                         entries))))

(defun cfwm-dock--workspaces-by-priority (controller &optional buttons)
  "Return the workspace buttons of CONTROLLER, active first and `+' last.
The active workspace is the one a user is most likely to keep in view, so it is
the last workspace button dropped when the frame narrows."
  (let* ((buttons (or buttons (cfwm-dock--workspaces controller)))
         (active (cfwm--controller-active controller))
         (rank (lambda (entry)
                 (cond
                  ((eq (cfwm-dock--entry-workspace entry) active) 0)
                  ((eq (car entry) 'cfwm-dock-ws-add) 2)
                  (t 1)))))
    (seq-sort (lambda (one other)
                (< (funcall rank one) (funcall rank other)))
              buttons)))

(defun cfwm-dock--home (frame)
  "Return the entry that gives the keyboard back to FRAME's own buffer.
Highlighted while FRAME itself holds the keyboard."
  (let ((at-home (eq (selected-frame) frame)))
    (list (list 'cfwm-dock-home 'menu-item
                (propertize " ⌂ "
                            'face (if at-home
                                      'cfwm-dock-entry-focused
                                    'cfwm-dock-ws-inactive)
                            'cfwm-dock t)
                #'childframe-wm-home
                :help "回到主窗口（再点一次恢复窗格）"))))

(defun cfwm-dock--layout (controller)
  "Return the compact two-character layout badge for CONTROLLER.
Displays only `平铺', `分割' or `浮动'; clicking cycles the layout."
  (let ((name (cfwm-layout-label (cfwm--controller-layout controller))))
    (list (list 'cfwm-dock-layout 'menu-item
                (propertize (format " %s " name)
                            'face 'cfwm-dock-layout
                            'cfwm-dock t)
                #'childframe-wm-layout-cycle
                :help (format "当前布局：%s（点击切换布局）" name)))))

(defun cfwm-dock--workspaces (controller)
  "Return one button per workspace of CONTROLLER, plus the `+' add button."
  (let ((active (cfwm--controller-active controller)))
    (append
     (mapcar (lambda (workspace)
               (let ((count (length (seq-filter
                                     (lambda (window)
                                       (eq (cfwm--window-workspace window) workspace))
                                     (cfwm--stable-windows controller)))))
                 (list (intern (format "cfwm-dock-ws-%s" workspace))
                       'menu-item
                       (propertize (format " %s%s(%d) "
                                           (if (eq workspace active) "◆ " "")
                                           workspace count)
                                   'face (if (eq workspace active)
                                             'cfwm-dock-ws-active
                                           'cfwm-dock-ws-inactive)
                                   'cfwm-dock t
                                   'cfwm-controller controller
                                   'cfwm-workspace workspace)
                       #'childframe-wm-dock-switch-workspace
                       :help (format "工作区 %s（%d 个窗格，点击切换并在左侧列出其窗格）"
                                     workspace count))))
             (cfwm--controller-workspaces controller))
     (list (list 'cfwm-dock-ws-add 'menu-item
                 (propertize " + " 'face 'cfwm-dock-ws-inactive 'cfwm-dock t)
                 #'childframe-wm-dock-new-workspace
                 :help "新建工作区")))))

(defun cfwm-dock--workspace-target ()
  "Return (CONTROLLER . WORKSPACE) for the workspace button under the click."
  (let* ((posn (event-start last-command-event))
         (string (car (posn-string posn)))
         (index (cdr (posn-string posn))))
    (when (stringp string)
      (cons (get-text-property index 'cfwm-controller string)
            (get-text-property index 'cfwm-workspace string)))))

(defun childframe-wm-dock-switch-workspace ()
  "Switch to the workspace whose button was clicked."
  (interactive)
  (let ((target (cfwm-dock--workspace-target)))
    (when (and (car target) (cdr target))
      (childframe-wm-switch-workspace (car target) (cdr target)))))

(defun childframe-wm-dock-new-workspace ()
  "Add a new uniquely named workspace and switch to it."
  (interactive)
  (let* ((frame (or (frame-parent (selected-frame)) (selected-frame)))
         (controller (or (frame-parameter frame 'cfwm-controller)
                         childframe-wm-default-controller)))
    (when controller
      (let* ((existing (cfwm--controller-workspaces controller))
             (n (1+ (length existing)))
             (name (intern (format "work%d" n))))
        (while (memq name existing)
          (setq n (1+ n)
                name (intern (format "work%d" n))))
        (childframe-wm-add-workspace controller name)))))

(defun cfwm-dock--reserved-width (frame)
  "Return the pixels the real tabs and the add button need on FRAME."
  (* (frame-char-width frame)
     (+ childframe-wm-dock--add-tab-width
        (* childframe-wm-dock--tab-cells (length (tab-bar-tabs frame))))))

(defun cfwm-dock--separator (&optional key)
  "Return a subtle vertical divider entry named KEY."
  (list (or key 'cfwm-dock-separator) 'menu-item
        (propertize " │ " 'face 'cfwm-dock-separator 'cfwm-dock t)
        'ignore))

(defun cfwm-dock--spacer (&optional key)
  "Return a narrow 1-cell breathing space entry named KEY."
  (list (or key 'cfwm-dock-spacer) 'menu-item
        (propertize " " 'face 'tab-bar 'cfwm-dock t)
        'ignore))

(defun cfwm-dock--entry (controller window)
  "Return the tab-bar button for WINDOW of CONTROLLER."
  (let* ((id (cfwm--window-id window))
         (title (cfwm--window-title window))
         (focused (eq id (cfwm--current-pane controller)))
         (minimized (eq (cfwm--window-state window) 'minimized))
         (extra (1- (length (cfwm--window-tabs window))))
         (name (truncate-string-to-width
                title childframe-wm-dock--title-width nil nil "…"))
         (dot (cond (minimized "◦")
                    (focused "●")
                    (t "•")))
         ;; a pane holding more than one tab shows its extra tab count
         (label (if (> extra 0) (format "%s +%d" name extra) name)))
    (list (intern (format "cfwm-dock-%s" id))
          'menu-item
          (propertize (format " %s %s " dot label)
                      'face (cond (minimized 'cfwm-dock-entry-minimized)
                                  (focused 'cfwm-dock-entry-focused)
                                  (t 'cfwm-dock-entry))
                      'cfwm-dock t
                      'cfwm-controller controller
                      'cfwm-window-id id)
          #'childframe-wm-dock-activate
          :help (format "%s（%s，左键%s，中键关闭）"
                        title
                        (pcase (cfwm--window-state window)
                          ('minimized "已最小化")
                          (_ "打开"))
                        (if minimized "恢复" "聚焦")))))

(defun cfwm--dock-target ()
  "Return (CONTROLLER . ID) for the button under the click, or nil."
  (let* ((posn (event-start last-command-event))
         (string (car (posn-string posn)))
         (index (cdr (posn-string posn))))
    (when (stringp string)
      (cons (get-text-property index 'cfwm-controller string)
            (get-text-property index 'cfwm-window-id string)))))

(defun cfwm--dock-item-p (event)
  "Return non-nil when EVENT clicked any button belonging to the dock."
  (let* ((posn (event-start event))
         (string (car (posn-string posn)))
         (index (cdr (posn-string posn))))
    (and (stringp string)
         (integerp index)
         (>= index 0)
         (< index (length string))
         (get-text-property index 'cfwm-dock string))))

(defun childframe-wm-dock-activate ()
  "Focus the window whose button was clicked, restoring it when minimized."
  (interactive)
  (let ((target (cfwm--dock-target)))
    (when (cdr target)
      (childframe-wm-restore (car target) (cdr target)))))

(defun childframe-wm-dock-close-clicked (event)
  "Close the pane whose dock button EVENT middle-clicked, or close a real tab."
  (interactive "e")
  (let ((last-command-event event))
    (let ((target (cfwm--dock-target)))
      (cond
       ((and (car target) (cdr target))
        (childframe-wm-close (car target) (cdr target)))
       ((cfwm--dock-item-p event)
        ;; ignore middle-clicks on non-pane dock controls (home, workspaces, layout)
        nil)
       ((fboundp 'tab-bar-mouse-close-tab)
        (tab-bar-mouse-close-tab event))))))

(defvar childframe-wm-dock-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map [tab-bar mouse-2] #'childframe-wm-dock-close-clicked)
    map)
  "Key map active while `childframe-wm-dock-mode' is enabled.")

(defun childframe-wm-dock-enabled-p ()
  "Return non-nil when the dock is part of `tab-bar-format'."
  (memq 'childframe-wm-dock-tabs tab-bar-format))

(defvar cfwm-dock--owns-tab-bar nil
  "Non-nil when the dock turned the tab bar on and should turn it off again.")

(defvar cfwm-dock--added-align-right nil
  "Non-nil when the dock itself inserted `tab-bar-format-align-right'.")

(defun childframe-wm-dock-enable ()
  "Put the dock at the right end of the tab bar and redraw it.
The tab bar is the only row Emacs keeps free for this, so enabling the dock
turns the tab bar on, and turning the dock off turns it off again when the dock
was the one that turned it on.  Preserves any existing
`tab-bar-format-align-right' configured by the user."
  (require 'tab-bar)
  (unless (bound-and-true-p tab-bar-mode)
    (setq cfwm-dock--owns-tab-bar t)
    (tab-bar-mode 1))
  (cfwm-dock--restyle)
  (when (fboundp 'cfwm-surface--theme-changed)
    (add-hook 'enable-theme-functions #'cfwm-surface--theme-changed)
    (add-hook 'disable-theme-functions #'cfwm-surface--theme-changed))
  ;; The buttons belong to the right edge: preserve any existing
  ;; `tab-bar-format-align-right' so user right-aligned items stay put.
  (let ((cleaned (remove 'childframe-wm-dock-tabs tab-bar-format)))
    (if (memq 'tab-bar-format-align-right cleaned)
        (setq cfwm-dock--added-align-right nil
              tab-bar-format (append cleaned '(childframe-wm-dock-tabs)))
      (setq cfwm-dock--added-align-right t
            tab-bar-format (append cleaned
                                   '(tab-bar-format-align-right
                                     childframe-wm-dock-tabs)))))
  (force-mode-line-update t))

(defun childframe-wm-dock-disable ()
  "Take the dock out of the tab bar and redraw it."
  (setq tab-bar-format (remove 'childframe-wm-dock-tabs tab-bar-format))
  (when cfwm-dock--added-align-right
    (setq cfwm-dock--added-align-right nil
          tab-bar-format (remove 'tab-bar-format-align-right tab-bar-format)))
  (when cfwm-dock--owns-tab-bar
    (setq cfwm-dock--owns-tab-bar nil)
    (tab-bar-mode -1))
  (force-mode-line-update t))

(provide 'childframe-wm-dock)
;;; childframe-wm-dock.el ends here
