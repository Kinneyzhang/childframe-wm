;;; childframe-wm-dock.el --- Show the windows in the tab bar -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the dock is the taskbar of the window manager.  It puts one button
;; per window of the active workspace at the right end of the frame's tab bar:
;; a click brings a window back, whether it is behind another one or minimized.
;;
;; The tab bar belongs to the user.  The buttons take the space that is left
;; after the real tabs and the add button, and are dropped from the oldest one
;; when the frame gets narrow; a window never widens the tab bar.
;;
;; A button is a `menu-item', the same shape the tab bar uses for its own
;; buttons.  A plain string with a keymap text property would not be clickable
;; there: the tab bar builds a menu keymap from these entries, so only a menu
;; item carries a real command.

;;; Code:

(require 'cl-lib)
(require 'tab-bar)

(declare-function childframe-wm-restore "childframe-wm" (controller id))
(declare-function childframe-wm-close "childframe-wm" (controller id))
(declare-function cfwm--stable-windows "childframe-wm" (controller))
(declare-function cfwm--focused "childframe-wm" (controller))
(declare-function cfwm--window-id "childframe-wm-record" (window))
(declare-function cfwm--window-title "childframe-wm-record" (window))
(declare-function cfwm--window-state "childframe-wm-record" (window))
(declare-function cfwm--window-tabs "childframe-wm-record" (window))
(declare-function cfwm--current-pane "childframe-wm" (controller))
(defvar childframe-wm-default-controller)
(declare-function cfwm--controller-active "childframe-wm" (controller))
(declare-function cfwm--controller-workspaces "childframe-wm" (controller))
(declare-function childframe-wm-switch-workspace "childframe-wm" (controller workspace))
(declare-function childframe-wm-add-workspace "childframe-wm" (controller name))
(declare-function childframe-wm-focus-main-frame "childframe-wm" ())

(defface cfwm-dock-entry
  '((t :inherit tab-bar-tab-inactive))
  "A window that is open but does not have the keyboard."
  :group 'childframe-wm)

(defface cfwm-dock-entry-focused
  '((t :inherit tab-bar-tab))
  "The window that has the keyboard."
  :group 'childframe-wm)

(defface cfwm-dock-entry-minimized
  '((t :inherit (tab-bar-tab-inactive shadow)))
  "A window that is minimized: still there, out of the way."
  :group 'childframe-wm)

(defconst childframe-wm-dock--title-width 12
  "Characters of a title a button keeps before it is truncated.")

(defconst childframe-wm-dock--add-tab-width 3
  "Cells the tab bar's add button needs.")

(defconst childframe-wm-dock--tab-cells 18
  "Cells kept free for every real tab.  A tab name is user text, so the dock
never measures it; it just leaves room and gives up its own buttons first.")

(defun cfwm-dock-labels ()
  "Return the dock's button labels as one string, without text properties.
Empty when no window is open."
  (let ((entries (cfwm-dock-tabs)))
    (mapconcat (lambda (entry)
                 (if (eq (nth 1 entry) 'menu-item) (nth 2 entry) ""))
               entries "")))

(defun childframe-wm-dock-tabs ()
  "Return the dock's `tab-bar-format' entries for the selected frame."
  (cfwm-dock-tabs))

