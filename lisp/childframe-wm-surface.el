;;; childframe-wm-surface.el --- Draw a window as a child frame -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the `frames' presenter.  One child frame per window, with its
;; mode line hidden per-window (`mode-line-format' window parameter) and its
;; title/tab strip rendered in the window's native `tab-line' chrome
;; (`tab-line-format' window parameter) with a fixed height pinned to the
;; parent frame's default font.  Buffers are never mutated with overlays and
;; scrolling runs at native speed with zero hooks.

;;; Code:

(require 'cl-lib)
(require 'color)
(require 'childframe-wm-record)
(require 'childframe-wm-theme)
(require 'childframe-wm-title)
(require 'childframe-wm-minibuffer)
(require 'childframe-wm-drag)

(defvar cfwm--controllers)
(defvar cfwm-surface--pane-mode)
(defvar cfwm-surface--palettes)
(declare-function cfwm--pane-buffer-setup "childframe-wm" (buffer controller id))
(declare-function cfwm--refresh-dock "childframe-wm" ())
(declare-function cfwm--announce-focus "childframe-wm" (controller))
(declare-function cfwm--sync-selected-pane "childframe-wm" (controller id))
(declare-function cfwm-drag--clear-cache "childframe-wm-drag" ())
(declare-function cfwm-drag--mouse-2-up "childframe-wm-drag" (event))
(declare-function cfwm-drag--tab-line-up "childframe-wm-drag" (event))
(declare-function cfwm-drag--pointer-point "childframe-wm-drag" (position))
(declare-function cfwm-drag--mat-press "childframe-wm-drag" (event))
(declare-function cfwm-input--restyle "childframe-wm-minibuffer" (&optional frame))
(declare-function cfwm-input--cleanup "childframe-wm-minibuffer" ())
(declare-function cfwm-dock--restyle "childframe-wm-dock" (&optional frame))
(declare-function childframe-wm-dock-enabled-p "childframe-wm-dock" ())
(declare-function childframe-wm-quit-popup-window "childframe-wm" ())

(declare-function childframe-wm-split-below "childframe-wm" ())
(declare-function childframe-wm-split-right "childframe-wm" ())
(declare-function childframe-wm-close-focused "childframe-wm" ())
(declare-function childframe-wm-toggle-maximize-focused "childframe-wm" ())
(declare-function childframe-wm-cycle "childframe-wm" (&optional n))
(declare-function childframe-wm-home "childframe-wm" ())
(declare-function childframe-wm-focus-left "childframe-wm" ())
(declare-function childframe-wm-focus-right "childframe-wm" ())
(declare-function childframe-wm-focus-up "childframe-wm" ())
(declare-function childframe-wm-focus-down "childframe-wm" ())
(declare-function childframe-wm-tab-new "childframe-wm" ())
(declare-function childframe-wm-tab-close-focused "childframe-wm" ())
(declare-function childframe-wm-tab-close-others-focused "childframe-wm" ())
(declare-function childframe-wm-tab-next-focused "childframe-wm" (&optional n))
(declare-function childframe-wm-close "childframe-wm" (controller id))
(declare-function cfwm--window-record "childframe-wm" (controller id))
(declare-function cfwm--push-undo "childframe-wm" (controller))
(declare-function childframe-wm-resize-to "childframe-wm" (controller id sides position))
(declare-function childframe-wm-retile "childframe-wm" (controller))
(declare-function cfwm--controller-tile-weights "childframe-wm" (controller))
(declare-function cfwm--controller-layout "childframe-wm" (controller))
(declare-function cfwm--controller-presenter "childframe-wm" (controller))
(declare-function cfwm--tile-area "childframe-wm" (controller))
(declare-function cfwm--controller-windows "childframe-wm" (controller))
(declare-function cfwm--controller-parent "childframe-wm" (controller))
(declare-function cfwm--controller-p "childframe-wm" (object))
(declare-function cfwm--controller-window-list "childframe-wm" (controller))

(defvar cfwm-surface--painted-selection nil
  "Frame the title rows were last painted for.")

(defvar childframe-wm-title-style 'auto
  "Which title-bar layout to draw: `auto' derives it from the window system.
`ns' puts round controls on the left with a centred title; `w32' puts caption
buttons on the right with a left-aligned title.  Nil draws no title bar.")

(defcustom childframe-wm-pane-padding 10
  "Inner left and right pixel padding (via fringes) inside every pane frame.
Because fringes are independent of `window-margins', packages such as
`margin-mode' cannot erase this horizontal breathing room or loop against it."
  :type 'integer
  :group 'childframe-wm)

(defun childframe-wm-surface-supported-p ()
  "Return non-nil where a child frame can be displayed."
  (or (display-graphic-p) (featurep 'tty-child-frames)))

(defvar cfwm-surface--mats nil
  "Alist of parent frame to the frame that fills its area behind the panes.")

(defun cfwm-surface--mat-colour (parent)
  "Return the surface colour the panes of PARENT sit on.
It is the palette's canvas, so the desk is always the darker of the two and the
panes lift off it in either theme."
  (plist-get (childframe-wm-palette parent) :canvas))

(defun cfwm-surface--mat-frame (parent)
  "Return the frame the panes of PARENT sit on, creating it when needed.
It exists so that the space between panes shows one deliberate surface instead
of whatever buffer the parent frame happens to display, which is what made a
seam look like a tear in the layout."
  (let ((frame (cdr (assq parent cfwm-surface--mats))))
    (unless (cfwm--live-frame-p frame)
      ;; a reload resets the alist but not the window server, so a double can
      ;; survive it and sit on top of the panes it was meant to sit under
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
      ;; the panes were created before their desk, so put visible ones back on top
      ;; without waking hidden panes belonging to other workspaces or minimized ones
      (dolist (pane (cfwm-surface--frames))
        (when (and (cfwm--live-frame-p pane)
                   (eq (frame-parent pane) parent)
                   (frame-visible-p pane))
          (ignore-errors (raise-frame pane)))))
    frame))

(defun cfwm-surface--mat-fit (parent area)
  "Make the mat of PARENT cover AREA, creating it when needed.
AREA nil drops the mat: nothing is left for it to sit behind."
  (if (null area)
      (let ((frame (cdr (assq parent cfwm-surface--mats))))
        (setq cfwm-surface--mats (assq-delete-all parent cfwm-surface--mats))
        (when (cfwm--live-frame-p frame) (ignore-errors (delete-frame frame t))))
    (let ((frame (cfwm-surface--mat-frame parent))
          (rect (list (nth 0 area) (nth 1 area) (nth 2 area) (nth 3 area))))
      (childframe-wm-surface-move frame rect))))

(defconst cfwm-surface--tab-line-spec
  '((:eval (cfwm-surface--tab-line-value)))
  "Window `tab-line-format' parameter that reads the frame's cached title bar.")

(defun cfwm-surface--escape-percent (str)
  "Escape `%' in STR to `%%' while preserving text properties on each match."
  (if (and (stringp str) (string-match-p "%" str))
      (replace-regexp-in-string
       "%"
       (lambda (m)
         (apply #'propertize "%%" (text-properties-at 0 m)))
       str t t)
    str))

(defun cfwm-surface--tab-line-value ()
  "Return the cached `%' -escaped title strip for the window being drawn.
Stored pre-escaped in `cfwm-tab-line-str' so `%'-constructs in file or buffer
names display literally while scrolling does zero work."
  (or (frame-parameter (window-frame) 'cfwm-tab-line-str) ""))

(defun cfwm-surface--apply-rect (frame rect)
  "Position and size FRAME so its outer pixel geometry matches RECT.
Binds `frame-resize-pixelwise' to t and updates position and size atomically
via `modify-frame-parameters' when possible, eliminating frame-grid rounding
and visible move/resize double-jumps."
  (when (cfwm--live-frame-p frame)
    (let* ((frame-resize-pixelwise t)
           (x (nth 0 rect))
           (y (nth 1 rect))
           (w (nth 2 rect))
           (h (nth 3 rect))
           (extra-w (max 0 (- (frame-pixel-width frame) (frame-text-width frame))))
           (extra-h (max 0 (- (frame-pixel-height frame) (frame-text-height frame))))
           (tw (max 1 (- w extra-w)))
           (th (max 1 (- h extra-h))))
      (unless (and (equal (frame-position frame) (cons x y))
                   (= (frame-pixel-width frame) w)
                   (= (frame-pixel-height frame) h))
        (modify-frame-parameters
         frame
         (list (cons 'left x)
               (cons 'top y)
               (cons 'width (cons 'text-pixels tw))
               (cons 'height (cons 'text-pixels th))))
        ;; second pass if first-time chrome metrics shifted after resizing
        (unless (and (equal (frame-position frame) (cons x y))
                     (= (frame-pixel-width frame) w)
                     (= (frame-pixel-height frame) h))
          (let ((ew (max 0 (- (frame-pixel-width frame) (frame-text-width frame))))
                (eh (max 0 (- (frame-pixel-height frame) (frame-text-height frame)))))
            (set-frame-position frame x y)
            (set-frame-size frame (max 1 (- w ew)) (max 1 (- h eh)) t)))))))

(defun childframe-wm-surface-open (window controller)
  "Create the frame for WINDOW of CONTROLLER and return it.
In `tile' and `tree' layouts the frame starts hidden so `childframe-wm-retile'
places it at its final cell before it becomes visible, eliminating open/split
flashing and jumping."
  (unless (childframe-wm-surface-supported-p)
    (signal 'childframe-wm-error (list "this display cannot show child frames")))
  (childframe-wm-input-enable)
  (let* ((frame-resize-pixelwise t)
         (parent (or (cfwm--controller-parent controller) (selected-frame)))
         (rect (cfwm--window-rect window))
         (defer-show (memq (cfwm--controller-layout controller) '(tile tree)))
         (params `((parent-frame . ,parent)
                   (undecorated . t)
                   (visibility . ,(not defer-show))
                   (left . ,(nth 0 rect))
                   (top . ,(nth 1 rect))
                   (minibuffer . ,(or (cfwm-input-window parent) nil))
                   ;; one pixel of border is the pane's outline; macOS maps
                   ;; `internal-border-width' and `child-frame-border-width'
                   ;; onto the same edge, and setting either to 0 draws none
                   (internal-border-width . 1)
                   (left-fringe . ,(max 0 childframe-wm-pane-padding))
                   (right-fringe . ,(max 0 childframe-wm-pane-padding))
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
                   (cfwm-role . pane)
                   (title . ,(cfwm--window-title window))))
         (frame (make-frame (if (cfwm--window-keys window)
                                params
                              (cons '(no-accept-focus . t) params)))))
    (set-frame-parameter frame 'cfwm-window (cfwm--window-title window))
    (set-frame-parameter frame 'cfwm-window-id (cfwm--window-id window))
    (set-frame-parameter frame 'cfwm-controller controller)
    (cfwm-surface--remember controller)
    (let ((root (frame-root-window frame))
          (buf (cfwm--window-buffer window)))
      (set-window-buffer root buf)
      (set-window-dedicated-p root (cfwm--window-dedicated window))
      (set-window-parameter root 'mode-line-format 'none)
      (set-window-parameter root 'tab-line-format cfwm-surface--tab-line-spec)
      (set-frame-parameter frame 'cfwm-pane-buffer buf)
      (set-frame-parameter frame 'cfwm-pane-buffer-name (and (buffer-live-p buf) (buffer-name buf)))
      (set-frame-parameter frame 'cfwm-pane-modified
                           (and (buffer-live-p buf) (buffer-file-name buf) (buffer-modified-p buf)))
      (let ((pad (max 0 childframe-wm-pane-padding)))
        (set-window-fringes root pad pad nil)))
    (cfwm-surface--restyle frame)
    (cfwm-surface--apply-rect frame rect)
    (cfwm--pane-buffer-setup (window-buffer (frame-root-window frame))
                             controller (cfwm--window-id window))
    (unless defer-show
      (if (cfwm--window-keys window)
          (select-frame-set-input-focus frame)
        (select-frame frame)))
    (cfwm-surface--title-bar frame)
    (cfwm-surface--start-tracking)
    frame))

(defun cfwm-surface--delete-frame-overlay (frame)
  "Clear cached title strip state on FRAME."
  (when (cfwm--live-frame-p frame)
    (set-frame-parameter frame 'cfwm-tab-line-str nil)))

(defun childframe-wm-surface-close (frame)
  "Delete FRAME when it is still live."
  (when (cfwm--live-frame-p frame)
    (cfwm-surface--delete-frame-overlay frame)
    (cfwm-surface--stop-tracking-if-idle)
    (when (cfwm--live-frame-p (frame-parent frame))
      (select-frame (frame-parent frame)))
    (delete-frame frame)))

(defun childframe-wm-surface-move (frame rect)
  "Move and size FRAME to RECT."
  (when (cfwm--live-frame-p frame)
    (set-frame-parameter frame 'cfwm-syncing t)
    (unwind-protect
        (cfwm-surface--apply-rect frame rect)
      (set-frame-parameter frame 'cfwm-syncing nil))))

(defun childframe-wm-surface-resize (frame rect)
  "Resize FRAME to RECT."
  (childframe-wm-surface-move frame rect))

(defun childframe-wm-surface-hide (frame)
  "Take FRAME off the display without deleting it."
  (when (cfwm--live-frame-p frame)
    (make-frame-invisible frame)))

(defun childframe-wm-surface-show (frame)
  "Put a hidden FRAME back on the display at the rect its record holds.
A hidden child frame loses its geometry, so the record is the truth here."
  (when (cfwm--live-frame-p frame)
    (let* ((frame-resize-pixelwise t)
           (controller (frame-parameter frame 'cfwm-controller))
           (id (frame-parameter frame 'cfwm-window-id))
           (window (and controller id (cfwm--window-record controller id)))
           (rect (and window (cfwm--window-rect window))))
      (when rect
        (childframe-wm-surface-move frame rect))
      (make-frame-visible frame)
      (when (and rect (not (equal (cfwm-surface--frame-rect frame) rect)))
        (childframe-wm-surface-move frame rect))
      (raise-frame frame))))

(defun childframe-wm-surface-raise (frame)
  "Raise FRAME above its siblings and give it the keyboard when it accepts it."
  (when (cfwm--live-frame-p frame)
    (raise-frame frame)
    (unless (frame-parameter frame 'no-accept-focus)
      (select-frame-set-input-focus frame))))

(defun cfwm-surface--focused-p (frame)
  "Return non-nil when FRAME is the window the user is working in.
A child frame on macOS is rarely the key window: the parent window keeps that
role, so `frame-focus-state' answers nil on the child even while every
keystroke lands in it, and the title row would flicker between the active and
the idle palette as focus events come and go.  Being the selected frame is the
stable answer; a click-through window never becomes selected, which is what it
should report."
  (and (cfwm--live-frame-p frame)
       (eq (selected-frame) frame)
       t))

(defvar-local cfwm-surface--controller nil
  "The controller that owns the pane showing this buffer, if any.
A focused command runs in a pane's buffer, and the selected frame may still be
the parent frame at that moment, so the buffer is the reliable place to learn
which controller the command belongs to.")

(defvar-local cfwm-surface--pane-id nil
  "The pane of `cfwm-surface--controller' that shows this buffer.")

(defun cfwm-surface--buffer-owner (buffer)
  "Return `(CONTROLLER . ID)' for a live pane owning BUFFER, or nil."
  (cl-loop for controller in cfwm--controllers
           when (cfwm--controller-p controller)
           thereis
           (cl-loop for window in (cfwm--controller-window-list controller)
                    when (or (eq (cfwm--window-buffer window) buffer)
                             (cl-some (lambda (tab)
                                        (eq (cfwm--tab-buffer tab) buffer))
                                      (cfwm--window-tabs window)))
                    return (cons controller (cfwm--window-id window)))))

(defun cfwm-surface--buffer-owned-p (buffer)
  "Return non-nil when any live pane record in any controller references BUFFER."
  (and (cfwm-surface--buffer-owner buffer) t))

(defun cfwm-surface--release-buffer (buffer)
  "Clean up pane-local state on BUFFER, or rebind it to a surviving owner pane."
  (when (buffer-live-p buffer)
    (let ((owner (cfwm-surface--buffer-owner buffer)))
      (with-current-buffer buffer
        (if owner
            (setq cfwm-surface--controller (car owner)
                  cfwm-surface--pane-id (cdr owner))
          (when cfwm-surface--pane-mode
            (cfwm-surface--pane-mode -1))
          (setq cfwm-surface--controller nil
                cfwm-surface--pane-id nil))))))

(defun cfwm-surface--show-title (frame root title style focus)
  "Paint TITLE/tabs into ROOT's native `tab-line' chrome on FRAME.
Because the strip lives in the window's `tab-line' parameter instead of a
buffer overlay, it never inherits buffer heading faces or `text-scale-mode',
never touches buffer text, and costs zero work during scrolling."
  (let* ((record (cfwm--window-record (frame-parameter frame 'cfwm-controller)
                                      (frame-parameter frame 'cfwm-window-id)))
         (text (cond ((and record (eq style 'tty)) nil)
                     (record (cfwm-title-string record (window-total-width root)
                                                focus frame))
                     ((eq style 'tty) nil)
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
        (when changed
          (set-frame-parameter frame 'cfwm-tab-line-str escaped))
        (when need-param
          (set-window-parameter root 'tab-line-format cfwm-surface--tab-line-spec))
        (when (or changed need-param)
          (force-mode-line-update))))))

(defun cfwm-surface--sync-tab-buffer (controller id buffer &optional renamed)
  "Make the active tab of pane ID show BUFFER.
`C-x b' and `C-x C-f' mean \"show another file in this pane\", not \"open another
pane\", so the tab's buffer and name follow the window; without this the row and
the dock would keep naming the buffer the pane no longer displays.  When RENAMED
is non-nil, update the title after `rename-buffer' or `write-file'."
  (when (and controller id buffer (buffer-live-p buffer)
             (not (minibufferp buffer)))
    (let* ((window (cfwm--window-record controller id))
           (tab (and window (cfwm--window-active window))))
      (when (and tab (or renamed (not (eq (cfwm--tab-buffer tab) buffer))))
        (setf (cfwm--tab-buffer tab) buffer
              (cfwm--tab-title tab) (buffer-name buffer)
              (cfwm--window-title window) (buffer-name buffer))
        (cfwm--refresh-dock)
        (when (eq (cfwm--window-frame window) (selected-frame))
          (cfwm--announce-focus controller))))))

(defun cfwm-surface--adopt-buffer (frame)
  "Make the buffer FRAME shows behave like a pane: keys, grip and edges.
A pane can switch tabs or be pointed at another buffer; without this a second
tab would show the row but answer no pane key."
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
            (cur-name (buffer-name buffer))
            (cur-mod (and (buffer-file-name buffer) (buffer-modified-p buffer))))
        (set-frame-parameter frame 'cfwm-pane-modified cur-mod)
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
                       (eq cfwm-surface--pane-id id)
                       (eq cfwm-surface--controller controller)))
          (cfwm--pane-buffer-setup buffer controller id))))))

(defvar cfwm-surface--drawing nil
  "Non-nil while a row is being drawn.
Drawing a row can change what a window shows, which announces itself as another
reason to draw a row.  Without this a repaint could ask for itself and Emacs
would sit at full CPU instead of showing anything.")

(defun cfwm-surface--title-bar (&optional frame)
  "Rebuild FRAME's `tab-line' title strip from its tabs and width.
A timer may fire after the frame is gone, so a dead frame and a dead root window
are skipped instead of reaching the window functions."
  (unless cfwm-surface--drawing
    (let* ((frame (or frame (selected-frame)))
           (root (cfwm--live-window frame))
           (cfwm-surface--drawing t))
      (when (and (cfwm--live-frame-p frame) (window-live-p root))
        (cfwm-surface--adopt-buffer frame)
        (let* ((title (or (frame-parameter frame 'cfwm-window)
                          cfwm--default-title))
               (style (cfwm-title-system childframe-wm-title-style))
               (focus (cfwm-surface--focused-p frame)))
          (set-frame-parameter frame 'cfwm-drawn-focus focus)
          (cfwm-surface--show-title frame root title style focus))))))

(defun cfwm-surface--mat-repaint (parent)
  "Repaint the mat of PARENT from its current palette."
  (let ((frame (cdr (assq parent cfwm-surface--mats))))
    (when (cfwm--live-frame-p frame)
      (let ((colour (cfwm-surface--mat-colour parent)))
        (set-frame-parameter frame 'background-color colour)
        (set-face-background 'default colour frame)))))

(defun cfwm-surface--theme-changed (&rest _)
  "Repaint every pane, mat, input popup and drag accent after a theme change.
A palette is derived from the parent frame's faces, so a new theme makes every
stored one stale; without this the surfaces keep the previous theme's colours."
  (clrhash cfwm-surface--palettes)
  (cfwm-drag--clear-cache)
  (dolist (frame (cfwm-surface--frames))
    (let ((parent (frame-parent frame)))
      (cfwm-surface--restyle frame)
      (cfwm-surface--title-bar frame)
      (when parent (cfwm-surface--mat-repaint parent))))
  (dolist (pair cfwm-surface--mats)
    (cfwm-surface--mat-repaint (car pair)))
  (cfwm-input--restyle)
  (when (fboundp 'cfwm-dock--restyle)
    (cfwm-dock--restyle)))

(defun cfwm-surface--frames ()
  "Return the live windows of every controller on this display."
  (seq-filter (lambda (frame)
                (and (cfwm--live-frame-p frame)
                     (frame-parameter frame 'cfwm-window)))
              (frame-list)))

(defvar cfwm-surface--title-timer nil
  "One-shot idle timer that repaints the title rows, or nil.")

(defvar cfwm-surface--snap-timer nil
  "One-shot idle timer that puts tiled windows back where the layout wants them.")

(defun cfwm-surface--native-resize (controller id old cur)
  "Apply a native window-system border drag from OLD rect to CUR rect.
On macOS NS, grabbing the outer 1-3px border of a child frame invokes native
AppKit resizing without sending `down-mouse-1' to Emacs.  Only acts when the
pointer is actually near the moved edge so spurious system/font jitter never
mutates the layout."
  (let* ((ox (nth 0 old)) (oy (nth 1 old))
         (ow (nth 2 old)) (oh (nth 3 old))
         (oright (+ ox ow)) (obottom (+ oy oh))
         (cx (nth 0 cur)) (cy (nth 1 cur))
         (cw (nth 2 cur)) (ch (nth 3 cur))
         (cright (+ cx cw)) (cbottom (+ cy ch))
         (pt (cfwm-drag--pointer-point (mouse-pixel-position)))
         (px (car-safe pt))
         (py (cdr-safe pt))
         (sides nil)
         (tx cx)
         (ty cy))
    (when (and px (>= (abs (- cw ow)) 4))
      (let* ((left-d (abs (- cx ox)))
             (right-d (abs (- cright oright)))
             (side (if (> left-d right-d) 'left 'right))
             (edge-x (if (eq side 'left) cx cright)))
        (when (<= (abs (- px edge-x)) 48)
          (setq sides (cons side sides) tx edge-x))))
    (when (and py (>= (abs (- ch oh)) 4))
      (let* ((top-d (abs (- cy oy)))
             (bot-d (abs (- cbottom obottom)))
             (side (if (> top-d bot-d) 'top 'bottom))
             (edge-y (if (eq side 'top) cy cbottom)))
        (when (<= (abs (- py edge-y)) 48)
          (setq sides (cons side sides) ty edge-y))))
    (when sides
      (cfwm--push-undo controller)
      (childframe-wm-resize-to controller id sides (cons tx ty)))))

(defun cfwm-surface--snap-tiled ()
  "Reconcile a tiled or tree pane whose frame geometry changed externally.
If the user resized a pane through the window system's native border handle,
move the matching layout seam to match; otherwise snap the pane back to its
layout cell."
  (setq cfwm-surface--snap-timer nil)
  (unless cfwm-drag--active
    (dolist (frame (cfwm-surface--frames))
      (let* ((controller (frame-parameter frame 'cfwm-controller))
             (id (frame-parameter frame 'cfwm-window-id))
             (window (and controller id (cfwm--window-record controller id)))
             (layout (and controller (cfwm--controller-layout controller))))
        (when (and window
                   (frame-visible-p frame)
                   (not (frame-parameter frame 'cfwm-syncing))
                   (memq layout '(tile tree)))
          (let ((cur (cfwm-surface--frame-rect frame))
                (old (cfwm--window-rect window)))
            (cond
             ((not (equal cur old))
              (cfwm-surface--native-resize controller id old cur)
              (unless (equal (cfwm-surface--frame-rect frame)
                             (cfwm--window-rect window))
                (childframe-wm-retile controller)))
             ((and (eq layout 'tile)
                   (let ((shape (cfwm--controller-tile-weights controller)))
                     (not (equal (plist-get shape :area)
                                 (cfwm--tile-area controller)))))
              (childframe-wm-retile controller)))))))))

(defun cfwm-surface--aux-frame-p (frame)
  "Return non-nil when FRAME is an internal helper frame (input/preview/mat)."
  (and (framep frame)
       (memq (frame-parameter frame 'cfwm-role) '(input preview mat))))

(defun cfwm-surface--schedule-snap (&optional frame &rest _)
  "Arrange one retile after the current geometry gesture settles."
  (unless (or (cfwm-surface--aux-frame-p frame)
              (timerp cfwm-surface--snap-timer))
    (setq cfwm-surface--snap-timer
          (run-with-idle-timer 0.08 nil #'cfwm-surface--snap-tiled))))

(add-hook 'move-frame-functions #'cfwm-surface--schedule-snap)
(add-hook 'window-size-change-functions #'cfwm-surface--schedule-snap)

(defvar cfwm-surface--parent-sizes (make-hash-table :test #'eq)
  "Size of each controller's parent frame at the last retile.
The size hook fires for every window, ours included, so retiling on each of
those would answer our own `set-frame-size' with another retile and make a drag
look like it keeps snapping back.")

(defun cfwm-surface--retile-controllers (&optional frame &rest _)
  "Re-run the layout of a controller whose parent frame changed size.
A controller whose parent frame is gone is skipped: the hook can run while a
frame is being torn down."
  (unless (and (framep frame) (frame-parent frame))
    (dolist (controller (delete-dups (mapcar (lambda (f)
                                               (frame-parameter f 'cfwm-controller))
                                             (cfwm-surface--frames))))
      (let ((parent (and controller (cfwm--controller-parent controller))))
        (when (and controller
                   (cfwm--live-frame-p parent)
                   (hash-table-p (cfwm--controller-windows controller)))
          (let ((size (cons (frame-pixel-width parent)
                            (frame-pixel-height parent))))
            (unless (equal size (gethash controller cfwm-surface--parent-sizes))
              (puthash controller size cfwm-surface--parent-sizes)
              (childframe-wm-retile controller))))))))

(add-hook 'window-size-change-functions #'cfwm-surface--retile-controllers)

(defun cfwm-surface--after-size-change (&optional frame &rest _)
  "Repaint every title row once the new width has settled.
The hook runs before the window tree takes the new size, so reading the width
here would centre the row for the old one; the idle timer reads the settled
width instead."
  (unless (or (cfwm-surface--aux-frame-p frame)
              (timerp cfwm-surface--title-timer))
    (setq cfwm-surface--title-timer
          (run-with-idle-timer 0.05 nil #'cfwm-surface--refresh-titles))))

(defun cfwm-surface--refresh-titles ()
  "Repaint every floating title row at the current width."
  (setq cfwm-surface--title-timer nil)
  (dolist (frame (cfwm-surface--frames))
    (cfwm-surface--title-bar frame)))

(add-hook 'window-size-change-functions #'cfwm-surface--after-size-change)
(add-hook 'delete-frame-functions
          (lambda (&rest _) (cfwm-surface--prune)))
(add-function :after after-focus-change-function #'cfwm-surface--after-focus-change)

;;;; Geometry the user changed by hand

(defun cfwm-surface--frame-rect (frame)
  "Return FRAME's current rectangle as (X Y W H)."
  (list (car (frame-position frame))
        (cdr (frame-position frame))
        (frame-pixel-width frame)
        (frame-pixel-height frame)))

(defun cfwm-surface--sync-geometry (&optional frame &rest _)
  "Write a frame the user moved or resized back into its record.
Dragging the title bar and the resize border changes the frame directly, so the
model has to read it back or the next geometry command would use a stale rect."
  (unless (cfwm-surface--aux-frame-p frame)
    (dolist (pane-frame (cfwm-surface--frames))
      (let ((controller (frame-parameter pane-frame 'cfwm-controller))
            (id (frame-parameter pane-frame 'cfwm-window-id)))
        (when (and controller id
                   (frame-visible-p pane-frame)
                   ;; The layout owns the geometry while tiling: a drag must not
                   ;; rewrite the record, or the next retile would start from the
                   ;; dragged rectangle.
                   (eq (cfwm--controller-layout controller) 'floating)
                   (not (frame-parameter pane-frame 'cfwm-syncing)))
          (let* ((window (cfwm--window-record controller id))
                 (rect (cfwm-surface--frame-rect pane-frame)))
            (when (and window
                       (not (equal rect (cfwm--window-rect window))))
              (setf (cfwm--window-saved window) nil
                    (cfwm--window-rect window) rect))))))))

(add-hook 'move-frame-functions #'cfwm-surface--sync-geometry)
(add-hook 'window-size-change-functions #'cfwm-surface--sync-geometry)

;;;; Dismiss when the window loses the keyboard

(defun cfwm-surface--focus-lost (&rest _)
  "Close the windows whose DISMISS policy is `t' once they lose the focus."
  (dolist (frame (cfwm-surface--frames))
    (let ((controller (frame-parameter frame 'cfwm-controller))
          (id (frame-parameter frame 'cfwm-window-id)))
      (when (and controller id
                 (not (cfwm-surface--focused-p frame))
                 (frame-parameter frame 'cfwm-drawn-focus))
        (let ((window (cfwm--window-record controller id)))
          (when (and window (eq (cfwm--window-dismiss window) t))
            (childframe-wm-close controller id)))))))

(add-function :after after-focus-change-function #'cfwm-surface--focus-lost)

(defun cfwm-surface--after-focus-change (&rest _)
  "Repaint a title row whose active state changed.
The comparison uses the same predicate the row was painted from; asking
`frame-focus-state' here would disagree with it on a child frame, and the row
would be rebuilt on every focus event, which reads as a flicker."
  (dolist (frame (cfwm-surface--frames))
    (unless (eq (frame-parameter frame 'cfwm-drawn-focus)
                (cfwm-surface--focused-p frame))
      (cfwm-surface--title-bar frame))))

;;;; Selected frame tracking

(defvar cfwm-surface--controllers nil
  "Controllers this presenter has drawn windows for.
A dead frame is gone from `frame-list', so the controller has to be remembered
when its first window opens to notice later that one of its frames vanished.")

(defun cfwm-surface--pane-keys-active-p ()
  "Return non-nil when remapped pane commands should answer on this frame.
Inside a GUI session, only a child-frame pane answers pane remaps, so a buffer
shared with the parent frame keeps its ordinary Emacs window commands there.
Under a `null' presenter there are no child frames, so the buffer's minor mode
answers directly."
  (or (and (frame-parameter (selected-frame) 'cfwm-window-id) t)
      (and (bound-and-true-p cfwm-surface--controller)
           (cfwm--controller-p cfwm-surface--controller)
           (not (eq (cfwm--controller-presenter cfwm-surface--controller) 'frames)))))

(defun cfwm-surface--pane-key-filter (cmd)
  "Return CMD only when the selected frame should answer pane commands."
  (when (cfwm-surface--pane-keys-active-p) cmd))

(defun cfwm-surface--popup-key-filter (cmd)
  "Return CMD only when the focused pane is a transient `display-buffer' popup."
  (let* ((frame (selected-frame))
         (ctrl (or (frame-parameter frame 'cfwm-controller)
                   (and (bound-and-true-p cfwm-surface--controller)
                        (cfwm--controller-p cfwm-surface--controller)
                        (not (eq (cfwm--controller-presenter cfwm-surface--controller) 'frames))
                        cfwm-surface--controller)))
         (id (or (frame-parameter frame 'cfwm-window-id)
                 (and ctrl (bound-and-true-p cfwm-surface--pane-id))))
         (win (and ctrl id (cfwm--window-record ctrl id))))
    (when (and win (cfwm--window-popup win))
      cmd)))

(defun cfwm-surface--remap-item (cmd)
  "Return a frame-aware menu-item binding for remapped pane command CMD."
  `(menu-item "" ,cmd :filter cfwm-surface--pane-key-filter))

(defun cfwm-surface--tab-previous-cmd ()
  "Move to the previous tab of the focused pane."
  (interactive)
  (childframe-wm-tab-next-focused -1))

(defvar cfwm-surface--pane-map
  (let ((map (make-sparse-keymap)))
    ;; remap, not rebind: the keys keep their own prefix maps, and each entry is
    ;; filtered by the selected frame so a buffer also shown in the main frame
    ;; never hijacks main-frame window commands.
    (define-key map [remap split-window-below]
                (cfwm-surface--remap-item #'childframe-wm-split-below))
    (define-key map [remap split-window-right]
                (cfwm-surface--remap-item #'childframe-wm-split-right))
    (define-key map [remap delete-window]
                (cfwm-surface--remap-item #'childframe-wm-close-focused))
    (define-key map [remap delete-other-windows]
                (cfwm-surface--remap-item #'childframe-wm-toggle-maximize-focused))
    (define-key map [remap other-window]
                (cfwm-surface--remap-item #'childframe-wm-cycle))
    (define-key map [remap other-frame]
                (cfwm-surface--remap-item #'childframe-wm-home))
    (define-key map [remap windmove-left]
                (cfwm-surface--remap-item #'childframe-wm-focus-left))
    (define-key map [remap windmove-right]
                (cfwm-surface--remap-item #'childframe-wm-focus-right))
    (define-key map [remap windmove-up]
                (cfwm-surface--remap-item #'childframe-wm-focus-up))
    (define-key map [remap windmove-down]
                (cfwm-surface--remap-item #'childframe-wm-focus-down))
    ;; the tab commands a user already knows answer with the pane's own strip.
    (define-key map [remap tab-new]
                (cfwm-surface--remap-item #'childframe-wm-tab-new))
    (define-key map [remap tab-close]
                (cfwm-surface--remap-item #'childframe-wm-tab-close-focused))
    (define-key map [remap tab-next]
                (cfwm-surface--remap-item #'childframe-wm-tab-next-focused))
    (define-key map [remap tab-previous]
                (cfwm-surface--remap-item #'cfwm-surface--tab-previous-cmd))
    (define-key map [remap tab-bar-new-tab]
                (cfwm-surface--remap-item #'childframe-wm-tab-new))
    (define-key map [remap tab-bar-close-tab]
                (cfwm-surface--remap-item #'childframe-wm-tab-close-focused))
    (define-key map [remap tab-close-other]
                (cfwm-surface--remap-item #'childframe-wm-tab-close-others-focused))
    (define-key map [remap tab-close-others]
                (cfwm-surface--remap-item #'childframe-wm-tab-close-others-focused))
    (define-key map [remap tab-bar-close-other-tabs]
                (cfwm-surface--remap-item #'childframe-wm-tab-close-others-focused))
    (define-key map [remap quit-window]
                `(menu-item "" ,#'childframe-wm-quit-popup-window
                            :filter cfwm-surface--popup-key-filter))
    ;; Chrome and border mouse bindings only — the buffer body receives 100%
    ;; native Emacs mouse events without interception.
    (define-key map [tab-line down-mouse-1] #'cfwm-drag--press)
    (define-key map [tab-line down-mouse-2] #'cfwm-drag--press)
    (define-key map [tab-line mouse-1] #'cfwm-drag--tab-line-up)
    (define-key map [tab-line mouse-2] #'cfwm-drag--mouse-2-up)
    (define-key map [left-fringe down-mouse-1] #'cfwm-drag--press)
    (define-key map [right-fringe down-mouse-1] #'cfwm-drag--press)
    (define-key map [left-margin down-mouse-1] #'cfwm-drag--press)
    (define-key map [right-margin down-mouse-1] #'cfwm-drag--press)
    (define-key map [left-edge down-mouse-1] #'cfwm-drag--press)
    (define-key map [right-edge down-mouse-1] #'cfwm-drag--press)
    (define-key map [top-edge down-mouse-1] #'cfwm-drag--press)
    (define-key map [bottom-edge down-mouse-1] #'cfwm-drag--press)
    (define-key map [top-left-corner down-mouse-1] #'cfwm-drag--press)
    (define-key map [top-right-corner down-mouse-1] #'cfwm-drag--press)
    (define-key map [bottom-left-corner down-mouse-1] #'cfwm-drag--press)
    (define-key map [bottom-right-corner down-mouse-1] #'cfwm-drag--press)
    map)
  "Key map that answers window commands with pane commands inside a pane.")

(define-minor-mode cfwm-surface--pane-mode
  "Answer Emacs's window commands with the layout's own operations.
Every pane is a frame holding one window, so a window split inside it would let
the split change the pane's own size.  The commands keep their keys and change
their meaning; scrolling runs natively with zero hooks."
  :lighter nil
  :keymap cfwm-surface--pane-map
  (if cfwm-surface--pane-mode
      (add-hook 'post-command-hook #'cfwm-surface--retire-if-stale nil t)
    (remove-hook 'post-command-hook #'cfwm-surface--retire-if-stale t)))

(defun cfwm-surface--retire-if-stale ()
  "Turn a pane off when the record that described its frame is gone.
A reload builds a fresh controller while the frames of the old one are still on
the screen; such a buffer would keep answering pane keys that can no longer be
carried out.  Checks the selected frame's own record rather than buffer-local
state alone so closing one pane showing a shared buffer can never delete a
surviving pane that shows the same buffer."
  (let* ((frame (selected-frame))
         (frame-ctrl (and (cfwm--live-frame-p frame)
                          (frame-parameter frame 'cfwm-controller)))
         (frame-id (and (cfwm--live-frame-p frame)
                        (frame-parameter frame 'cfwm-window-id))))
    (cond
     ((and frame-ctrl frame-id)
      (if (cfwm--window-record frame-ctrl frame-id)
          ;; Live pane frame: repair stale buffer-local pointers if another
          ;; pane sharing this buffer was just closed.
          (unless (and (eq cfwm-surface--controller frame-ctrl)
                       (eq cfwm-surface--pane-id frame-id))
            (setq cfwm-surface--controller frame-ctrl
                  cfwm-surface--pane-id frame-id))
        ;; Genuine orphan child frame from a previous reload: remove it.
        (cfwm-surface--release-buffer (current-buffer))
        (when (frame-parent frame)
          (cfwm-surface--delete-frame-overlay frame)
          (ignore-errors (delete-frame frame t)))))
     ((and (boundp 'cfwm-surface--controller)
           cfwm-surface--controller
           cfwm-surface--pane-id
           (not (cfwm--window-record cfwm-surface--controller
                                     cfwm-surface--pane-id)))
      ;; Non-pane frame (parent or batch): only retire/rebind buffer state.
      (cfwm-surface--release-buffer (current-buffer))))))

(defvar cfwm-surface--merging nil
  "Non-nil while `cfwm-surface--keep-single-window' is merging a split pane.")

(defun cfwm-surface--keep-single-window ()
  "Merge any extra window in a pane back into its only window.
A command that reaches `split-window' without going through the remapped one,
including one the user bound themselves or a popup display buffer, would leave a
window tree the layout cannot see and a title row per window."
  (unless cfwm-surface--merging
    (let ((cfwm-surface--merging t))
      (dolist (frame (cfwm-surface--frames))
        (when (and (cfwm--live-frame-p frame) (cdr (window-list frame)))
          ;; the frame's root window is a window tree, not a live one, so the
          ;; merge has to start from the selected window of that frame
          (with-selected-frame frame
            (let ((win (frame-selected-window frame)))
              (when (window-live-p win)
                (ignore-errors (delete-other-windows win))))))))))

(defun cfwm-surface--remember (controller)
  "Remember CONTROLLER as one this presenter draws."
  (cl-pushnew controller cfwm-surface--controllers))

(defun cfwm-surface--orphan-frames ()
  "Return frames this package made that no longer belong to anything.
Reloading the library builds a fresh controller while the previous session's
frames stay on the screen, a pane closed by a failed presenter call leaves its
frame behind, and the input popup and drag preview are reset with their
variables.  Such a frame sits above the panes and takes the clicks meant for
them, so it has to go.  Nothing inside it can close it: a pane answers with the
record its controller no longer has."
  (let* ((live (let (out)
                 ;; every record counts, not only the ones on the stack: a
                 ;; minimised pane is still a pane, and a pane being opened has
                 ;; its record before its id reaches the stack
                 (dolist (controller cfwm--controllers)
                   (maphash (lambda (_id window)
                              (push (cfwm--window-frame window) out))
                            (cfwm--controller-windows controller)))
                 out))
         (popup (and (boundp 'cfwm-input--popup) cfwm-input--popup))
         (preview (and (boundp 'cfwm-drag--preview) cfwm-drag--preview))
         (out nil))
    (dolist (frame (frame-list))
      (pcase (frame-parameter frame 'cfwm-role)
        ('pane
         ;; a pane whose controller has no record of it is exactly the frame a
         ;; reload leaves behind: nothing can close it from inside, and its id
         ;; will never come back.  A frame still being built has neither name
         ;; yet, so it is not a candidate: the sweep runs from a hook that
         ;; `make-frame' itself can trigger.
         (when (and (frame-parameter frame 'cfwm-controller)
                    (frame-parameter frame 'cfwm-window-id)
                    (not (memq frame live)))
           (push frame out)))
        ('input (unless (eq frame popup) (push frame out)))
        ('preview (unless (eq frame preview) (push frame out)))))
    out))

(defun cfwm-surface--sweep ()
  "Delete the orphan frames `cfwm-surface--orphan-frames' finds."
  (dolist (frame (cfwm-surface--orphan-frames))
    (cfwm-surface--delete-frame-overlay frame)
    (ignore-errors (delete-frame frame t))))

(defun cfwm-surface--prune ()
  "Close windows whose frame was deleted behind the controller's back.
A display server, a window manager or a timer can take a child frame away; the
record would then point at a dead frame and the window would still sit in the
taskbar."
  (setq cfwm-surface--controllers
        (seq-filter (lambda (controller)
                      (and (cfwm--controller-p controller)
                           (cfwm--live-frame-p (cfwm--controller-parent controller))))
                    cfwm-surface--controllers))
  (dolist (controller cfwm-surface--controllers)
    (dolist (window (cfwm--controller-window-list controller))
      (let ((frame (cfwm--window-frame window)))
        (when (and (framep frame) (not (cfwm--live-frame-p frame)))
          (childframe-wm-close controller (cfwm--window-id window)))))))

(defun cfwm-surface--sync-rows ()
  "Repaint panes whose buffer changed, renamed, toggled modified, or lost mode.
Covers `C-x b', `switch-to-buffer', tab switches, `rename-buffer',
`save-buffer', `revert-buffer', and major mode resets."
  (dolist (frame (cfwm-surface--frames))
    (let* ((root (cfwm--live-window frame))
           (buffer (and (window-live-p root) (window-buffer root))))
      (when (and buffer (frame-parameter frame 'cfwm-window-id)
                 (or (not (eq buffer (frame-parameter frame 'cfwm-pane-buffer)))
                     (not (equal (buffer-name buffer)
                                 (frame-parameter frame 'cfwm-pane-buffer-name)))
                     (not (eq (and (buffer-file-name buffer)
                                   (buffer-modified-p buffer))
                              (frame-parameter frame 'cfwm-pane-modified)))
                     (not (buffer-local-value 'cfwm-surface--pane-mode buffer))))
        (cfwm-surface--title-bar frame)))))

(defun cfwm-surface--selection-changed ()
  "Keep controller focus order, title rows and the dock in sync with selection.
Moving between frames of one application does not always reach
`after-focus-change-function', so the command loop is the reliable place to
notice that the keyboard moved."
  (cfwm-surface--sync-rows)
  (let ((selected (selected-frame))
        (previous cfwm-surface--painted-selection))
    (unless (eq selected previous)
      (cfwm-surface--sweep)
      (setq cfwm-surface--painted-selection selected)
      (if (null (cfwm-surface--frames))
          (cfwm-surface--stop-tracking)
        ;; dim the previously selected pane's grip
        (when (and (cfwm--live-frame-p previous)
                   (frame-parameter previous 'cfwm-window-id))
          (cfwm-surface--title-bar previous))
        (when (frame-parameter selected 'cfwm-window-id)
          (let ((controller (frame-parameter selected 'cfwm-controller))
                (id (frame-parameter selected 'cfwm-window-id)))
            ;; a pane whose record is gone, after a reload or a failed presenter
            ;; call, has nothing left to draw and nothing that can close it, so
            ;; it is closed here rather than left covering the frame it sits on
            (if (and controller id (cfwm--window-record controller id))
                (progn
                  (cfwm--sync-selected-pane controller id)
                  (cfwm-surface--title-bar selected))
              (cfwm-surface--delete-frame-overlay selected)
              (ignore-errors (delete-frame selected t))
              (setq cfwm-surface--painted-selection nil))))
        (cfwm--refresh-dock)))))

(defun cfwm-surface--buffer-changed (&optional frame-or-window)
  "Repaint the pane whose buffer changed, so its row follows the new buffer.
`C-x b' and `C-x C-f' swap what a pane shows; this runs as the window changes,
before any later repaint would notice, so the row, the record of the tab and the
dock all move together."
  (let ((frame (cond ((framep frame-or-window) frame-or-window)
                     ((windowp frame-or-window) (window-frame frame-or-window))
                     ((framep (selected-frame)) (selected-frame)))))
    (when (and (framep frame) (cfwm--live-frame-p frame)
               (frame-parameter frame 'cfwm-window-id))
      ;; the hook runs while the window is still being changed, so the repaint
      ;; is queued: reading the buffer here would name the one being replaced
      (run-at-time 0 nil (lambda (frame)
                           (when (cfwm--live-frame-p frame)
                             (cfwm-surface--title-bar frame)))
                   frame))))

(defun cfwm-surface--start-tracking ()
  "Watch the selected frame while any window is open."
  (add-hook 'post-command-hook #'cfwm-surface--selection-changed)
  (add-hook 'window-configuration-change-hook #'cfwm-surface--keep-single-window)
  ;; a pane that is pointed at another buffer needs its row, its keys and its
  ;; edge handles there, and the window tells us the moment it happens
  (add-hook 'window-buffer-change-functions #'cfwm-surface--buffer-changed)
  ;; a palette comes from the frame's faces, so a new theme makes every stored
  ;; one stale and every pane has to be repainted
  (add-hook 'enable-theme-functions #'cfwm-surface--theme-changed)
  (add-hook 'disable-theme-functions #'cfwm-surface--theme-changed))

(defun cfwm-surface--stop-tracking ()
  "Stop watching the selected frame."
  (remove-hook 'post-command-hook #'cfwm-surface--selection-changed)
  (remove-hook 'window-configuration-change-hook #'cfwm-surface--keep-single-window)
  (remove-hook 'window-buffer-change-functions #'cfwm-surface--buffer-changed)
  ;; Keep theme hooks live while the dock is enabled so theme changes still
  ;; restyle the dock and invalidate cached palettes.
  (unless (and (fboundp 'childframe-wm-dock-enabled-p)
               (childframe-wm-dock-enabled-p))
    (remove-hook 'enable-theme-functions #'cfwm-surface--theme-changed)
    (remove-hook 'disable-theme-functions #'cfwm-surface--theme-changed))
  (clrhash cfwm-surface--palettes)
  (setq cfwm-surface--painted-selection nil)
  (cfwm-input--cleanup))

(defun cfwm-surface--stop-tracking-if-idle ()
  "Stop tracking when the last window is going away."
  (unless (cdr (cfwm-surface--frames))
    (cfwm-surface--stop-tracking)))

(defface cfwm-title-punch
  '((t :inherit default))
  "Face of the grip at the left of a pane's title row.
It is set per pane from the palette, so a caller can restyle the grip without
touching the rest of the row."
  :group 'childframe-wm)

(defvar cfwm-surface--palettes (make-hash-table :test #'eq)
  "Palette of each live frame, so the title row and the dock read the same one.
The palette is derived from the top-level frame's theme, and a theme change has
to repaint every surface that used it, not only the body.")

(defun cfwm-surface--palette (&optional frame)
  "Return the palette that paints FRAME, keeping it until the theme changes.
A title row is rebuilt on every refresh, and deriving the palette each time
would recompute every colour for a value that only changes with the theme."
  (let ((source (or frame (selected-frame))))
    (while (and (framep source) (cfwm--live-frame-p source) (frame-parent source))
      (setq source (frame-parent source)))
    (or (gethash source cfwm-surface--palettes)
        (puthash source (childframe-wm-palette source) cfwm-surface--palettes))))

(defun cfwm-surface--restyle (frame)
  "Paint FRAME as a card in its parent frame's theme.
Every colour comes from one palette derived from the parent frame, and the
`tab-line' face is pinned to the parent's default font family and height so the
title strip stays uniform regardless of headings, `text-scale-mode' or theme."
  (let* ((frame-resize-pixelwise t)
         (parent (or (frame-parent frame) frame))
         (palette (cfwm-surface--palette frame))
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
                        :weight 'normal
                        :slant 'normal
                        :background bar
                        :foreground ink
                        :box nil
                        :underline nil
                        :overline nil)
    (set-face-attribute 'cfwm-title-punch frame
                        :inherit 'tab-line
                        :foreground (plist-get palette :ink-muted)
                        :background bar)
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

(provide 'childframe-wm-surface)
;;; childframe-wm-surface.el ends here
