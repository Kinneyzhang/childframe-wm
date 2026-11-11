;;; childframe-wm-dock.el --- Show the windows in the tab bar -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the dock puts one chip per window of the active workspace on the
;; right of the frame's tab bar, so a minimized window is never lost and every
;; window is one click away.
;;
;; The tab bar belongs to the user: the chips take the space that is left after
;; the real tabs and the add button, and are dropped from the oldest one when
;; the frame gets narrow.  A window never widens the tab bar.

;;; Code:

(require 'cl-lib)
(require 'tab-bar)

(declare-function childframe-wm-restore "childframe-wm" (controller id))
(declare-function childframe-wm-close "childframe-wm" (controller id))
(declare-function cfw--controller-window-list "childframe-wm" (controller))
(declare-function cfw--focused "childframe-wm" (controller))
(declare-function cfw--window-id "childframe-wm-record" (window))
(declare-function cfw--window-title "childframe-wm-record" (window))
(declare-function cfw--window-state "childframe-wm-record" (window))

(defconst childframe-wm-dock--separator " "
  "Space between two chips.")

(defconst childframe-wm-dock--title-width 14
  "Characters of a title a chip keeps before it is truncated.")

(defconst childframe-wm-dock--add-tab-width 3
  "Cells the tab bar's add button needs.")

(defun cfw-dock-tabs ()
  "Return the dock of the selected frame's tab bar as a string.
This is a `tab-bar-format' entry; it returns an empty string when no window is
open so the tab bar looks exactly as it did before."
  (let ((controller (and (boundp 'childframe-wm-default-controller)
                         childframe-wm-default-controller)))
    (if (null controller)
        ""
      (let* ((frame (or (frame-parent (selected-frame)) (selected-frame)))
             (windows (seq-filter
                       (lambda (window)
                         (eq (cfw--window-workspace window)
                             (cfw--controller-active controller)))
                       (cfw--controller-window-list controller)))
             (budget (- (frame-pixel-width frame)
                        (childframe-wm-dock--reserved-width frame)))
             (chips nil)
             (used 0)
             (char-width (frame-char-width frame)))
        (dolist (window windows)
          (let* ((a-chip (childframe-wm-dock--chip controller window))
                 (width (+ (string-pixel-width a-chip)
                           (* char-width (length childframe-wm-dock--separator)))))
            (when (<= (+ used width) budget)
              (push a-chip chips)
              (setq used (+ used width)))))
        (if (null chips)
            ""
          (concat childframe-wm-dock--separator
                  (mapconcat #'identity (nreverse chips)
                             childframe-wm-dock--separator)
                  childframe-wm-dock--separator))))))

(defconst childframe-wm-dock--tab-cells 18
  "Cells kept free for every real tab.  A tab name is user text, so the dock
never measures it; it just leaves room and gives up its own chips first.")

(defun childframe-wm-dock--reserved-width (frame)
  "Return the pixels the real tabs and the add button need on FRAME."
  (* (frame-char-width frame)
     (+ childframe-wm-dock--add-tab-width
        (* childframe-wm-dock--tab-cells (length (tab-bar-tabs))))))

(defun childframe-wm-dock--chip (controller window)
  "Return the tab-bar chip for WINDOW of CONTROLLER."
  (let* ((id (cfw--window-id window))
         (title (cfw--window-title window))
         (focused (and (eq id (cfw--focused controller)) t))
         (minimized (eq (cfw--window-state window) 'minimized))
         (label (truncate-string-to-width
                 title childframe-wm-dock--title-width nil nil "…"))
         (map (make-sparse-keymap)))
    (define-key map [tab-bar mouse-1] #'childframe-wm-dock-activate)
    (define-key map [tab-bar mouse-2] #'childframe-wm-dock-close)
    (propertize (concat (if minimized "▁" " ") label " ")
                'face (if focused 'tab-bar-tab 'tab-bar-tab-inactive)
                'cfw-controller controller
                'cfw-window-id id
                'help-echo (format "%s（单击聚焦，中键关闭）" title)
                'keymap map)))

(defun cfw--dock-target ()
  "Return (CONTROLLER . ID) for the chip under the click, or nil."
  (let* ((posn (event-start last-command-event))
         (string (car (posn-string posn)))
         (index (cdr (posn-string posn))))
    (when (stringp string)
      (cons (get-text-property index 'cfw-controller string)
            (get-text-property index 'cfw-window-id string)))))

(defun childframe-wm-dock-activate ()
  "Focus the window whose chip was clicked, restoring it when minimized."
  (interactive)
  (let ((target (cfw--dock-target)))
    (when (cdr target)
      (childframe-wm-restore (car target) (cdr target)))))

(defun childframe-wm-dock-close ()
  "Close the window whose chip was clicked."
  (interactive)
  (let ((target (cfw--dock-target)))
    (when (cdr target)
      (childframe-wm-close (car target) (cdr target)))))

(defun childframe-wm-dock-enabled-p ()
  "Return non-nil when the dock is part of `tab-bar-format'."
  (memq 'childframe-wm-dock-tabs tab-bar-format))

(defvar cfw-dock--owns-tab-bar nil
  "Non-nil when the dock turned the tab bar on and should turn it off again.")

(defun childframe-wm-dock-enable ()
  "Put the dock at the right end of the tab bar and redraw it.
The tab bar is the only row Emacs keeps free for this, so enabling the dock
turns the tab bar on, and turning the dock off turns it off again when the dock
was the one that turned it on."
  (require 'tab-bar)
  (unless (bound-and-true-p tab-bar-mode)
    (setq cfw-dock--owns-tab-bar t)
    (tab-bar-mode 1))
  ;; The chips belong to the right edge: without the alignment entry they would
  ;; be appended after the add button and clipped off a full tab bar.
  (setq tab-bar-format
        (append (remove 'childframe-wm-dock-tabs
                        (remove 'tab-bar-format-align-right tab-bar-format))
                '(tab-bar-format-align-right childframe-wm-dock-tabs)))
  (force-mode-line-update t))

(defun childframe-wm-dock-disable ()
  "Take the dock out of the tab bar and redraw it."
  (setq tab-bar-format (remove 'childframe-wm-dock-tabs
                               (remove 'tab-bar-format-align-right tab-bar-format)))
  (when cfw-dock--owns-tab-bar
    (setq cfw-dock--owns-tab-bar nil)
    (tab-bar-mode -1))
  (force-mode-line-update t))

(provide 'childframe-wm-dock)
;;; childframe-wm-dock.el ends here
