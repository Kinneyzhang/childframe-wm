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
(require 'childframe-wm-drag)

(declare-function etaf-mount "etaf" (buffer-or-name view &optional options))
(declare-function etaf-runtime-for-buffer "etaf" (buffer-or-name))
(declare-function etaf-runtime-refit "etaf" (runtime viewport-width &optional viewport-height))
(declare-function etaf-ref "etaf-reactive" (initial-value &rest args))
(declare-function etaf-set-value "etaf-reactive" (source new-value))
(declare-function etaf-value "etaf-reactive" (source))

(declare-function childframe-wm-close "childframe-wm" (controller id))
(declare-function cfwm--window-record "childframe-wm" (controller id))
(declare-function childframe-wm-retile "childframe-wm" (controller))
(declare-function cfwm--controller-windows "childframe-wm" (controller))
(declare-function cfwm--controller-parent "childframe-wm" (controller))
(declare-function cfwm--controller-p "childframe-wm" (object))
(declare-function cfwm--controller-window-list "childframe-wm" (controller))
(declare-function cfwm--window-id "childframe-wm-record" (window))
(declare-function childframe-wm-minimize "childframe-wm" (controller id))
(declare-function childframe-wm-toggle-maximize "childframe-wm" (controller id))

(defvar cfwm-surface--painted-selection nil
  "Frame the title rows were last painted for.")

(defvar cfwm-surface--view-refs (make-hash-table :test #'eq)
  "Reactive cell behind each frame's ETAF page.")

(defvar cfwm-surface--view-serials (make-hash-table :test #'eq)
  "Last serial published to each frame's page, so a repaint always advances it.")


(defconst cfwm-surface--surface-lift 4)
(defconst cfwm-surface--title-lift 10)
(defconst cfwm-surface--border-lift 22)

(defvar childframe-wm-title-style 'auto
  "Which title-bar layout to draw: `auto' derives it from the window system.
`ns' puts round controls on the left with a centred title; `w32' puts caption
buttons on the right with a left-aligned title.  Nil draws no title bar.")

(defun childframe-wm-surface-supported-p ()
  "Return non-nil where a child frame can be displayed."
  (or (display-graphic-p) (featurep 'tty-child-frames)))

(defun cfwm-surface--view (window)
  "Return WINDOW's ETAF view, or nil when it shows a plain buffer."
  (plist-get (cfwm--window-host window) :view))

(defun cfwm-surface--mount-view (window frame)
  "Mount WINDOW's ETAF view in its buffer, sized to FRAME's window.
No fixed viewport is passed: the mounted page follows the displaying window, so
moving or resizing the child frame needs no remount and no manual refit, and a
page that repaints itself never starts a resize it would then answer again."
  (let ((buffer (plist-get (cfwm--window-host window) :buffer))
        (view (cfwm-surface--view window))
        (ref (etaf-ref 0)))
    (require 'etaf)
    (puthash frame ref cfwm-surface--view-refs)
    (with-current-buffer buffer
      (etaf-mount buffer (lambda ()
                           (etaf-value ref)
                           (funcall view))))))

(defun childframe-wm-surface-refresh (frame)
  "Repaint FRAME's ETAF page, when it shows one.
The reactive cell lives in `cfwm-surface--view-refs' rather than in a frame
parameter: a frame parameter is a printable value the window system may copy,
and a copied cell no longer names the mounted page.  A frame showing a plain
buffer has nothing to repaint here."
  (let ((ref (and (frame-live-p frame)
                  (gethash frame cfwm-surface--view-refs))))
    (when ref
      (let ((serial (1+ (or (gethash frame cfwm-surface--view-serials) 0))))
        (puthash frame serial cfwm-surface--view-serials)
        (etaf-set-value ref serial)))))

(defun cfwm-surface--refit-view (frame)
  "Fit FRAME's ETAF page to the geometry the layout just gave the frame.
`etaf-runtime-refit' with nil dimensions follows the displaying window, which is
the one piece of state the page does not have to be told twice."
  (when (and (frame-live-p frame) (gethash frame cfwm-surface--view-refs))
    (let* ((controller (frame-parameter frame 'cfwm-controller))
           (id (frame-parameter frame 'cfwm-window-id))
           (window (and controller id (cfwm--window-record controller id)))
           (buffer (and window (plist-get (cfwm--window-host window) :buffer))))
      (when (buffer-live-p buffer)
        (when-let* ((runtime (etaf-runtime-for-buffer buffer)))
          (etaf-runtime-refit runtime nil nil))))))

(defun childframe-wm-surface-open (window controller)
  "Create the frame for WINDOW of CONTROLLER and return it."
  (unless (childframe-wm-surface-supported-p)
    (signal 'childframe-wm-error (list "this display cannot show child frames")))
  (let* ((parent (or (cfwm--controller-parent controller) (selected-frame)))
         (rect (cfwm--window-rect window))
         (params `((parent-frame . ,parent)
                   (undecorated . t)
                   (left . ,(nth 0 rect))
                   (top . ,(nth 1 rect))
                   (minibuffer . nil)
                   (internal-border-width . 1)
                   (child-frame-border-width . 1)
                   (tab-bar-lines . 0)
                   (tool-bar-lines . 0)
                   (menu-bar-lines . 0)
                   (vertical-scroll-bars . nil)
                   (horizontal-scroll-bars . nil)
                   (drag-with-header-line . nil)
                   (top-visible . 24)
                   (bottom-visible . 24)
                   (keep-ratio . t)
                   (title . ,(cfwm--window-title window))))
         (frame (make-frame (if (cfwm--window-keys window)
                                params
                              (cons '(no-accept-focus . t) params)))))
    ;; width and height are pixel values, so they must not go through the
    ;; character-based frame parameters.
    (set-frame-size frame (nth 2 rect) (nth 3 rect) t)
    (set-frame-parameter frame 'cfwm-window (cfwm--window-title window))
    (set-frame-parameter frame 'cfwm-window-id (cfwm--window-id window))
    (set-frame-parameter frame 'cfwm-view (and (cfwm-surface--view window) t))
    (set-frame-parameter frame 'cfwm-controller controller)
    (cfwm-surface--remember controller)
    (cfwm-surface--restyle frame)
    (let ((root (frame-root-window frame)))
      (set-window-parameter root 'mode-line-format 'none)
      (set-window-buffer root (plist-get (cfwm--window-host window) :buffer))
      (set-window-dedicated-p root (cfwm--window-dedicated window)))
    (if (cfwm-surface--view window)
        (progn (cfwm-surface--mount-view window frame)
               (childframe-wm-surface-refresh frame))
      (with-current-buffer (window-buffer (frame-root-window frame))
        (let ((buffer (window-buffer (frame-root-window frame)))
              (id (frame-parameter frame 'cfwm-window-id)))
          (cfwm-drag-bind-edges buffer id)
          (cfwm-drag-bind-grip buffer))))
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
  (remhash frame cfwm-surface--view-refs)
  (remhash frame cfwm-surface--view-serials)
  (when (frame-live-p frame)
    (cfwm-surface--stop-tracking-if-idle)
    (when (frame-parent frame)
      (select-frame (frame-parent frame)))
    (delete-frame frame)))

(defun childframe-wm-surface-move (frame rect)
  "Move FRAME to the position of RECT."
  (when (frame-live-p frame)
    (set-frame-parameter frame 'cfwm-syncing t)
    (unwind-protect
        (progn
          (set-frame-position frame (nth 0 rect) (nth 1 rect))
          (set-frame-size frame (nth 2 rect) (nth 3 rect) t))
      (set-frame-parameter frame 'cfwm-syncing nil))
    (cfwm-surface--refit-view frame)))

(defun childframe-wm-surface-resize (frame rect)
  "Resize FRAME to RECT."
  (childframe-wm-surface-move frame rect))

(defun childframe-wm-surface-hide (frame)
  "Take FRAME off the display without deleting it."
  (when (frame-live-p frame)
    (make-frame-invisible frame)))

(defun childframe-wm-surface-show (frame)
  "Put a hidden FRAME back on the display at the rect its record holds.
A hidden child frame loses its geometry, so the record is the truth here."
  (when (frame-live-p frame)
    (make-frame-visible frame)
    (let ((controller (frame-parameter frame 'cfwm-controller))
          (id (frame-parameter frame 'cfwm-window-id)))
      (let ((window (and controller id (cfwm--window-record controller id))))
        (when window
          (childframe-wm-surface-move frame (cfwm--window-rect window)))))
    (raise-frame frame)))

(defun childframe-wm-surface-raise (frame)
  "Raise FRAME above its siblings and give it the keyboard when it accepts it."
  (when (frame-live-p frame)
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
  (and (frame-live-p frame)
       (eq (selected-frame) frame)
       t))

(defvar-local cfwm-surface--title-overlay nil
  "Overlay that draws the pane's title as its first row.")

(defun cfwm-surface--show-title (frame root title style focus)
  "Show TITLE on the first row of ROOT's buffer in FRAME.
The row is buffer content shown through an overlay rather than a header line:
a header line is the window system's, and on macOS a press there never reached
the drag command, while buffer text properties always do."
  (let* ((buffer (window-buffer root))
         (text (concat (if (eq style 'tty)
                           title
                         (cfwm-title-string title (window-body-width root)
                                            style focus frame))
                       "\n")))
    (with-current-buffer buffer
      (unless (overlayp cfwm-surface--title-overlay)
        (setq cfwm-surface--title-overlay
              (make-overlay (point-min)
                            (if (> (point-max) (point-min))
                                (1+ (point-min))
                              (point-min))
                            buffer)))
      (overlay-put cfwm-surface--title-overlay 'before-string text))
    (force-window-update root)))

(defun cfwm-surface--title-bar (&optional frame)
  "Rebuild FRAME's header line from its title and width.
A timer may fire after the frame is gone, so a dead frame and a dead root window
are skipped instead of reaching the window functions."
  (let* ((frame (or frame (selected-frame)))
         (root (and (frame-live-p frame) (frame-root-window frame))))
    (when (and (frame-live-p frame) (window-live-p root)
               (not (frame-parameter frame 'cfwm-view)))
      (let* ((title (or (frame-parameter frame 'cfwm-window)
                        cfwm--default-title))
             (style (cfwm-title-system childframe-wm-title-style))
             (focus (cfwm-surface--focused-p frame)))
        (set-frame-parameter frame 'cfwm-drawn-focus focus)
        (set-window-parameter root 'header-line-format nil)
        (cfwm-surface--show-title frame root title style focus)))))

(defun cfwm-surface--frames ()
  "Return the live windows of every controller on this display."
  (seq-filter (lambda (frame)
                (and (frame-live-p frame)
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
                 (not (equal (cfwm-surface--frame-rect frame)
                             (cfwm--window-rect window))))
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
                 (frame-live-p parent)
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

(defun cfwm-surface--remember (controller)
  "Remember CONTROLLER as one this presenter draws."
  (cl-pushnew controller cfwm-surface--controllers))

(defun cfwm-surface--prune ()
  "Close windows whose frame was deleted behind the controller's back.
A display server, a window manager or a timer can take a child frame away; the
record would then point at a dead frame and the window would still sit in the
taskbar."
  (setq cfwm-surface--controllers
        (seq-filter (lambda (controller)
                      (and (cfwm--controller-p controller)
                           (frame-live-p (cfwm--controller-parent controller))))
                    cfwm-surface--controllers))
  (dolist (controller cfwm-surface--controllers)
    (dolist (window (cfwm--controller-window-list controller))
      (let ((frame (cfwm--window-frame window)))
        (when (and (framep frame) (not (frame-live-p frame)))
          (childframe-wm-close controller (cfwm--window-id window)))))))

(defun cfwm-surface--selection-changed ()
  "Repaint the title rows when the selected frame changed, and raise it.
Moving between frames of one application does not always reach
`after-focus-change-function', so the command loop is the reliable place to
notice that the keyboard moved.  This runs after every command, so it does
nothing at all until the selected frame is actually a different one."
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
          (cfwm-surface--title-bar selected))))))

(defun cfwm-surface--start-tracking ()
  "Watch the selected frame while any window is open."
  (add-hook 'post-command-hook #'cfwm-surface--selection-changed))

(defun cfwm-surface--stop-tracking ()
  "Stop watching the selected frame."
  (remove-hook 'post-command-hook #'cfwm-surface--selection-changed)
  (setq cfwm-surface--painted-selection nil))

(defun cfwm-surface--stop-tracking-if-idle ()
  "Stop tracking when the last window is going away."
  (unless (cdr (cfwm-surface--frames))
    (cfwm-surface--stop-tracking)))

(defun cfwm-surface--restyle (frame)
  "Paint FRAME as a card in its own theme."
  (with-selected-frame frame
    (let* ((bg (face-attribute 'default :background))
           (fg (face-attribute 'default :foreground))
           (dark (< (cfwm-surface--luminance bg) 0.5))
           (shift (if dark #'color-lighten-name #'color-darken-name)))
      (set-face-background 'default (funcall shift bg cfwm-surface--surface-lift) frame)
      (set-face-background 'internal-border
                           (funcall shift bg cfwm-surface--border-lift) frame)
      (set-face-background 'child-frame-border
                           (funcall shift bg cfwm-surface--border-lift) frame)
      (set-face-background 'header-line (funcall shift bg cfwm-surface--title-lift) frame)
      (set-face-foreground 'header-line fg frame)
      ;; The punch reads as a hole, so it takes the row's own background.
      (set-face-attribute 'cfwm-title-punch frame
                          :foreground (funcall shift bg cfwm-surface--title-lift))
      (set-face-background 'fringe (funcall shift bg cfwm-surface--surface-lift) frame)
      (let ((root (frame-root-window frame)))
        (set-window-margins root 1 1)
        (set-window-fringes root 0 0)))))

(defun cfwm-surface--luminance (colour)
  "Return COLOUR's perceptual luminance in 0..1."
  (let ((rgb (color-name-to-rgb colour)))
    (+ (* 0.2126 (nth 0 rgb)) (* 0.7152 (nth 1 rgb)) (* 0.0722 (nth 2 rgb)))))

(defun cfwm-surface--event-frame (&optional event)
  "Return the frame a title-bar EVENT happened in."
  (let ((posn (and event (event-start event))))
    (or (and posn (window-live-p (posn-window posn))
             (window-frame (posn-window posn)))
        (selected-frame))))

;;;; Title-bar commands

(defvar cfwm-surface--header-map
  (let ((map (make-sparse-keymap)))
    (define-key map [header-line mouse-1] #'cfwm-surface--header-click)
    map)
  "Key map that turns a title-bar click into the control under it.")

(define-minor-mode cfwm-surface--header-mode
  "Bind title-bar clicks in the buffer shown by a floating window."
  :lighter nil
  :keymap cfwm-surface--header-map)

(defun cfwm-surface--header-click (event)
  "Run the title-bar control under EVENT.
The controls are images, so the click cannot find a keymap through the
character: it asks for the pixel and the layout answers."
  (interactive "e")
  (let* ((posn (event-start event))
         (window (posn-window posn))
         (frame (and (window-live-p window) (window-frame window))))
    (when (and (framep frame) (frame-parameter frame 'cfwm-window-id))
      (let* ((controller (frame-parameter frame 'cfwm-controller))
             (id (frame-parameter frame 'cfwm-window-id))
             (x (car (posn-x-y posn))))
        (pcase (cfwm-title--control-at frame x)
          ('close (childframe-wm-close controller id))
          ('minimize (childframe-wm-minimize controller id))
          ('maximize (childframe-wm-toggle-maximize controller id)))))))

(defun cfwm-surface--control (command)
  "Run the controller operation named by COMMAND for this title-bar click.
The click goes through the controller, so closing or minimizing from the title
bar leaves the model in the same state as the public commands do."
  (let* ((frame (cfwm-surface--event-frame last-command-event))
         (controller (and (frame-live-p frame)
                          (frame-parameter frame 'cfwm-controller)))
         (id (and (frame-live-p frame)
                  (frame-parameter frame 'cfwm-window-id))))
    (when (frame-live-p frame)
      (pcase command
        ('close (if controller
                    (childframe-wm-close controller id)
                  (childframe-wm-surface-close frame)))
        ('minimize (if controller
                       (childframe-wm-minimize controller id)
                     (childframe-wm-surface-hide frame)))
        ('maximize (cfwm-surface--maximize frame))))))

(defun cfwm-surface--maximize (frame)
  "Fill FRAME's parent with FRAME."
  (let ((parent (frame-parent frame)))
    (when (frame-live-p parent)
      (set-frame-position frame 0 0)
      (set-frame-size frame
                      (frame-inner-width parent)
                      (frame-inner-height parent)
                      t))))

(defun childframe-wm-title-close ()
  "Close the window whose title bar was clicked."
  (interactive)
  (cfwm-surface--control 'close))

(defun childframe-wm-title-minimize ()
  "Minimize the window whose title bar was clicked."
  (interactive)
  (cfwm-surface--control 'minimize))

(defun childframe-wm-title-maximize ()
  "Maximize the window whose title bar was clicked."
  (interactive)
  (cfwm-surface--control 'maximize))

(provide 'childframe-wm-surface)
;;; childframe-wm-surface.el ends here
