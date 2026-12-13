;;; childframe-wm-surface.el --- Child-frame presenter and pane hooks -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: implements the `frames' presenter using native Emacs child frames.
;; Manages child-frame creation, styling, background mat, native `tab-line'
;; title strips, pane-local window-command remapping, geometry/focus syncing,
;; and orphan frame sweeping.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-theme)
(require 'childframe-wm-title)
(require 'childframe-wm-minibuffer)
(require 'childframe-wm-drag)
(require 'childframe-wm-present)
(require 'childframe-wm-core)
(require 'childframe-wm-undo)
(require 'childframe-wm-commands)

(declare-function cfwm-dock--restyle "childframe-wm-dock" (&optional frame))
(declare-function childframe-wm-dock-enabled-p "childframe-wm-dock" ())
(defvar cfwm-surface--pane-mode)

(defvar cfwm-surface--painted-selection nil
  "Frame whose title-bar focus state was last painted.")

(defvar cfwm-surface--mats nil
  "Alist mapping parent frames to their tiled background mat child frames.")

(defvar cfwm-surface--drawing nil
  "Non-nil while rebuilding a title bar, preventing re-entrant redraws.")

(defvar cfwm-surface--merging nil
  "Non-nil while merging an accidental internal split inside a pane.")

(defvar cfwm-surface--title-timer nil
  "One-shot idle timer scheduled to repaint title bars after resize.")

(defvar cfwm-surface--snap-timer nil
  "One-shot idle timer reconciling externally resized tiled panes.")

(defvar cfwm-surface--parent-sizes (make-hash-table :test #'eq)
  "Last parent-frame (WIDTH . HEIGHT) seen per controller.")

(defconst cfwm-surface--tab-line-spec
  '((:eval (cfwm-surface--tab-line-value)))
  "Window `tab-line-format' parameter reading the frame's cached title strip.")

(defconst cfwm-surface--parent-ml-spec
  '((:eval (cfwm-surface--parent-mode-line)))
  "Window `mode-line-format' parameter proxying the focused pane's mode line.")

(defvar cfwm-surface--in-parent-ml nil
  "Re-entry guard for `cfwm-surface--parent-mode-line'.")

(defvar cfwm-surface--ml-stamp nil
  "Last focused-pane state stamp synced to the parent mode line.")

;;;; Display capability and helpers

(defun cfwm-surface-supported-p ()
  "Return non-nil where Emacs can display child frames."
  (or (display-graphic-p) (featurep 'tty-child-frames)))

(defun cfwm-surface--frames ()
  "Return all live child frames currently managed as panes."
  (seq-filter (lambda (frame)
                (and (cfwm--live-frame-p frame)
                     (frame-parameter frame 'cfwm-window)))
              (frame-list)))

(defun cfwm-surface--aux-frame-p (frame)
  "Return non-nil when FRAME is an internal helper frame (input/preview/mat)."
  (and (framep frame)
       (memq (frame-parameter frame 'cfwm-role) '(input preview mat))))

(defun cfwm-surface--frame-rect (frame)
  "Return FRAME's outer pixel rectangle as (X Y W H)."
  (list (car (frame-position frame))
        (cdr (frame-position frame))
        (frame-pixel-width frame)
        (frame-pixel-height frame)))

(defun cfwm-surface--focused-p (frame)
  "Return non-nil when live FRAME is currently `selected-frame'."
  (and (cfwm--live-frame-p frame) (eq (selected-frame) frame) t))

(defun cfwm-surface--clear-title-cache (frame)
  "Clear cached title strip string on FRAME."
  (when (cfwm--live-frame-p frame)
    (set-frame-parameter frame 'cfwm-tab-line-str nil)))

;;;; Background mat frame

(defun cfwm-surface--mat-colour (parent)
  "Return the canvas colour for PARENT's tiled background mat."
  (plist-get (cfwm-theme-cached-palette parent) :canvas))

(defun cfwm-surface--mat-frame (parent)
  "Return the background mat child frame over PARENT, creating it if needed."
  (let ((frame (cdr (assq parent cfwm-surface--mats))))
    (unless (cfwm--live-frame-p frame)
      (dolist (other (frame-list))
        (when (and (eq (frame-parameter other 'cfwm-role) 'mat)
                   (eq (frame-parent other) parent))
          (ignore-errors (delete-frame other t))))
      (setq frame
            (let ((frame-resize-pixelwise t))
              (make-frame (list (cons 'parent-frame parent)
                                (cons 'cfwm-role 'mat)
                                (cons 'undecorated t)
                                (cons 'no-accept-focus t)
                                (cons 'no-focus-on-map t)
                                (cons 'skip-taskbar t)
                                (cons 'minibuffer nil)
                                (cons 'cursor-type nil)
                                (cons 'tab-bar-lines 0)
                                (cons 'tab-line-lines 0)
                                (cons 'menu-bar-lines 0)
                                (cons 'tool-bar-lines 0)
                                (cons 'vertical-scroll-bars nil)
                                (cons 'horizontal-scroll-bars nil)
                                (cons 'drag-with-tab-line nil)
                                (cons 'drag-internal-border nil)
                                (cons 'left-fringe 0)
                                (cons 'right-fringe 0)
                                (cons 'internal-border-width 0)
                                (cons 'background-color (cfwm-surface--mat-colour parent))))))
      (let ((buffer (get-buffer-create " *cfwm-mat*"))
            (mat-map (make-sparse-keymap)))
        (define-key mat-map [down-mouse-1] #'cfwm-drag--mat-press)
        (with-current-buffer buffer
          (setq-local mode-line-format nil)
          (setq-local header-line-format nil)
          (setq-local cursor-type nil)
          (setq-local truncate-lines t)
          (use-local-map mat-map))
        (set-window-buffer (frame-root-window frame) buffer)
        (set-window-dedicated-p (frame-root-window frame) t))
      (setq cfwm-surface--mats
            (cons (cons parent frame) (assq-delete-all parent cfwm-surface--mats)))
      (dolist (pane (cfwm-surface--frames))
        (when (and (eq (frame-parent pane) parent) (frame-visible-p pane))
          (ignore-errors (raise-frame pane)))))
    frame))

(defun cfwm-surface--mat-fit (parent area)
  "Fit PARENT's tiled background mat to AREA, or delete it when AREA is nil."
  (if (null area)
      (let ((frame (cdr (assq parent cfwm-surface--mats))))
        (setq cfwm-surface--mats (assq-delete-all parent cfwm-surface--mats))
        (when (cfwm--live-frame-p frame) (ignore-errors (delete-frame frame t))))
    (cfwm-surface-move (cfwm-surface--mat-frame parent)
                       (list (nth 0 area) (nth 1 area)
                             (nth 2 area) (nth 3 area)))))

(defun cfwm-surface--mat-repaint (parent)
  "Repaint PARENT's background mat from its updated palette."
  (when-let* ((frame (cdr (assq parent cfwm-surface--mats))))
    (when (cfwm--live-frame-p frame)
      (let ((colour (cfwm-surface--mat-colour parent)))
        (set-frame-parameter frame 'background-color colour)
        (set-face-background 'default colour frame)))))

;;;; Presenter verbs

(defun cfwm-surface--pane-params (window controller parent rect defer-show)
  "Build `make-frame' parameter alist for WINDOW of CONTROLLER over PARENT."
  (let* ((float-above (and (eq (cfwm--controller-layout controller) 'tiled)
                           (cfwm--window-float-flag-p window)))
         (pad (max 0 childframe-wm-pane-padding))
         (params `((parent-frame . ,parent)
                   (undecorated . t)
                   (visibility . ,(not defer-show))
                   (left . ,(nth 0 rect))
                   (top . ,(nth 1 rect))
                   (minibuffer . ,(or (cfwm-input-window parent) nil))
                   (internal-border-width . 1)
                   (left-fringe . ,pad)
                   (right-fringe . ,pad)
                   (tab-bar-lines . 0)
                   (tool-bar-lines . 0)
                   (menu-bar-lines . 0)
                   (vertical-scroll-bars . nil)
                   (horizontal-scroll-bars . nil)
                   (drag-with-header-line . nil)
                   (drag-with-tab-line . nil)
                   (drag-internal-border . nil)
                   (top-visible . 24)
                   (bottom-visible . 24)
                   (keep-ratio . nil)
                   ,@(when float-above '((z-group . above)))
                   (cfwm-role . pane)
                   (title . ,(cfwm--window-title window)))))
    (if (cfwm--window-keys window) params (cons '(no-accept-focus . t) params))))

(defun cfwm-surface-open (window controller)
  "Create and style the child frame for WINDOW of CONTROLLER."
  (unless (cfwm-surface-supported-p)
    (signal 'childframe-wm-error (list "this display cannot show child frames")))
  (cfwm-input-enable)
  (let* ((frame-resize-pixelwise t)
         (parent (or (cfwm--controller-parent controller) (selected-frame)))
         (rect (cfwm--window-rect window))
         (defer-show (not (cfwm--window-floating-p controller window)))
         (frame (make-frame (cfwm-surface--pane-params
                             window controller parent rect defer-show)))
         (root (frame-root-window frame))
         (buf (cfwm--window-buffer window))
         (pad (max 0 childframe-wm-pane-padding)))
    (set-frame-parameter frame 'cfwm-window (cfwm--window-title window))
    (set-frame-parameter frame 'cfwm-window-id (cfwm--window-id window))
    (set-frame-parameter frame 'cfwm-controller controller)
    (set-window-buffer root buf)
    (set-window-dedicated-p root (cfwm--window-dedicated window))
    (set-window-parameter root 'mode-line-format 'none)
    (set-window-parameter root 'tab-line-format cfwm-surface--tab-line-spec)
    (set-window-fringes root pad pad nil)
    (set-frame-parameter frame 'cfwm-pane-buffer buf)
    (set-frame-parameter frame 'cfwm-pane-buffer-name
                         (and (buffer-live-p buf) (buffer-name buf)))
    (set-frame-parameter frame 'cfwm-pane-modified
                         (and (buffer-live-p buf) (buffer-file-name buf)
                              (buffer-modified-p buf)))
    (cfwm-surface--restyle frame)
    (cfwm--apply-frame-rect frame rect)
    (cfwm-surface--pane-buffer-setup (window-buffer root)
                                     controller (cfwm--window-id window))
    (unless defer-show
      (if (cfwm--window-keys window)
          (select-frame-set-input-focus frame)
        (select-frame frame)))
    (cfwm-surface--title-bar frame)
    (cfwm-surface--sync-focus-chrome)
    (cfwm-surface--start-tracking)
    (cfwm-surface--sync-parent-mode-line)
    frame))

(defun cfwm-surface-close (frame)
  "Delete pane FRAME if still live and stop tracking when no panes remain."
  (when (cfwm--live-frame-p frame)
    (set-frame-parameter frame 'cfwm-closing t)
    (cfwm-surface--clear-title-cache frame)
    (unless (cdr (cfwm-surface--frames))
      (cfwm-surface--stop-tracking))
    (when (cfwm--live-frame-p (frame-parent frame))
      (select-frame (frame-parent frame)))
    (delete-frame frame)))

(defun cfwm-surface-move (frame rect)
  "Move and size FRAME pixelwise to RECT while suppressing feedback hooks."
  (when (cfwm--live-frame-p frame)
    (set-frame-parameter frame 'cfwm-syncing t)
    (unwind-protect
        (cfwm--apply-frame-rect frame rect)
      (set-frame-parameter frame 'cfwm-syncing nil))))

(defun cfwm-surface-resize (frame rect)
  "Resize FRAME pixelwise to RECT."
  (cfwm-surface-move frame rect))

(defun cfwm-surface-hide (frame)
  "Hide FRAME without deleting it."
  (when (cfwm--live-frame-p frame)
    (make-frame-invisible frame)))

(defun cfwm-surface-show (frame)
  "Make hidden FRAME visible at its record's current geometry."
  (when (cfwm--live-frame-p frame)
    (let* ((frame-resize-pixelwise t)
           (controller (frame-parameter frame 'cfwm-controller))
           (id (frame-parameter frame 'cfwm-window-id))
           (window (and controller id (cfwm--window-record controller id)))
           (rect (and window (cfwm--window-rect window))))
      (when rect (cfwm-surface-move frame rect))
      (make-frame-visible frame)
      (when (and rect (not (equal (cfwm-surface--frame-rect frame) rect)))
        (cfwm-surface-move frame rect))
      (raise-frame frame))))

(defun cfwm-surface-raise (frame)
  "Raise FRAME and focus it unless it has `no-accept-focus'."
  (when (cfwm--live-frame-p frame)
    (raise-frame frame)
    (unless (frame-parameter frame 'no-accept-focus)
      (select-frame frame)
      (select-frame-set-input-focus frame))
    (setq cfwm-surface--painted-selection (selected-frame))
    (cfwm-surface--sync-focus-chrome)
    (cfwm-surface--refresh-parent-mode-line)))

;;;; Title bar and buffer adoption

(defun cfwm-surface--escape-percent (str)
  "Escape `%' as `%%' in STR while preserving text properties."
  (if (and (stringp str) (string-match-p "%" str))
      (replace-regexp-in-string
       "%" (lambda (m) (apply #'propertize "%%" (text-properties-at 0 m)))
       str t t)
    str))

(defun cfwm-surface--tab-line-value ()
  "Return the cached pre-escaped title strip string for the current window."
  (or (frame-parameter (window-frame) 'cfwm-tab-line-str) ""))

(defun cfwm-surface--parent-bottom-windows (parent)
  "Return bottom windows of PARENT eligible for the mode-line proxy, left to right."
  (when (cfwm--live-frame-p parent)
    (let* ((root-bottom (nth 3 (window-pixel-edges (frame-root-window parent))))
           (wins (cl-remove-if-not
                  (lambda (w)
                    (let ((ml (window-parameter w 'mode-line-format)))
                      (and (window-live-p w)
                           (not (window-minibuffer-p w))
                           (= (nth 3 (window-pixel-edges w)) root-bottom)
                           (or (null ml)
                               (equal ml cfwm-surface--parent-ml-spec)))))
                  (window-list parent 'no-minibuf))))
      (sort wins (lambda (a b)
                   (< (nth 0 (window-pixel-edges a))
                      (nth 0 (window-pixel-edges b))))))))

(defun cfwm-surface--focused-pane-for-parent (parent)
  "Return the focused visible pane record over PARENT, or nil."
  (when-let* ((ctrl (and (cfwm--live-frame-p parent)
                         (frame-parameter parent 'cfwm-controller))))
    (unless (cfwm--home-active-p ctrl)
      (let* ((sel (selected-frame))
             (id (or (and (eq (frame-parent sel) parent)
                          (frame-parameter sel 'cfwm-window-id))
                     (cfwm--focused ctrl)))
             (win (and id (cfwm--window-record ctrl id))))
        (when (and win
                   (eq (cfwm--window-workspace win) (cfwm--controller-active ctrl))
                   (not (eq (cfwm--window-state win) 'minimized))
                   (cfwm--live-frame-p (cfwm--window-frame win))
                   (frame-visible-p (cfwm--window-frame win)))
          win)))))

(defun cfwm-surface--parent-mode-line ()
  "Render the focused pane's live mode line on its parent frame's bottom bar."
  (if cfwm-surface--in-parent-ml
      ""
    (let* ((cfwm-surface--in-parent-ml t)
           (win (selected-window))
           (parent (and (window-live-p win) (window-frame win)))
           (bottoms (cfwm-surface--parent-bottom-windows parent))
           (pane (cfwm-surface--focused-pane-for-parent parent)))
      (cond
       ((and pane (eq win (car bottoms)))
        (let* ((pframe (cfwm--window-frame pane))
               (pwin (cfwm--live-window pframe))
               (pbuf (and (window-live-p pwin) (window-buffer pwin)))
               (face (if (facep 'mode-line-active) 'mode-line-active 'mode-line)))
          (if (and (window-live-p pwin) (buffer-live-p pbuf))
              (let* ((fmt (with-current-buffer pbuf
                            (or mode-line-format
                                (default-value 'mode-line-format))))
                     (rendered (cfwm-surface--escape-percent
                                (format-mode-line fmt face pwin pbuf))))
                (concat rendered
                        (propertize " "
                                    'display `(space :align-to (,(window-pixel-width win)))
                                    'face face)))
            "")))
       (pane
        (let ((face (if (facep 'mode-line-active) 'mode-line-active 'mode-line)))
          (propertize " "
                      'display `(space :align-to (,(window-pixel-width win)))
                      'face face)))
       (t
        (let* ((buf (and (window-live-p win) (window-buffer win)))
               (fmt (and (buffer-live-p buf)
                         (with-current-buffer buf
                           (or mode-line-format
                               (default-value 'mode-line-format))))))
          (if fmt
              (cfwm-surface--escape-percent
               (format-mode-line fmt nil win buf))
            "")))))))

(defun cfwm-surface--sync-parent-mode-line ()
  "Attach the focused-pane mode-line proxy to each active parent's bottom bar."
  (dolist (parent (delete-dups
                   (delq nil (mapcar #'frame-parent (cfwm-surface--frames)))))
    (when (cfwm--live-frame-p parent)
      (let ((bottoms (cfwm-surface--parent-bottom-windows parent)))
        (dolist (w (window-list parent 'no-minibuf))
          (cond
           ((memq w bottoms)
            (when (null (window-parameter w 'mode-line-format))
              (set-window-parameter w 'mode-line-format
                                    cfwm-surface--parent-ml-spec)))
           ((equal (window-parameter w 'mode-line-format)
                   cfwm-surface--parent-ml-spec)
            (set-window-parameter w 'mode-line-format nil)))))))
  (force-mode-line-update t))

(defun cfwm-surface--clear-parent-mode-line ()
  "Remove the focused-pane mode-line proxy from all top-level parent windows."
  (setq cfwm-surface--ml-stamp nil)
  (dolist (frame (frame-list))
    (when (and (cfwm--live-frame-p frame) (not (frame-parent frame)))
      (dolist (w (window-list frame 'no-minibuf))
        (when (equal (window-parameter w 'mode-line-format)
                     cfwm-surface--parent-ml-spec)
          (set-window-parameter w 'mode-line-format nil)))))
  (force-mode-line-update t))

(defun cfwm-surface--refresh-parent-mode-line ()
  "Mark the parent mode line dirty when the focused pane's state changed."
  (let* ((sel (selected-frame))
         (pwin (and (cfwm--live-frame-p sel)
                    (frame-parameter sel 'cfwm-window-id)
                    (cfwm--live-window sel)))
         (pbuf (and (window-live-p pwin) (window-buffer pwin)))
         (stamp (when (buffer-live-p pbuf)
                  (list sel pbuf
                        (buffer-modified-tick pbuf)
                        (buffer-modified-p pbuf)
                        (buffer-local-value 'buffer-read-only pbuf)
                        (buffer-local-value 'major-mode pbuf)
                        (window-point pwin)
                        (window-start pwin)
                        (with-current-buffer pbuf (point-min))
                        (with-current-buffer pbuf (point-max))))))
    (unless (equal stamp cfwm-surface--ml-stamp)
      (setq cfwm-surface--ml-stamp stamp)
      (let* ((parent (and (cfwm--live-frame-p sel) (frame-parent sel)))
             (bottom (car (cfwm-surface--parent-bottom-windows parent)))
             (mbuf (and (window-live-p bottom) (window-buffer bottom))))
        (if (buffer-live-p mbuf)
            (with-current-buffer mbuf
              (force-mode-line-update))
          (force-mode-line-update t))))))

(defun cfwm-surface--buffer-owner (buffer)
  "Return (CONTROLLER . ID) for a live pane holding BUFFER, or nil."
  (cl-loop for controller in cfwm--controllers
           when (cfwm--controller-p controller)
           thereis
           (cl-loop for window in (cfwm--controller-window-list controller)
                    when (or (eq (cfwm--window-buffer window) buffer)
                             (cl-some (lambda (tab) (eq (cfwm--tab-buffer tab) buffer))
                                      (cfwm--window-tabs window)))
                    return (cons controller (cfwm--window-id window)))))

(defun cfwm-surface--release-buffer (buffer)
  "Disable pane mode on BUFFER, or rebind it to another surviving owner pane."
  (when (buffer-live-p buffer)
    (let ((owner (cfwm-surface--buffer-owner buffer)))
      (with-current-buffer buffer
        (if owner
            (setq cfwm--pane-controller (car owner)
                  cfwm--pane-id (cdr owner))
          (when cfwm-surface--pane-mode
            (cfwm-surface--pane-mode -1))
          (setq cfwm--pane-controller nil
                cfwm--pane-id nil))))))

(defun cfwm-surface--pane-buffer-setup (buffer controller id)
  "Enable `cfwm-surface--pane-mode' and pane ownership metadata on BUFFER."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq cfwm--pane-controller controller
            cfwm--pane-id id)
      (cfwm-surface--pane-mode 1))))

(defun cfwm-surface--show-title (frame root title enabled focus)
  "Paint TITLE/tabs into ROOT's native `tab-line' parameter on FRAME."
  (let* ((record (cfwm--window-record (frame-parameter frame 'cfwm-controller)
                                      (frame-parameter frame 'cfwm-window-id)))
         (text (cond ((not enabled) nil)
                     (record (cfwm-title-string record (window-total-width root)
                                                focus frame))
                     (t (format " %s " title)))))
    (if (null text)
        (progn
          (set-frame-parameter frame 'cfwm-tab-line-str nil)
          (unless (eq (window-parameter root 'tab-line-format) 'none)
            (set-window-parameter root 'tab-line-format 'none)
            (force-mode-line-update)))
      (let* ((escaped (cfwm-surface--escape-percent text))
             (changed (not (equal-including-properties
                            escaped (frame-parameter frame 'cfwm-tab-line-str))))
             (need-param (not (equal (window-parameter root 'tab-line-format)
                                     cfwm-surface--tab-line-spec))))
        (when changed (set-frame-parameter frame 'cfwm-tab-line-str escaped))
        (when need-param
          (set-window-parameter root 'tab-line-format cfwm-surface--tab-line-spec))
        (when (or changed need-param) (force-mode-line-update))))))

(defun cfwm-surface--sync-tab-buffer (controller id buffer &optional renamed)
  "Update pane ID's active tab to follow BUFFER (or its new name when RENAMED)."
  (when (and controller id (buffer-live-p buffer) (not (minibufferp buffer)))
    (let* ((window (cfwm--window-record controller id))
           (tab (and window (cfwm--window-active window))))
      (when (and tab (or renamed (not (eq (cfwm--tab-buffer tab) buffer))))
        (setf (cfwm--tab-buffer tab) buffer
              (cfwm--tab-title tab) (buffer-name buffer)
              (cfwm--window-title window) (buffer-name buffer))
        (cfwm-present-refresh-dock)))))

(defun cfwm-surface--adopt-buffer (frame)
  "Keep FRAME's displayed buffer synchronized with its pane tab and minor mode."
  (let* ((frame-resize-pixelwise t)
         (root (cfwm--live-window frame))
         (controller (frame-parameter frame 'cfwm-controller))
         (id (frame-parameter frame 'cfwm-window-id))
         (buffer (and (window-live-p root) (window-buffer root))))
    (when (and buffer controller id (cfwm--window-record controller id))
      (set-window-parameter root 'mode-line-format 'none)
      (let ((pad (max 0 childframe-wm-pane-padding)))
        (unless (equal (window-fringes root) (list pad pad nil nil))
          (set-window-fringes root pad pad nil)))
      (let ((known (frame-parameter frame 'cfwm-pane-buffer))
            (known-name (frame-parameter frame 'cfwm-pane-buffer-name))
            (cur-name (buffer-name buffer)))
        (set-frame-parameter frame 'cfwm-pane-modified
                             (and (buffer-file-name buffer)
                                  (buffer-modified-p buffer)))
        (cond
         ((not (eq buffer known))
          (set-frame-parameter frame 'cfwm-pane-buffer buffer)
          (set-frame-parameter frame 'cfwm-pane-buffer-name cur-name)
          (cfwm-surface--sync-tab-buffer controller id buffer)
          (when (and known (buffer-live-p known) (not (eq known buffer)))
            (cfwm-surface--release-buffer known)))
         ((and known-name (not (equal cur-name known-name)))
          (set-frame-parameter frame 'cfwm-pane-buffer-name cur-name)
          (cfwm-surface--sync-tab-buffer controller id buffer t)))
        (unless (with-current-buffer buffer
                  (and cfwm-surface--pane-mode
                       (eq cfwm--pane-id id)
                       (eq cfwm--pane-controller controller)))
          (cfwm-surface--pane-buffer-setup buffer controller id))))))

(defun cfwm-surface--title-bar (&optional frame)
  "Rebuild FRAME's `tab-line' title strip from its tabs, focus, and width."
  (unless cfwm-surface--drawing
    (let* ((frame (or frame (selected-frame)))
           (root (cfwm--live-window frame))
           (cfwm-surface--drawing t))
      (when (and (cfwm--live-frame-p frame) (window-live-p root))
        (cfwm-surface--adopt-buffer frame)
        (let* ((title (or (frame-parameter frame 'cfwm-window) cfwm--default-title))
               (controller (frame-parameter frame 'cfwm-controller))
               (id (frame-parameter frame 'cfwm-window-id))
               (record (and controller id (cfwm--window-record controller id)))
               (enabled (cfwm-title-enabled-p frame))
               (focus (cfwm-surface--focused-p frame))
               (palette (cfwm-theme-cached-palette frame))
               (accent (plist-get palette :accent))
               (line (plist-get palette :line))
               (floated (and record (cfwm--controller-p controller)
                             (eq (cfwm--controller-layout controller) 'tiled)
                             (cfwm--window-float-flag-p record)))
               (border (cond
                        (focus (or accent line))
                        (floated (cfwm-theme--mix-hex accent line 0.55 accent))
                        (t line))))
          (when (stringp border)
            (set-face-background 'internal-border border frame)
            (set-face-background 'child-frame-border border frame))
          (set-frame-parameter frame 'cfwm-drawn-focus focus)
          (cfwm-surface--show-title frame root title enabled focus))))))

;;;; Theme restyling

(defun cfwm-surface--restyle (frame)
  "Paint FRAME using its parent frame's palette and default `tab-line' font."
  (let* ((frame-resize-pixelwise t)
         (parent (or (frame-parent frame) frame))
         (palette (cfwm-theme-cached-palette frame))
         (surface (plist-get palette :surface))
         (bar (plist-get palette :bar))
         (line (plist-get palette :line))
         (ink (plist-get palette :ink))
         (family (face-attribute 'default :family parent t))
         (height (face-attribute 'default :height parent t)))
    (set-face-background 'default surface frame)
    (set-face-foreground 'default ink frame)
    (set-face-background 'internal-border line frame)
    (set-face-background 'child-frame-border line frame)
    (set-face-background 'header-line bar frame)
    (set-face-foreground 'header-line ink frame)
    (set-face-attribute 'tab-line frame
                        :inherit nil
                        :family (if (stringp family) family 'unspecified)
                        :height (if (integerp height) height 'unspecified)
                        :weight 'normal :slant 'normal
                        :background bar :foreground ink
                        :box nil :underline nil :overline nil)
    (set-face-attribute 'fringe frame
                        :background surface
                        :foreground (plist-get palette :ink-muted))
    (set-face-background 'vertical-border bar frame)
    (let ((root (cfwm--live-window frame))
          (pad (max 0 childframe-wm-pane-padding)))
      (when (window-live-p root)
        (set-window-parameter root 'mode-line-format 'none)
        (unless (equal (window-fringes root) (list pad pad nil nil))
          (set-window-fringes root pad pad nil))))))

(defun cfwm-surface--theme-changed (&rest _)
  "Invalidate cached palettes and repaint all panes, mats, popup and dock."
  (cfwm-theme-clear-cache)
  (dolist (frame (cfwm-surface--frames))
    (cfwm-surface--restyle frame)
    (cfwm-surface--title-bar frame)
    (when-let* ((parent (frame-parent frame)))
      (cfwm-surface--mat-repaint parent)))
  (dolist (pair cfwm-surface--mats)
    (cfwm-surface--mat-repaint (car pair)))
  (cfwm-input--restyle)
  (when (fboundp 'cfwm-dock--restyle)
    (cfwm-dock--restyle)))

;;;; Geometry, focus and lifecycle hooks

(defun cfwm-surface--native-resize (controller id old cur)
  "Translate a native OS border drag from OLD rect to CUR rect into seam resize."
  (let* ((ox (nth 0 old)) (oy (nth 1 old))
         (ow (nth 2 old)) (oh (nth 3 old))
         (cx (nth 0 cur)) (cy (nth 1 cur))
         (cw (nth 2 cur)) (ch (nth 3 cur))
         (pt (cfwm-drag--pointer-point (mouse-pixel-position)))
         (px (car-safe pt)) (py (cdr-safe pt))
         (sides nil) (tx cx) (ty cy))
    (when (and px (>= (abs (- cw ow)) 4))
      (let* ((side (if (> (abs (- cx ox)) (abs (- (+ cx cw) (+ ox ow)))) 'left 'right))
             (edge-x (if (eq side 'left) cx (+ cx cw))))
        (when (<= (abs (- px edge-x)) 48)
          (setq sides (cons side sides) tx edge-x))))
    (when (and py (>= (abs (- ch oh)) 4))
      (let* ((side (if (> (abs (- cy oy)) (abs (- (+ cy ch) (+ oy oh)))) 'top 'bottom))
             (edge-y (if (eq side 'top) cy (+ cy ch))))
        (when (<= (abs (- py edge-y)) 48)
          (setq sides (cons side sides) ty edge-y))))
    (when sides
      (cfwm--push-undo controller)
      (cfwm--resize-to controller id sides (cons tx ty)))))

(defun cfwm-surface--snap-tiled ()
  "Reconcile externally resized tiled panes with their split tree."
  (setq cfwm-surface--snap-timer nil)
  (unless cfwm-drag--active
    (dolist (frame (cfwm-surface--frames))
      (let* ((controller (frame-parameter frame 'cfwm-controller))
             (id (frame-parameter frame 'cfwm-window-id))
             (window (and controller id (cfwm--window-record controller id))))
        (when (and window (frame-visible-p frame)
                   (not (frame-parameter frame 'cfwm-syncing))
                   (not (cfwm--window-floating-p controller window)))
          (let ((cur (cfwm-surface--frame-rect frame))
                (old (cfwm--window-rect window)))
            (unless (equal cur old)
              (cfwm-surface--native-resize controller id old cur)
              (unless (equal (cfwm-surface--frame-rect frame)
                             (cfwm--window-rect window))
                (childframe-wm-retile controller)))))))))

(defun cfwm-surface--sync-geometry ()
  "Record user-driven floating frame moves/resizes back into window records."
  (dolist (pane-frame (cfwm-surface--frames))
    (let* ((controller (frame-parameter pane-frame 'cfwm-controller))
           (id (frame-parameter pane-frame 'cfwm-window-id))
           (window (and controller id (cfwm--window-record controller id))))
      (when (and window (frame-visible-p pane-frame)
                 (cfwm--window-floating-p controller window)
                 (not (frame-parameter pane-frame 'cfwm-syncing)))
        (let ((rect (cfwm-surface--frame-rect pane-frame)))
          (unless (equal rect (cfwm--window-rect window))
            (setf (cfwm--window-saved window) nil
                  (cfwm--window-rect window) rect)))))))

(defun cfwm-surface--retile-controllers (frame)
  "Retile controllers whose top-level parent FRAME changed size."
  (unless (and (framep frame) (frame-parent frame))
    (dolist (controller (delete-dups (mapcar (lambda (f)
                                               (frame-parameter f 'cfwm-controller))
                                             (cfwm-surface--frames))))
      (let ((parent (and controller (cfwm--controller-parent controller))))
        (when (and controller (cfwm--live-frame-p parent)
                   (hash-table-p (cfwm--controller-windows controller)))
          (let ((size (cons (frame-pixel-width parent)
                            (frame-pixel-height parent))))
            (unless (equal size (gethash controller cfwm-surface--parent-sizes))
              (puthash controller size cfwm-surface--parent-sizes)
              (childframe-wm-retile controller))))))))

(defun cfwm-surface--refresh-titles ()
  "Repaint every pane title bar at its settled width."
  (setq cfwm-surface--title-timer nil)
  (dolist (frame (cfwm-surface--frames))
    (cfwm-surface--title-bar frame)))

(defun cfwm-surface--schedule-snap (frame)
  "Schedule one idle tiled reconciliation unless FRAME is an auxiliary frame."
  (unless (or (cfwm-surface--aux-frame-p frame) (timerp cfwm-surface--snap-timer))
    (setq cfwm-surface--snap-timer
          (run-with-idle-timer 0.08 nil #'cfwm-surface--snap-tiled))))

(defun cfwm-surface--on-move-frame (frame)
  "Respond to FRAME moving: sync floating geometry and schedule tiled snap."
  (unless (cfwm-surface--aux-frame-p frame)
    (cfwm-surface--sync-geometry)
    (cfwm-surface--schedule-snap frame)))

(defun cfwm-surface--on-size-change (&optional frame &rest _)
  "Respond to FRAME size change: retile, sync geometry, snap, and refresh titles."
  (unless (cfwm-surface--aux-frame-p frame)
    (cfwm-surface--retile-controllers frame)
    (cfwm-surface--sync-geometry)
    (cfwm-surface--schedule-snap frame)
    (unless (timerp cfwm-surface--title-timer)
      (setq cfwm-surface--title-timer
            (run-with-idle-timer 0.05 nil #'cfwm-surface--refresh-titles)))))

(defun cfwm-surface--sync-focus-chrome ()
  "Repaint any live pane whose drawn focus state differs from current focus."
  (dolist (frame (cfwm-surface--frames))
    (let ((focused (cfwm-surface--focused-p frame))
          (was-focused (frame-parameter frame 'cfwm-drawn-focus)))
      (unless (eq was-focused focused)
        (cfwm-surface--title-bar frame)))))

(defun cfwm-surface--on-focus-change (&rest _)
  "Update focus-styled title bars and auto-dismiss `:dismiss t' panes."
  (dolist (frame (cfwm-surface--frames))
    (let ((focused (cfwm-surface--focused-p frame))
          (was-focused (frame-parameter frame 'cfwm-drawn-focus)))
      (unless (eq was-focused focused)
        (cfwm-surface--title-bar frame))
      (when (and was-focused (not focused))
        (let* ((controller (frame-parameter frame 'cfwm-controller))
               (id (frame-parameter frame 'cfwm-window-id))
               (window (and controller id (cfwm--window-record controller id))))
          (when (and window (eq (cfwm--window-dismiss window) t))
            (childframe-wm-close controller id)))))))

;;;; Pane minor mode and window-command remapping

(defun cfwm-surface--pane-keys-active-p ()
  "Return non-nil when remapped pane commands should answer on the current frame."
  (or (and (frame-parameter (selected-frame) 'cfwm-window-id) t)
      (and (bound-and-true-p cfwm--pane-controller)
           (cfwm--controller-p cfwm--pane-controller)
           (not (eq (cfwm--controller-presenter cfwm--pane-controller) 'frames)))))

(defun cfwm-surface--pane-key-filter (cmd)
  "Return CMD only when the selected frame should answer pane commands."
  (when (cfwm-surface--pane-keys-active-p) cmd))

(defun cfwm-surface--popup-key-filter (cmd)
  "Return CMD only when the focused pane is a transient `display-buffer' popup."
  (let* ((frame (selected-frame))
         (ctrl (or (frame-parameter frame 'cfwm-controller)
                   (and (bound-and-true-p cfwm--pane-controller)
                        (cfwm--controller-p cfwm--pane-controller)
                        (not (eq (cfwm--controller-presenter cfwm--pane-controller) 'frames))
                        cfwm--pane-controller)))
         (id (or (frame-parameter frame 'cfwm-window-id)
                 (and ctrl (bound-and-true-p cfwm--pane-id))))
         (win (and ctrl id (cfwm--window-record ctrl id))))
    (when (and win (cfwm--window-popup win)) cmd)))

(defvar cfwm-surface--pane-map
  (let ((map (make-sparse-keymap)))
    (dolist (pair '((split-window-below . childframe-wm-split-below)
                    (split-window-right . childframe-wm-split-right)
                    (delete-window . childframe-wm-close-focused)
                    (delete-other-windows . childframe-wm-toggle-maximize-focused)
                    (other-window . childframe-wm-cycle)
                    (other-frame . childframe-wm-home)
                    (windmove-left . childframe-wm-focus-left)
                    (windmove-right . childframe-wm-focus-right)
                    (windmove-up . childframe-wm-focus-up)
                    (windmove-down . childframe-wm-focus-down)
                    (tab-new . childframe-wm-tab-new)
                    (tab-close . childframe-wm-tab-close-focused)
                    (tab-next . childframe-wm-tab-next-focused)
                    (tab-previous . childframe-wm-tab-previous-focused)
                    (tab-bar-new-tab . childframe-wm-tab-new)
                    (tab-bar-close-tab . childframe-wm-tab-close-focused)
                    (tab-close-other . childframe-wm-tab-close-others-focused)
                    (tab-close-others . childframe-wm-tab-close-others-focused)
                    (tab-bar-close-other-tabs . childframe-wm-tab-close-others-focused)))
      (define-key map (vector 'remap (car pair))
                  `(menu-item "" ,(cdr pair) :filter cfwm-surface--pane-key-filter)))
    (define-key map [remap quit-window]
                `(menu-item "" ,#'childframe-wm-quit-popup-window
                            :filter cfwm-surface--popup-key-filter))
    (cfwm-drag--bind-chrome-mouse map t))
  "Keymap translating Emacs window/tab commands into pane operations.")

(define-minor-mode cfwm-surface--pane-mode
  "Buffer-local mode remapping Emacs window commands to pane operations."
  :lighter nil
  :keymap cfwm-surface--pane-map
  (if cfwm-surface--pane-mode
      (add-hook 'post-command-hook #'cfwm-surface--retire-if-stale nil t)
    (remove-hook 'post-command-hook #'cfwm-surface--retire-if-stale t)))

(defun cfwm-surface--retire-if-stale ()
  "Repair or retire buffer-local pane state if its owning record vanished."
  (let* ((frame (selected-frame))
         (frame-ctrl (and (cfwm--live-frame-p frame)
                          (frame-parameter frame 'cfwm-controller)))
         (frame-id (and (cfwm--live-frame-p frame)
                        (frame-parameter frame 'cfwm-window-id))))
    (cond
     ((and frame-ctrl frame-id)
      (if (cfwm--window-record frame-ctrl frame-id)
          (unless (and (eq cfwm--pane-controller frame-ctrl)
                       (eq cfwm--pane-id frame-id))
            (setq cfwm--pane-controller frame-ctrl
                  cfwm--pane-id frame-id))
        (cfwm-surface--release-buffer (current-buffer))
        (when (frame-parent frame)
          (cfwm-surface--clear-title-cache frame)
          (ignore-errors (delete-frame frame t)))))
     ((and cfwm--pane-controller cfwm--pane-id
           (not (cfwm--window-record cfwm--pane-controller cfwm--pane-id)))
      (cfwm-surface--release-buffer (current-buffer))))))

;;;; Single-window guard, orphan sweep and live tracking

(defun cfwm-surface--keep-single-window ()
  "Merge any accidental internal window split inside a pane back into one window."
  (unless cfwm-surface--merging
    (let ((cfwm-surface--merging t))
      (dolist (frame (cfwm-surface--frames))
        (when (cdr (window-list frame))
          (with-selected-frame frame
            (let ((win (frame-selected-window frame)))
              (when (window-live-p win)
                (ignore-errors (delete-other-windows win)))))))
      (cfwm-surface--sync-parent-mode-line))))

(defun cfwm-surface--orphan-frames ()
  "Return child frames created by this package that no live controller owns."
  (let ((live nil)
        (popup (and (boundp 'cfwm-input--popup) cfwm-input--popup))
        (preview (and (boundp 'cfwm-drag--preview) cfwm-drag--preview))
        (out nil))
    (dolist (controller cfwm--controllers)
      (when (cfwm--controller-p controller)
        (maphash (lambda (_id w) (push (cfwm--window-frame w) live))
                 (cfwm--controller-windows controller))))
    (dolist (frame (frame-list))
      (pcase (frame-parameter frame 'cfwm-role)
        ('pane
         (when (and (frame-parameter frame 'cfwm-controller)
                    (frame-parameter frame 'cfwm-window-id)
                    (not (memq frame live)))
           (push frame out)))
        ('input (unless (eq frame popup) (push frame out)))
        ('preview (unless (eq frame preview) (push frame out)))))
    out))

(defun cfwm-surface--sweep ()
  "Delete all orphaned helper and pane frames."
  (dolist (frame (cfwm-surface--orphan-frames))
    (cfwm-surface--clear-title-cache frame)
    (ignore-errors (delete-frame frame t))))

(defun cfwm-surface--prune (&optional deleted-frame)
  "Close window records whose child frames were deleted externally."
  (unless (and (framep deleted-frame)
               (frame-parameter deleted-frame 'cfwm-closing))
    (let ((pruned nil))
      (dolist (controller cfwm--controllers)
        (when (and (cfwm--controller-p controller)
                   (eq (cfwm--controller-presenter controller) 'frames)
                   (cfwm--live-frame-p (cfwm--controller-parent controller)))
          (dolist (window (copy-sequence (cfwm--controller-window-list controller)))
            (let ((frame (cfwm--window-frame window)))
              (when (and (framep frame)
                         (not (frame-parameter frame 'cfwm-closing))
                         (or (eq frame deleted-frame)
                             (not (cfwm--live-frame-p frame))))
                (setf (cfwm--window-frame window) nil)
                (setq pruned t)
                (childframe-wm-close controller (cfwm--window-id window)))))))
      (when (and pruned
                 (not (cl-some (lambda (frame)
                                 (and (not (eq frame deleted-frame))
                                      (cfwm--live-frame-p frame)
                                      (frame-parameter frame 'cfwm-window)))
                               (frame-list))))
        (cfwm-surface--stop-tracking)))))

(defun cfwm-surface--sync-rows ()
  "Repaint panes whose buffer, name, modified flag, or minor mode drifted."
  (dolist (frame (cfwm-surface--frames))
    (let* ((root (cfwm--live-window frame))
           (buffer (and (window-live-p root) (window-buffer root))))
      (when (and buffer (frame-parameter frame 'cfwm-window-id)
                 (or (not (eq buffer (frame-parameter frame 'cfwm-pane-buffer)))
                     (not (equal (buffer-name buffer)
                                 (frame-parameter frame 'cfwm-pane-buffer-name)))
                     (not (eq (and (buffer-file-name buffer) (buffer-modified-p buffer))
                              (frame-parameter frame 'cfwm-pane-modified)))
                     (not (buffer-local-value 'cfwm-surface--pane-mode buffer))))
        (cfwm-surface--title-bar frame)))))

(defun cfwm-surface--selection-changed ()
  "Sync focus order, title bars, and taskbar when `selected-frame' changes."
  (cfwm-surface--sync-rows)
  (let ((selected (selected-frame))
        (previous cfwm-surface--painted-selection))
    (unless (eq selected previous)
      (cfwm-surface--sweep)
      (setq cfwm-surface--painted-selection selected)
      (if (null (cfwm-surface--frames))
          (cfwm-surface--stop-tracking)
        (when (and (cfwm--live-frame-p previous)
                   (frame-parameter previous 'cfwm-window-id))
          (cfwm-surface--title-bar previous))
        (when (frame-parameter selected 'cfwm-window-id)
          (let ((controller (frame-parameter selected 'cfwm-controller))
                (id (frame-parameter selected 'cfwm-window-id)))
            (if (and controller id (cfwm--window-record controller id))
                (progn
                  (cfwm--sync-selected-pane controller id)
                  (cfwm-surface--title-bar selected))
              (cfwm-surface--clear-title-cache selected)
              (ignore-errors (delete-frame selected t))
              (setq cfwm-surface--painted-selection nil))))
        (cfwm-present-refresh-dock))))
  (cfwm-surface--refresh-parent-mode-line))

(defun cfwm-surface--buffer-changed (&optional frame-or-window)
  "Queue a title-bar refresh when a pane window switches buffer."
  (let ((frame (cond ((framep frame-or-window) frame-or-window)
                     ((windowp frame-or-window) (window-frame frame-or-window))
                     ((framep (selected-frame)) (selected-frame)))))
    (when (and (cfwm--live-frame-p frame)
               (frame-parameter frame 'cfwm-window-id))
      (run-at-time 0 nil (lambda (f)
                           (when (cfwm--live-frame-p f)
                             (cfwm-surface--title-bar f)))
                   frame))))

(defun cfwm-surface--strip-child-tab-bars ()
  "Keep `tab-bar-lines' at 0 on every `childframe-wm' child frame."
  (dolist (frame (frame-list))
    (when (and (cfwm--live-frame-p frame)
               (frame-parent frame)
               (frame-parameter frame 'cfwm-role)
               (not (eql (frame-parameter frame 'tab-bar-lines) 0)))
      (set-frame-parameter frame 'tab-bar-lines 0))))

(defun cfwm-surface--start-tracking ()
  "Install runtime hooks while one or more child-frame panes are open."
  (add-hook 'post-command-hook #'cfwm-surface--selection-changed)
  (add-hook 'window-configuration-change-hook #'cfwm-surface--keep-single-window)
  (add-hook 'window-buffer-change-functions #'cfwm-surface--buffer-changed)
  (add-hook 'move-frame-functions #'cfwm-surface--on-move-frame)
  (add-hook 'window-size-change-functions #'cfwm-surface--on-size-change)
  (add-hook 'delete-frame-functions #'cfwm-surface--prune)
  (add-hook 'tab-bar-mode-hook #'cfwm-surface--strip-child-tab-bars)
  (add-function :after after-focus-change-function #'cfwm-surface--on-focus-change)
  (add-hook 'enable-theme-functions #'cfwm-surface--theme-changed)
  (add-hook 'disable-theme-functions #'cfwm-surface--theme-changed))

(defun cfwm-surface--stop-tracking ()
  "Remove runtime hooks once the last child-frame pane closes."
  (remove-hook 'post-command-hook #'cfwm-surface--selection-changed)
  (remove-hook 'window-configuration-change-hook #'cfwm-surface--keep-single-window)
  (remove-hook 'window-buffer-change-functions #'cfwm-surface--buffer-changed)
  (remove-hook 'move-frame-functions #'cfwm-surface--on-move-frame)
  (remove-hook 'window-size-change-functions #'cfwm-surface--on-size-change)
  (remove-hook 'delete-frame-functions #'cfwm-surface--prune)
  (remove-hook 'tab-bar-mode-hook #'cfwm-surface--strip-child-tab-bars)
  (remove-function after-focus-change-function #'cfwm-surface--on-focus-change)
  (unless (and (fboundp 'childframe-wm-dock-enabled-p)
               (childframe-wm-dock-enabled-p))
    (remove-hook 'enable-theme-functions #'cfwm-surface--theme-changed)
    (remove-hook 'disable-theme-functions #'cfwm-surface--theme-changed))
  (cfwm-theme-clear-cache)
  (setq cfwm-surface--painted-selection nil)
  (cfwm-surface--clear-parent-mode-line)
  (cfwm-input--cleanup))

(provide 'childframe-wm-surface)
;;; childframe-wm-surface.el ends here