(defun cfwm-dock-tabs ()
  "Return the dock of the selected frame's tab bar as `tab-bar-format' entries.
Empty when no window is open, so the tab bar looks exactly as it did before."
  (let* ((frame (or (frame-parent (selected-frame)) (selected-frame)))
         (controller (or (frame-parameter frame 'cfwm-controller)
                         (and (boundp 'childframe-wm-default-controller)
                              childframe-wm-default-controller))))
    (when controller
      (let* (
             ;; Stable order: a button must not move when the focus moves.
             (windows (seq-filter
                       (lambda (window)
                         (eq (cfwm--window-workspace window)
                             (cfwm--controller-active controller)))
                       (cfwm--stable-windows controller)))
             (budget (- (frame-pixel-width frame)
                        (cfwm-dock--reserved-width frame)))
             (entries nil)
             (used 0))
        (dolist (window windows)
          (let* ((entry (cfwm-dock--entry controller window))
                 (width (string-pixel-width (nth 2 entry))))
            (when (<= (+ used width) budget)
              (push entry entries)
              (setq used (+ used width)))))
        (append (cfwm-dock--home frame)
                (cfwm-dock--workspaces controller)
                (when entries (list (cfwm-dock--separator)))
                (nreverse entries))))))

(defun cfwm-dock--home (frame)
  "Return the entry that gives the keyboard back to FRAME's own buffer.
The button is always there: without it a user who closed every pane the mouse
way has no visible way out."
  (ignore frame)
  (list (list 'cfwm-dock-home 'menu-item
              (propertize " ⌂ " 'face 'cfwm-dock-entry)
              #'childframe-wm-focus-main-frame
              :help "回到主窗口")))

(defun cfwm-dock--workspaces (controller)
  "Return one button per workspace of CONTROLLER, plus the one that adds one."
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
                                           (if (eq workspace active) "◆" " ")
                                           workspace count)
                                   'face (if (eq workspace active)
                                             'cfwm-dock-entry-focused
                                           'cfwm-dock-entry)
                                   'cfwm-controller controller
                                   'cfwm-workspace workspace)
                       #'childframe-wm-dock-switch-workspace
                       :help (format "切到工作区 %s（%d 个窗格）" workspace count))))
             (cfwm--controller-workspaces controller))
     (list (list 'cfwm-dock-ws-add 'menu-item
                 (propertize " + " 'face 'cfwm-dock-entry)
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
  "Add a workspace and switch to it."
  (interactive)
  (let* ((frame (or (frame-parent (selected-frame)) (selected-frame)))
         (controller (or (frame-parameter frame 'cfwm-controller)
                         childframe-wm-default-controller)))
    (when controller
      (let ((name (intern (format "work%d"
                                  (1+ (length (cfwm--controller-workspaces controller)))))))
        (childframe-wm-add-workspace controller name)))))

(defun cfwm-dock--reserved-width (frame)
  "Return the pixels the real tabs and the add button need on FRAME."
  (* (frame-char-width frame)
     (+ childframe-wm-dock--add-tab-width
        (* childframe-wm-dock--tab-cells (length (tab-bar-tabs))))))

(defun cfwm-dock--separator ()
  "Return the entry that separates the tabs from the buttons."
  (list 'cfwm-dock-separator 'menu-item
        (propertize (tab-bar-separator) 'face 'tab-bar-separator)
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
         ;; a pane holding more than one view says so: the title alone would
         ;; claim the pane shows only that one
         (label (if (> extra 0) (format "%s +%d" name extra) name)))
    (list (intern (format "cfwm-dock-%s" id))
          'menu-item
          (propertize (format " %s %s " (if minimized "◦" "•") label)
                      'face (cond (minimized 'cfwm-dock-entry-minimized)
                                  (focused 'cfwm-dock-entry-focused)
                                  (t 'cfwm-dock-entry))
                      'cfwm-controller controller
                      'cfwm-window-id id)
          #'childframe-wm-dock-activate
          :help (format "%s（%s，单击%s，中键关闭）"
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

(defun childframe-wm-dock-activate ()
  "Focus the window whose button was clicked, restoring it when minimized."
  (interactive)
  (let ((target (cfwm--dock-target)))
    (when (cdr target)
      (childframe-wm-restore (car target) (cdr target)))))

(defun childframe-wm-dock-enabled-p ()
  "Return non-nil when the dock is part of `tab-bar-format'."
  (memq 'childframe-wm-dock-tabs tab-bar-format))

(defvar cfwm-dock--owns-tab-bar nil
  "Non-nil when the dock turned the tab bar on and should turn it off again.")

(defun childframe-wm-dock-enable ()
  "Put the dock at the right end of the tab bar and redraw it.
The tab bar is the only row Emacs keeps free for this, so enabling the dock
turns the tab bar on, and turning the dock off turns it off again when the dock
was the one that turned it on."
  (require 'tab-bar)
  (unless (bound-and-true-p tab-bar-mode)
    (setq cfwm-dock--owns-tab-bar t)
    (tab-bar-mode 1))
  ;; The buttons belong to the right edge: without the alignment entry they
  ;; would be appended after the add button and clipped off a full tab bar.
  (setq tab-bar-format
        (append (remove 'childframe-wm-dock-tabs
                        (remove 'tab-bar-format-align-right tab-bar-format))
                '(tab-bar-format-align-right childframe-wm-dock-tabs)))
  (force-mode-line-update t))

(defun childframe-wm-dock-disable ()
  "Take the dock out of the tab bar and redraw it."
  (setq tab-bar-format (remove 'childframe-wm-dock-tabs
                               (remove 'tab-bar-format-align-right tab-bar-format)))
  (when cfwm-dock--owns-tab-bar
    (setq cfwm-dock--owns-tab-bar nil)
    (tab-bar-mode -1))
  (force-mode-line-update t))

(provide 'childframe-wm-dock)
;;; childframe-wm-dock.el ends here
