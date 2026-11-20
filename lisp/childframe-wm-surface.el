;;; childframe-wm-surface.el --- Draw a window as a child frame -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the `frames' presenter.  One child frame per window, its title bar
;; on the header line through the window parameter `header-line-format', so the
;; buffer keeps its own mode line and header line untouched.
;;
;; Colours come from the frame's theme: the window surface is lifted from the
;; frame background, the title row a little more, and the border more again.  A
;; dark theme lifts toward white, a light theme toward black.

;;; Code:

(require 'cl-lib)
(require 'color)
(require 'childframe-wm-record)
(require 'childframe-wm-title)
(require 'childframe-wm-minibuffer)
(require 'childframe-wm-drag)

(defvar cfwm--controllers)
(declare-function cfwm--pane-padding "childframe-wm" ())
(declare-function cfwm--pane-buffer-setup "childframe-wm" (buffer controller id))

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
(declare-function childframe-wm-retile "childframe-wm" (controller))
(declare-function cfwm--controller-tile-weights "childframe-wm" (controller))
(declare-function cfwm--tile-area "childframe-wm" (controller))
(declare-function cfwm--controller-windows "childframe-wm" (controller))
(declare-function cfwm--controller-parent "childframe-wm" (controller))
(declare-function cfwm--controller-p "childframe-wm" (object))
(declare-function cfwm--controller-window-list "childframe-wm" (controller))
(declare-function cfwm--window-id "childframe-wm-record" (window))
(declare-function childframe-wm-minimize "childframe-wm" (controller id))
(declare-function childframe-wm-toggle-maximize "childframe-wm" (controller id))

(defvar cfwm-surface--painted-selection nil
  "Frame the title rows were last painted for.")

(declare-function childframe-wm-palette "childframe-wm-theme" (&optional frame))

(defvar childframe-wm-title-style 'auto
  "Which title-bar layout to draw: `auto' derives it from the window system.
`ns' puts round controls on the left with a centred title; `w32' puts caption
buttons on the right with a left-aligned title.  Nil draws no title bar.")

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
                              (cons 'internal-border-width 0)
                              (cons 'background-color (cfwm-surface--mat-colour parent)))))
      (let ((buffer (get-buffer-create " *cfwm-mat*")))
        (with-current-buffer buffer
          (setq-local mode-line-format nil)
          (setq-local header-line-format nil)
          (setq-local cursor-type nil)
          (setq-local truncate-lines t))
        (set-window-buffer (frame-root-window frame) buffer)
        (set-window-dedicated-p (frame-root-window frame) t))
      (setq cfwm-surface--mats
            (cons (cons parent frame) (assq-delete-all parent cfwm-surface--mats)))
      ;; the panes were created before their desk, so put them back on top
      (dolist (pane (cfwm-surface--frames))
        (when (and (cfwm--live-frame-p pane) (eq (frame-parent pane) parent))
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

(defun childframe-wm-surface-open (window controller)
  "Create the frame for WINDOW of CONTROLLER and return it."
  (unless (childframe-wm-surface-supported-p)
    (signal 'childframe-wm-error (list "this display cannot show child frames")))
  (childframe-wm-input-enable)
  (let* ((parent (or (cfwm--controller-parent controller) (selected-frame)))
         (rect (cfwm--window-rect window))
         (params `((parent-frame . ,parent)
                   (undecorated . t)
                   (left . ,(nth 0 rect))
                   (top . ,(nth 1 rect))
                   (minibuffer . ,(or (cfwm-input-window parent) nil))
                   ;; one pixel of border is the pane's outline; macOS maps
                   ;; `internal-border-width' and `child-frame-border-width'
                   ;; onto the same edge, and setting either to 0 draws none
                   (internal-border-width . 1)
                   (tab-bar-lines . 0)
                   (tool-bar-lines . 0)
                   (menu-bar-lines . 0)
                   (vertical-scroll-bars . nil)
                   (horizontal-scroll-bars . nil)
                   (drag-with-header-line . nil)
                   (top-visible . 24)
                   (bottom-visible . 24)
                   (keep-ratio . t)
                   (cfwm-role . pane)
                   (title . ,(cfwm--window-title window))))
         (frame (make-frame (if (cfwm--window-keys window)
                                params
                              (cons '(no-accept-focus . t) params)))))
    ;; width and height are pixel values, so they must not go through the
    ;; character-based frame parameters.
    ;; `set-frame-size' with PIXELWISE asks for the text area, while the frame
    ;; reports its size including the internal border on both sides; without
    ;; this the pane spills over its rect by two pixels and covers the mode line
    (let ((border (* 2 (or (frame-parameter frame 'internal-border-width) 0))))
      (set-frame-size frame (max 1 (- (nth 2 rect) border))
                      (max 1 (- (nth 3 rect) border)) t))
    (set-frame-parameter frame 'cfwm-window (cfwm--window-title window))
    (set-frame-parameter frame 'cfwm-window-id (cfwm--window-id window))
    (set-frame-parameter frame 'cfwm-controller controller)
    (cfwm-surface--remember controller)
    (cfwm-surface--restyle frame)
    (let ((root (frame-root-window frame)))
      (set-window-buffer root (plist-get (cfwm--window-host window) :buffer))
      (set-window-dedicated-p root (cfwm--window-dedicated window)))
    ;; a pane is a frame showing a buffer, whatever that buffer holds: ETAF
    ;; mounts itself in one, and the grip, the tab strip and the pane keys work
    ;; there exactly as they do over plain text
    (with-current-buffer (window-buffer (frame-root-window frame))
      (let ((buffer (window-buffer (frame-root-window frame))))
        (cfwm-surface--hide-mode-line buffer)
        (setq cfwm-surface--controller (frame-parameter frame 'cfwm-controller)
              cfwm-surface--pane-id (frame-parameter frame 'cfwm-window-id))
        (cfwm-drag-bind-pane buffer)
        (cfwm-surface--pane-mode 1)))
    ;; Focus first: the title row paints its controls from the focus state.
    ;; `select-frame' alone leaves the window system's keyboard where it was,
    ;; so the next keystroke would still reach the frame underneath.
    (if (cfwm--window-keys window)
        (select-frame-set-input-focus frame)
      (select-frame frame))
    (cfwm-surface--title-bar frame)
    (cfwm-surface--start-tracking)
    frame))

(defun childframe-wm-surface-close (frame)
  "Delete FRAME when it is still live."
  (when (cfwm--live-frame-p frame)
    (cfwm-surface--stop-tracking-if-idle)
    (when (frame-parent frame)
      (select-frame (frame-parent frame)))
    (delete-frame frame)))

(defun childframe-wm-surface-move (frame rect)
  "Move FRAME to the position of RECT."
  (when (cfwm--live-frame-p frame)
    (set-frame-parameter frame 'cfwm-syncing t)
    (unwind-protect
        (progn
          (set-frame-position frame (nth 0 rect) (nth 1 rect))
          ;; `set-frame-size' with PIXELWISE asks for the text area, while the frame
    ;; reports its size including the internal border on both sides; without
    ;; this the pane spills over its rect by two pixels and covers the mode line
    (let ((border (* 2 (or (frame-parameter frame 'internal-border-width) 0))))
      (set-frame-size frame (max 1 (- (nth 2 rect) border))
                      (max 1 (- (nth 3 rect) border)) t)))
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
    (make-frame-visible frame)
    (let ((controller (frame-parameter frame 'cfwm-controller))
          (id (frame-parameter frame 'cfwm-window-id)))
      (let ((window (and controller id (cfwm--window-record controller id))))
        (when window
          (childframe-wm-surface-move frame (cfwm--window-rect window)))))
    (raise-frame frame)))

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

(defvar-local cfwm-surface--saved-mode-line nil
  "The buffer's own `mode-line-format', parked while a pane shows it.
`mode-line-format' answers to the buffer, not to a window parameter, so a pane
without a mode line has to take the value off the buffer and put it back when
the last pane showing it closes.")

(defun cfwm-surface--hide-mode-line (buffer)
  "Take BUFFER's mode line away while a pane shows it."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (unless cfwm-surface--saved-mode-line
        (setq cfwm-surface--saved-mode-line (cons t mode-line-format))
        (setq-local mode-line-format nil)))))

(defun cfwm-surface--show-mode-line (buffer)
  "Give BUFFER its mode line back when no pane shows it any more."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when (and cfwm-surface--saved-mode-line
                 (not (cl-some (lambda (frame)
                                 (eq (window-buffer (frame-root-window frame)) buffer))
                               (cfwm-surface--frames))))
        (setq-local mode-line-format (cdr cfwm-surface--saved-mode-line))
        (kill-local-variable 'cfwm-surface--saved-mode-line)))))

(defvar-local cfwm-surface--title-overlay nil
  "Overlay that draws the pane's title as its first row.")

(defun cfwm-surface--show-title (frame root title style focus)
  "Show TITLE on the first row of ROOT's buffer in FRAME.
The row is buffer content shown through an overlay rather than a header line:
a header line is the window system's, and on macOS a press there never reached
the drag command, while buffer text properties always do."
  (let* ((buffer (window-buffer root))
         ;; a frame can outlive the record that described it: a reload makes a
         ;; fresh controller while the frames of the old one are still on the
         ;; screen.  Such a frame has no tabs to draw, and asking for them would
         ;; signal on every command that repaints the row
         (record (cfwm--window-record (frame-parameter frame 'cfwm-controller)
                                      (frame-parameter frame 'cfwm-window-id)))
         ;; the drawn row carries its own newline so the last cell of the line
         ;; is part of the bar; the plain title fallback still needs one
         (text (cond ((and record (eq style 'tty)) (concat title "\n"))
                     (record (cfwm-title-string record (window-body-width root)
                                                focus frame))
                     ((eq style 'tty) (concat title "\n"))
                     (t nil))))
    (with-current-buffer buffer
      (if (null text)
          (when (overlayp cfwm-surface--title-overlay)
            (delete-overlay cfwm-surface--title-overlay)
            (setq cfwm-surface--title-overlay nil))
        ;; the row belongs on the first line the user can see, not on the
        ;; buffer's first line: a scrolled pane would otherwise lose its row and
        ;; look like a bare strip with no name and no handles
        (let ((start (cfwm-surface--title-position root)))
          (if (overlayp cfwm-surface--title-overlay)
              (move-overlay cfwm-surface--title-overlay start
                            (min (point-max) (1+ start))
                            buffer)
            (setq cfwm-surface--title-overlay
                  (make-overlay start (min (point-max) (1+ start)) buffer))))
        ;; the row is rebuilt whenever anything asks, and the selected frame
        ;; follows the pointer across panes, so the redraw is skipped unless the
        ;; text actually changed: a forced update per ask repaints the pane for
        ;; nothing and reads as a flicker under the pointer.
        ;; the comparison includes text properties: `equal' on strings compares
        ;; characters only, so a change of colour alone would be skipped
        (unless (equal-including-properties
                 text (overlay-get cfwm-surface--title-overlay 'before-string))
          (overlay-put cfwm-surface--title-overlay 'before-string text)
          (force-window-update root))))))

(defun cfwm-surface--title-position (window)
  "Return where WINDOW's tab row belongs: the first line it shows.
A pane is a window like any other, so a long buffer scrolls inside it; the row
has to travel with the scroll or the pane loses its name and its grip."
  (let* ((buffer (window-buffer window))
         (start (if (and (window-live-p window)
                         (eq (window-buffer window) buffer))
                    (window-start window)
                  (with-current-buffer buffer (point-min)))))
    (with-current-buffer buffer
      (max (point-min) (min start (point-max))))))

(defun cfwm-surface--pin-title (window start)
  "Keep the tab row of WINDOW on START, the line this scroll leaves on top.
The new start arrives as an argument because the window does not report it yet;
asking the window here is what let the row scroll out of sight."
  (when (and (window-live-p window)
             (frame-parameter (window-frame window) 'cfwm-window-id))
    (let ((buffer (window-buffer window)))
      (with-current-buffer buffer
        (when (overlayp cfwm-surface--title-overlay)
          (let ((at (max (point-min) (min start (point-max)))))
            (move-overlay cfwm-surface--title-overlay at
                          (min (point-max) (1+ at))
                          buffer)))))))

(defun cfwm-surface--buffer-shown-p (buffer)
  "Return non-nil when some pane still shows BUFFER."
  (cl-some (lambda (frame)
             (and (cfwm--live-frame-p frame)
                  (window-live-p (frame-root-window frame))
                  (eq (window-buffer (frame-root-window frame)) buffer)))
           (cfwm-surface--frames)))

(defun cfwm-surface--drop-title (buffer)
  "Remove the tab row this package left in BUFFER, unless a pane still shows it.
Two panes can show one buffer, and the row lives in the buffer rather than in
the window: removing it for the pane that moved on would take the row of the
pane that stayed."
  (when (and (buffer-live-p buffer)
             (not (cfwm-surface--buffer-shown-p buffer)))
    (with-current-buffer buffer
      (when (overlayp cfwm-surface--title-overlay)
        (delete-overlay cfwm-surface--title-overlay))
      (setq cfwm-surface--title-overlay nil))))

(defun cfwm-surface--sync-tab-buffer (controller id buffer)
  "Make the active tab of pane ID show BUFFER.
`C-x b' and `C-x C-f' mean \"show another file in this pane\", not \"open another
pane\", so the tab's buffer and name follow the window; without this the row and
the dock would keep naming the buffer the pane no longer displays."
  (when (and controller id buffer (buffer-live-p buffer)
             (not (minibufferp buffer)))
    (let* ((window (cfwm--window-record controller id))
           (tab (and window (cfwm--window-active window))))
      (when (and tab (not (eq (cfwm--tab-buffer tab) buffer)))
        (setf (cfwm--tab-buffer tab) buffer
              (cfwm--tab-title tab) (buffer-name buffer)
              (cfwm--window-title window) (buffer-name buffer))))))

(defun cfwm-surface--adopt-buffer (frame)
  "Make the buffer FRAME shows behave like a pane: keys, grip and edges.
A pane can switch tabs or be pointed at another buffer, and the minor mode, the
row's grip and the edge handles are buffer-local text properties; without this a
second tab would show the row but answer no pane key and offer no boundary to
drag."
  (let* ((root (frame-root-window frame))
         (controller (frame-parameter frame 'cfwm-controller))
         (id (frame-parameter frame 'cfwm-window-id))
         (buffer (and (window-live-p root) (window-buffer root))))
    (when (and buffer controller id (cfwm--window-record controller id))
      (let ((known (frame-parameter frame 'cfwm-pane-buffer)))
        (unless (eq buffer known)
          ;; the row lives in the buffer, so the one left behind has to go
          (when (and known (buffer-live-p known) (not (eq known buffer)))
            (cfwm-surface--drop-title known))
          (set-frame-parameter frame 'cfwm-pane-buffer buffer))
        (cfwm-surface--sync-tab-buffer controller id buffer)
        (unless (and (with-current-buffer buffer
                       (and cfwm-surface--pane-mode
                            (eq cfwm-surface--pane-id id)))
                     (with-current-buffer buffer
                       (eq cfwm-surface--controller controller)))
          (cfwm--pane-buffer-setup buffer controller id))))))

(defvar cfwm-surface--drawing nil
  "Non-nil while a row is being drawn.
Drawing a row can change what a window shows, which announces itself as another
reason to draw a row.  Without this a repaint could ask for itself and Emacs
would sit at full CPU instead of showing anything.")

(defun cfwm-surface--title-bar (&optional frame)
  "Rebuild FRAME's row from its tabs and width.
A timer may fire after the frame is gone, so a dead frame and a dead root window
are skipped instead of reaching the window functions.  Drawing can change what a
window shows, which announces itself as another reason to draw; the guard makes
that second request a no-op instead of a loop that pins Emacs at full CPU."
  (unless cfwm-surface--drawing
    (let* ((frame (or frame (selected-frame)))
           (root (and (cfwm--live-frame-p frame) (frame-root-window frame)))
           (cfwm-surface--drawing t))
      (when (and (cfwm--live-frame-p frame) (window-live-p root))
        (cfwm-surface--adopt-buffer frame)
        (let* ((title (or (frame-parameter frame 'cfwm-window)
                          cfwm--default-title))
               (style (cfwm-title-system childframe-wm-title-style))
               (focus (cfwm-surface--focused-p frame)))
          (set-frame-parameter frame 'cfwm-drawn-focus focus)
          (set-window-parameter root 'header-line-format nil)
          (cfwm-surface--show-title frame root title style focus))))))

(defun cfwm-surface--mat-repaint (parent)
  "Repaint the mat of PARENT from its current palette."
  (let ((frame (cdr (assq parent cfwm-surface--mats))))
    (when (cfwm--live-frame-p frame)
      (let ((colour (cfwm-surface--mat-colour parent)))
        (set-frame-parameter frame 'background-color colour)
        (set-face-background 'default colour frame)))))

(defun cfwm-surface--theme-changed (&rest _)
  "Repaint every pane and mat after the theme changed.
A palette is derived from the frame's faces, so a new theme makes every stored
one stale; without this the panes keep the previous theme's colours until they
are reopened."
  (clrhash cfwm-surface--palettes)
  (dolist (frame (cfwm-surface--frames))
    (let ((parent (frame-parent frame)))
      (cfwm-surface--restyle frame)
      (cfwm-surface--title-bar frame)
      (when parent (cfwm-surface--mat-repaint parent))))
  (dolist (pair cfwm-surface--mats)
    (cfwm-surface--mat-repaint (car pair))))

(defun cfwm-surface--live-p (frame)
  "Return non-nil when FRAME is a frame that still exists.
`frame-live-p' is not that question on this port: a frame deleted earlier in the
same command can still be handed to it, and it signals instead of answering.
Every sweep over the frames goes through here, so one dead object cannot take a
command down with it."
  (and (framep frame) (ignore-errors (cfwm--live-frame-p frame)) t))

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

(defun cfwm-surface--snap-tiled ()
  "Restore the tile geometry of a window the user just dragged.
Running on an idle timer keeps the drag responsive: the frame follows the
pointer, then settles back once, instead of fighting every motion event."
  (setq cfwm-surface--snap-timer nil)
  (dolist (frame (cfwm-surface--frames))
    (let* ((controller (frame-parameter frame 'cfwm-controller))
           (id (frame-parameter frame 'cfwm-window-id))
           (window (and controller id (cfwm--window-record controller id))))
      (when (and window
                 (eq (cfwm--controller-layout controller) 'tile)
                 (or (not (equal (cfwm-surface--frame-rect frame)
                                 (cfwm--window-rect window)))
                     ;; the panes cover an area that changed under them: a dock
                     ;; line appeared, the frame was resized, or a sibling pane
                     ;; moved the seam they were placed against
                     (let ((shape (cfwm--controller-tile-weights controller)))
                       (not (equal (plist-get shape :area)
                                   (cfwm--tile-area controller))))))
        (childframe-wm-retile controller)))))

(defun cfwm-surface--schedule-snap (&rest _)
  "Arrange one retile after the current geometry gesture settles."
  (unless (timerp cfwm-surface--snap-timer)
    (setq cfwm-surface--snap-timer
          (run-with-idle-timer 0.08 nil #'cfwm-surface--snap-tiled))))

(add-hook 'move-frame-functions #'cfwm-surface--schedule-snap)
(add-hook 'window-size-change-functions #'cfwm-surface--schedule-snap)

(defvar cfwm-surface--parent-sizes (make-hash-table :test #'eq)
  "Size of each controller's parent frame at the last retile.
The size hook fires for every window, ours included, so retiling on each of
those would answer our own `set-frame-size' with another retile and make a drag
look like it keeps snapping back.") 

(defun cfwm-surface--retile-controllers (&rest _)
  "Re-run the layout of a controller whose parent frame changed size.
A controller whose parent frame is gone is skipped: the hook can run while a
frame is being torn down."
  (dolist (controller (delete-dups (mapcar (lambda (frame)
                                             (frame-parameter frame 'cfwm-controller))
                                           (cfwm-surface--frames))))
    (let ((parent (and controller (cfwm--controller-parent controller))))
      (when (and controller
                 (cfwm--live-frame-p parent)
                 (hash-table-p (cfwm--controller-windows controller)))
        (let ((size (cons (frame-pixel-width parent)
                          (frame-pixel-height parent))))
          (unless (equal size (gethash controller cfwm-surface--parent-sizes))
            (puthash controller size cfwm-surface--parent-sizes)
            (childframe-wm-retile controller)))))))

(add-hook 'window-size-change-functions #'cfwm-surface--retile-controllers)

(defun cfwm-surface--after-size-change (&rest _)
  "Repaint every title row once the new width has settled.
The hook runs before the window tree takes the new size, so reading the width
here would centre the row for the old one; the idle timer reads the settled
width instead."
  (unless (timerp cfwm-surface--title-timer)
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

(defun cfwm-surface--sync-geometry (&rest _)
  "Write a frame the user moved or resized back into its record.
Dragging the title bar and the resize border changes the frame directly, so the
model has to read it back or the next geometry command would use a stale rect."
  (dolist (frame (cfwm-surface--frames))
    (let ((controller (frame-parameter frame 'cfwm-controller))
          (id (frame-parameter frame 'cfwm-window-id)))
      (when (and controller id
                 (frame-visible-p frame)
                 ;; The layout owns the geometry while tiling: a drag must not
                 ;; rewrite the record, or the next retile would start from the
                 ;; dragged rectangle.
                 (eq (cfwm--controller-layout controller) 'floating)
                 (not (frame-parameter frame 'cfwm-syncing)))
        (let* ((window (cfwm--window-record controller id))
               (rect (cfwm-surface--frame-rect frame)))
          (when (and window
                     (not (equal rect (cfwm--window-rect window))))
            (setf (cfwm--window-rect window) rect)))))))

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

(defvar cfwm-surface--pane-map
  (let ((map (make-sparse-keymap)))
    ;; remap, not rebind: the keys keep their own prefix maps, and a command a
    ;; pane cannot honour is answered by the layout instead.  Rebinding
    ;; "C-x 2" in a minor mode map would make a C-x prefix holding only "2",
    ;; and C-x C-f would stop working inside a pane.
    (define-key map [remap split-window-below] #'childframe-wm-split-below)
    (define-key map [remap split-window-right] #'childframe-wm-split-right)
    (define-key map [remap delete-window] #'childframe-wm-close-focused)
    (define-key map [remap delete-other-windows] #'childframe-wm-toggle-maximize-focused)
    (define-key map [remap other-window] #'childframe-wm-cycle)
    (define-key map [remap other-frame] #'childframe-wm-home)
    (define-key map [remap windmove-left] #'childframe-wm-focus-left)
    (define-key map [remap windmove-right] #'childframe-wm-focus-right)
    (define-key map [remap windmove-up] #'childframe-wm-focus-up)
    (define-key map [remap windmove-down] #'childframe-wm-focus-down)
    ;; the tab commands a user already knows answer with the pane's own strip.
    ;; The names are the ones `C-x t' binds: `tab-new', not `tab-bar-new-tab'
    (define-key map [remap tab-new] #'childframe-wm-tab-new)
    (define-key map [remap tab-close] #'childframe-wm-tab-close-focused)
    (define-key map [remap tab-next] #'childframe-wm-tab-next-focused)
    (define-key map [remap tab-previous]
                (lambda () (interactive) (childframe-wm-tab-next-focused -1)))
    (define-key map [remap tab-bar-new-tab] #'childframe-wm-tab-new)
    (define-key map [remap tab-bar-close-tab] #'childframe-wm-tab-close-focused)
    ;; `C-x t 1' is `tab-close-other', singular, and that is the command a pane
    ;; has to answer
    (define-key map [remap tab-close-other]
                #'childframe-wm-tab-close-others-focused)
    (define-key map [remap tab-close-others]
                #'childframe-wm-tab-close-others-focused)
    (define-key map [remap tab-bar-close-other-tabs]
                #'childframe-wm-tab-close-others-focused)
    map)
  "Key map that answers window commands with pane commands inside a pane.")

(define-minor-mode cfwm-surface--pane-mode
  "Answer Emacs's window commands with the layout's own operations.
Every pane is a frame holding one window, so a window split inside it would put
the title row in both halves and let the split change the pane's own size.  The
commands keep their keys and change their meaning."
  :lighter nil
  :keymap cfwm-surface--pane-map
  ;; a user binding that reaches `split-window' directly would put two windows
  ;; in one pane, and the row would be drawn once per window; the guard runs
  ;; after every command in a pane buffer and costs one `window-list'
  (if cfwm-surface--pane-mode
      (progn
        (add-hook 'window-scroll-functions #'cfwm-surface--pin-title nil t)
        (add-hook 'post-command-hook #'cfwm-surface--retire-if-stale nil t)
        (add-hook 'post-command-hook #'cfwm-surface--keep-single-window nil t))
    (remove-hook 'post-command-hook #'cfwm-surface--retire-if-stale t)
    (remove-hook 'post-command-hook #'cfwm-surface--keep-single-window t)))

(defun cfwm-surface--retire-if-stale ()
  "Turn a pane off when the record that described it is gone.
A reload builds a fresh controller while the frames of the old one are still on
the screen; such a buffer would keep answering pane keys that can no longer be
carried out.  The pane's frame goes with it, because nothing else can close it.
This runs from the pane buffer's own `post-command-hook', so it costs one hash
lookup per command in a pane."
  (when (boundp 'cfwm-surface--controller)
    (let ((controller cfwm-surface--controller)
          (id cfwm-surface--pane-id))
      (when (and controller id
                 (not (cfwm--window-record controller id)))
        (let ((frame (selected-frame)))
          (cfwm-surface--pane-mode -1)
          (setq cfwm-surface--controller nil
                cfwm-surface--pane-id nil)
          (when (and (cfwm--live-frame-p frame) (frame-parent frame))
            (ignore-errors (delete-frame frame t))))))))

(defun cfwm-surface--keep-single-window ()
  "Merge any extra window in a pane back into its only window.
A command that reaches `split-window' without going through the remapped one,
including one the user bound themselves, would leave a window tree the layout
cannot see and a title row per window.  It stops at the first pane that is
whole, so the common case costs one `window-list' per frame."
  (catch 'done
    (dolist (frame (cfwm-surface--frames))
      (when (and (cfwm--live-frame-p frame) (cdr (window-list frame)))
        ;; the frame's root window is a window tree, not a live one, so the
        ;; merge has to start from the selected window of that frame
        (with-selected-frame frame
          (let ((win (frame-selected-window frame)))
            (when (window-live-p win)
              (ignore-errors (delete-other-windows win)))))
        (throw 'done nil)))))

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
  "Repaint every pane whose row does not name the buffer it now shows.
The command loop is the one place that runs after every change, whatever caused
it: a `C-x b' inside a pane, a program calling `switch-to-buffer', a tab switch.
Repainting only on the events that are known to change a buffer left panes whose
row named the previous buffer until something else forced a redraw."
  (dolist (frame (cfwm-surface--frames))
    (let* ((root (and (cfwm--live-frame-p frame) (frame-root-window frame)))
           (buffer (and (window-live-p root) (window-buffer root))))
      (when (and buffer (frame-parameter frame 'cfwm-window-id)
                 (not (eq buffer (frame-parameter frame 'cfwm-pane-buffer))))
        (cfwm-surface--title-bar frame)))))

(defun cfwm-surface--selection-changed ()
  "Repaint the title rows when the selected frame changed, and raise it.
Moving between frames of one application does not always reach
`after-focus-change-function', so the command loop is the reliable place to
notice that the keyboard moved.  This runs after every command, so it does
nothing at all until the selected frame is actually a different one."
  (cfwm-surface--sweep)
  (cfwm-surface--sync-rows)
  (let ((selected (selected-frame)))
    (unless (eq selected cfwm-surface--painted-selection)
      (setq cfwm-surface--painted-selection selected)
      (if (null (cfwm-surface--frames))
          (cfwm-surface--stop-tracking)
        ;; Raising the frame that just became selected is what the window
        ;; system does by itself, and doing it here fed a loop: raising one
        ;; child frame changes the selection, which runs this hook again.  Only
        ;; the row of the pane that took the keyboard is repainted.
        (when (frame-parameter selected 'cfwm-window-id)
          ;; a pane whose record is gone, after a reload or a failed presenter
          ;; call, has nothing left to draw and nothing that can close it, so it
          ;; is closed here rather than left covering the frame it sits on
          (if (cfwm--window-record (frame-parameter selected 'cfwm-controller)
                                   (frame-parameter selected 'cfwm-window-id))
              (cfwm-surface--title-bar selected)
            (ignore-errors (delete-frame selected t))
            (setq cfwm-surface--painted-selection nil)))))))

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
  (remove-hook 'window-buffer-change-functions #'cfwm-surface--buffer-changed)
  (remove-hook 'enable-theme-functions #'cfwm-surface--theme-changed)
  (remove-hook 'disable-theme-functions #'cfwm-surface--theme-changed)
  (setq cfwm-surface--painted-selection nil))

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
  "Palette of each live pane, so the title row and the dock read the same one.
The palette is derived from the frame's theme, and a theme change has to repaint
every surface that used it, not only the body.")

(defun cfwm-surface--palette (&optional frame)
  "Return the palette that paints FRAME, keeping it until the theme changes.
A title row is rebuilt on every refresh, and deriving the palette each time
would recompute every colour for a value that only changes with the theme."
  (let ((frame (or frame (selected-frame))))
    (or (gethash frame cfwm-surface--palettes)
        (puthash frame (childframe-wm-palette frame) cfwm-surface--palettes))))

(defun cfwm-surface--restyle (frame)
  "Paint FRAME as a card in its own theme.
Every colour comes from one palette, so the body, the outline, the title strip
and the tabs stay in the same relationship in a light theme and in a dark one."
  (with-selected-frame frame
    (let* ((palette (puthash frame (childframe-wm-palette frame)
                            cfwm-surface--palettes))
           (surface (plist-get palette :surface))
           (bar (plist-get palette :bar))
           (line (plist-get palette :line))
           (ink (plist-get palette :ink)))
      (set-face-background 'default surface frame)
      (set-face-foreground 'default ink frame)
      (set-face-background 'internal-border line frame)
      (set-face-background 'child-frame-border line frame)
      (set-face-background 'header-line bar frame)
      (set-face-foreground 'header-line ink frame)
      (set-face-attribute 'cfwm-title-punch frame
                          :foreground (plist-get palette :ink-muted)
                          :background bar
                          :inherit nil)
      (set-face-background 'fringe surface frame)
      (set-face-background 'vertical-border bar frame)
      (let ((root (frame-root-window frame)))
        (set-window-margins root 1 1)
        (set-window-fringes root 0 0)))))

(defun cfwm-surface--luminance (colour)
  "Return COLOUR's perceptual luminance in 0..1."
  (let ((rgb (color-name-to-rgb colour)))
    (+ (* 0.2126 (nth 0 rgb)) (* 0.7152 (nth 1 rgb)) (* 0.0722 (nth 2 rgb)))))

(provide 'childframe-wm-surface)
;;; childframe-wm-surface.el ends here
