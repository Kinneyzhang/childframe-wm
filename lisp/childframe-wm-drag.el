;;; childframe-wm-drag.el --- Drag a pane onto half of another -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: moving a pane by its title, dragging a tab, and moving the split
;; at a pane edge.
;;
;; The preview is one translucent child frame covering the half a release would
;; take.  A frame is painted by the window system in a single piece, so its tint
;; has no seams; a face background stops at the bottom of every glyph and shows
;; a stripe between lines.  Two conditions make the tint show the pane beneath:
;; the frame's buffer must be empty, and the frame must be raised above its
;; siblings.  The frame is made once per drag and then only moved, because
;; creating and destroying a window per pointer sample stalls the window
;; server.
;;
;; There is no motion event stream to rely on: motion stops at a child frame's
;; border, and the release often arrives with no pane under it.  So the drag
;; polls the pointer, and remembers the last half it showed as the answer a
;; release without a pane falls back to.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-tree)
(require 'childframe-wm-theme)

(declare-function cfwm--window-record "childframe-wm" (controller id))
(declare-function cfwm--usable-area "childframe-wm" (controller))
(declare-function cfwm--tab-show "childframe-wm" (window &optional controller))
(declare-function cfwm--ensure-tiled-layout "childframe-wm" (controller))
(declare-function cfwm--window-floating-p "childframe-wm" (controller window))
(declare-function cfwm--set-controller-tree "childframe-wm" (controller tree &optional locked))
(declare-function cfwm--push-undo "childframe-wm" (controller))
(declare-function cfwm--has-seam-p "childframe-wm" (controller id edge))
(declare-function cfwm-title--tab-at "childframe-wm-title" (pane x columns &optional frame))
(declare-function cfwm-surface--title-bar "childframe-wm-surface" (&optional frame))
(defvar cfwm-title--lead)
(defvar cfwm-title--pending)
(defvar cfwm-surface--pane-mode)
(defvar childframe-wm-mode)
(defvar childframe-wm-tile-gap)
(defvar cfwm--suppress-undo)
(declare-function childframe-wm-open "childframe-wm" (&rest args))
(declare-function childframe-wm-close "childframe-wm" (controller id))
(declare-function childframe-wm-focus "childframe-wm" (controller id))
(declare-function childframe-wm-undo "childframe-wm" (&optional controller))
(declare-function cfwm--visible-windows "childframe-wm" (controller))
(declare-function cfwm--layout-windows "childframe-wm" (controller))
(declare-function cfwm--controller-stack "childframe-wm" (controller))
(declare-function childframe-wm-tab-select "childframe-wm" (controller id tab-id))
(declare-function childframe-wm-tab-close "childframe-wm" (controller id &optional tab-id))
(declare-function childframe-wm-tab-move "childframe-wm"
                  (from-controller from-id tab-id to-controller to-id index))
(declare-function cfwm--controller-tree "childframe-wm" (controller))
(declare-function cfwm--controller-tree-locked "childframe-wm" (controller))
(declare-function cfwm--controller-layout "childframe-wm" (controller))
(declare-function childframe-wm-resize-to "childframe-wm"
                  (controller id sides position))
(declare-function childframe-wm-retile "childframe-wm" (controller))
(declare-function childframe-wm-tree-drop "childframe-wm" (controller dragged target side))

(defconst cfwm-drag--preview-buffer-name " *cfwm-drop-preview*"
  "Name of the buffer the preview frame shows.  It stays empty on purpose.")

(defconst cfwm-drag--poll-interval 0.05
  "Seconds between pointer samples while a drag runs.")

(defconst cfwm-drag--timeout 60
  "Seconds a drag may run before it gives up, so a lost release cannot hang.")

(defvar cfwm-drag--active nil
  "Non-nil while a drag or a resize runs, so a press cannot start a second one.")

(defvar cfwm-drag--preview nil
  "The translucent frame showing the target half, or nil.")

(defvar cfwm-drag--preview-rect nil
  "The (X Y WIDTH HEIGHT) the preview frame currently covers.")

(defvar cfwm-drag--shown nil
  "The (SIDE LABEL) the preview frame currently shows.")

(defvar cfwm-drag--hover nil
  "The (CONTROLLER ID WINDOW SIDE) the pointer was last over, or nil.
A release that arrives with no pane under it lands here, because this is the
half the user was looking at.")

(defvar cfwm-drag--touch 0
  "The time of the last pointer sample, read by the preview's keepalive.")

(defvar cfwm-drag--keepalive nil
  "Timer that removes the preview frame once the drag that made it stopped.")

(defvar cfwm-drag--accent-cache nil
  "Cons of the frame and the accent colour chosen for it.")

(defvar cfwm-drag--consumed-mouse-2 nil
  "Non-nil when `down-mouse-2' closed a tab so the matching `mouse-2' is ignored.")

(defun cfwm-drag--stop-event-p (event)
  "Return `cancel' or `release' when EVENT ends a drag loop, else nil.
Handles ordinary clicks, double/triple clicks, drag releases, modified mouse
releases, Escape, `C-g', and any subsequent button press after a dropped
release so no drag or resize loop can hang."
  (cond
   ((memq event '(27 7 escape)) 'cancel)
   ((and (consp event)
         (or (memq (car event) '(mouse-1 drag-mouse-1 mouse-2 mouse-3))
             (memq (event-basic-type event) '(mouse-1 mouse-2 mouse-3))))
    'release)
   (t nil)))

(defun cfwm-drag--read-event (&optional timeout)
  "Read one event during a drag, decoding TTY `xterm-mouse-mode' sequences."
  (if (or noninteractive (display-graphic-p)
          (not (bound-and-true-p xterm-mouse-mode)))
      (read-event nil nil timeout)
    (cond
     ((null timeout) (read-key nil t))
     ((<= timeout 0) (when (input-pending-p) (read-key nil t)))
     (t (with-timeout (timeout nil) (read-key nil t))))))

(defun cfwm-drag--wait-step (interval)
  "Wait up to INTERVAL seconds for input; return `release', `cancel' or nil.
Uses `read-event' with a positive timeout so the window system event queue is
actually pumped on macOS, X11 and Windows: fast clicks, double-clicks, Escape
and `C-g' end the loop immediately without hanging or spinning the CPU."
  (let ((stop nil)
        (drained 0)
        (event (cfwm-drag--read-event interval)))
    (when event
      (setq stop (cfwm-drag--stop-event-p event))
      (while (and (not stop) (< drained 20))
        (setq drained (1+ drained))
        (let ((next (cfwm-drag--read-event 0)))
          (cond
           ((null next) (setq drained 20))
           (t (setq stop (cfwm-drag--stop-event-p next)))))))
    stop))


;;;; Colour

(defun cfwm-drag--clear-cache ()
  "Drop the cached drag accent so a theme change takes effect immediately."
  (setq cfwm-drag--accent-cache nil))

(defun cfwm-drag--accent (frame)
  "Return the accent colour of FRAME's palette, for tinting a drop target.
It comes from the theme rather than a fixed name, so the tint reads on a light
frame and on a dark one, and it moves when the theme does."
  (if (and (consp cfwm-drag--accent-cache)
           (eq (car cfwm-drag--accent-cache) frame))
      (cdr cfwm-drag--accent-cache)
    (let ((colour (plist-get (childframe-wm-palette frame) :accent)))
      (setq cfwm-drag--accent-cache (cons frame colour))
      colour)))


;;;; Geometry

(defun cfwm-drag--half-rect (window side)
  "Return (X Y WIDTH HEIGHT) of the SIDE half of WINDOW's frame, in pixels."
  (let* ((frame (window-frame window))
         (position (frame-position frame))
         (x (car position))
         (y (cdr position))
         (width (max 1 (frame-pixel-width frame)))
         (height (max 1 (frame-pixel-height frame))))
    (pcase side
      ('left (list x y (/ width 2) height))
      ('right (list (+ x (/ width 2)) y (- width (/ width 2)) height))
      ('top (list x y width (/ height 2)))
      ('bottom (list x (+ y (/ height 2)) width (- height (/ height 2))))
      (_ (list x y width height)))))

(defun cfwm-drag--half-at (window x y)
  "Return which half of WINDOW the pixel position X Y is over.
X and Y are pixels from the frame's own top left corner.  The axis the pointer
sits further off centre on decides which pair of halves is in play, and the
outer third of that axis takes the side: aiming at the bottom of a pane keeps
being the bottom however far along the row the pointer happens to be."
  (let* ((frame (window-frame window))
         (width (max 1 (frame-pixel-width frame)))
         (height (max 1 (frame-pixel-height frame)))
         (rx (/ (float x) width))
         (ry (/ (float y) height))
         (ax (abs (- rx 0.5)))
         (ay (abs (- ry 0.5))))
    (cond
     ((and (> ax ay) (< rx (/ 1.0 3))) 'left)
     ((and (> ax ay) (> rx (/ 2.0 3))) 'right)
     ((< ry (/ 1.0 3)) 'top)
     ((> ry (/ 2.0 3)) 'bottom)
     ((> ax ay) (if (< rx 0.5) 'left 'right))
     (t (if (< ry 0.5) 'top 'bottom)))))

;;;; The preview frame

(defun cfwm-drag--preview-make (parent accent)
  "Return a translucent frame over PARENT tinted ACCENT."
  (let* ((frame-resize-pixelwise t)
         (frame (make-frame (list (cons 'parent-frame parent)
                                  (cons 'cfwm-role 'preview)
                                  (cons 'undecorated t)
                                  (cons 'no-accept-focus t)
                                  (cons 'no-focus-on-map t)
                                  (cons 'skip-taskbar t)
                                  (cons 'tab-bar-lines 0)
                                  (cons 'tab-line-lines 0)
                                  (cons 'drag-with-tab-line nil)
                                  (cons 'drag-internal-border nil)
                                  (cons 'left-fringe 0)
                                  (cons 'right-fringe 0)
                                  (cons 'internal-border-width 2)
                                  (cons 'minibuffer nil)
                                  (cons 'cursor-type nil)
                                  (cons 'background-color accent))))
         (buffer (get-buffer-create cfwm-drag--preview-buffer-name))
         (root (frame-root-window frame)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t)) (erase-buffer))
      ;; both lines are off on the buffer itself: the cover must be one tint,
      ;; and the name below owns the only row it draws
      (setq-local mode-line-format nil)
      (setq-local header-line-format nil))
    (set-window-buffer root buffer)
    ;; a theme without an accent leaves nothing to paint, and passing nil to a
    ;; face attribute only produces a warning in *Messages*
    (when (stringp accent)
      (dolist (face '(default internal-border mode-line mode-line-inactive))
        (ignore-errors (set-face-attribute face frame
                                           :background accent :foreground accent
                                           :box nil)))
      (ignore-errors (set-face-attribute 'header-line frame
                                         :background accent :foreground "black")))
    ;; a child frame draws no header line, so nothing would show a name there
    (set-frame-parameter frame 'alpha 0.38)
    frame))

(defun cfwm-drag--preview-label (frame label)
  "Draw LABEL inside FRAME's preview, in ink that reads on its tint.
The name goes in the body because a child frame has no header line to put it in,
and a drag that cannot say what it is carrying makes the user guess."
  (let* ((buffer (get-buffer-create cfwm-drag--preview-buffer-name))
         (accent (cfwm-drag--accent (or (frame-parent frame) frame)))
         (ink (cdr (childframe-wm-palette-chip (list :chips (list accent)) 0)))
         (columns (max 1 (- (window-body-width (or (cfwm--live-window frame)
                                                   (frame-root-window frame)))
                            2))))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (propertize
                 (format " %s " (truncate-string-to-width label columns nil nil "…"))
                 'face (list :foreground ink :weight 'bold)))))))

(defun cfwm-drag--preview-show (window side label)
  "Cover the SIDE half of WINDOW with the preview frame, naming LABEL.
The frame is made once and then only moved: a window created and destroyed per
pointer sample is what stalls the window server."
  (let* ((target (window-frame window))
         (parent (or (frame-parent target) target))
         (accent (cfwm-drag--accent parent))
         (stale (not (and (cfwm--live-frame-p cfwm-drag--preview)
                          (eq (frame-parent cfwm-drag--preview) parent))))
         (rect (cfwm-drag--half-rect window side)))
    (when stale
      (cfwm-drag--preview-hide)
      (setq cfwm-drag--preview (cfwm-drag--preview-make parent accent)))
    (unless (equal rect cfwm-drag--preview-rect)
      (let ((frame-resize-pixelwise t))
        (setq cfwm-drag--preview-rect rect)
        (set-frame-position cfwm-drag--preview (nth 0 rect) (nth 1 rect))
        (set-frame-size cfwm-drag--preview (nth 2 rect) (nth 3 rect) t)))
    (unless (equal (list side label) cfwm-drag--shown)
      (setq cfwm-drag--shown (list side label))
      (cfwm-drag--preview-label cfwm-drag--preview label))
    (when stale
      (raise-frame cfwm-drag--preview))
    (setq cfwm-drag--touch (float-time))
    (cfwm-drag--preview-watch)
    cfwm-drag--preview))

(defun cfwm-drag--preview-watch ()
  "Start the timer that removes a preview frame nothing refreshes.
The frame sits above the panes and takes their clicks, so it may never outlive
the drag that made it, however that drag ends."
  (unless (timerp cfwm-drag--keepalive)
    (setq cfwm-drag--keepalive
          (run-with-timer 0.5 0.5 #'cfwm-drag--preview-expire))))

(defun cfwm-drag--preview-expire ()
  "Remove the preview frame when no drag has refreshed it lately."
  (cond
   ((not (cfwm--live-frame-p cfwm-drag--preview))
    (when (timerp cfwm-drag--keepalive)
      (cancel-timer cfwm-drag--keepalive)
      (setq cfwm-drag--keepalive nil)))
   ((and (not cfwm-drag--active)
         (< 1.0 (- (float-time) cfwm-drag--touch)))
    (cfwm-drag--preview-hide))))

(defun cfwm-drag--preview-hide ()
  "Delete the preview frame and forget what it showed."
  (when (timerp cfwm-drag--keepalive)
    (cancel-timer cfwm-drag--keepalive)
    (setq cfwm-drag--keepalive nil))
  (when (cfwm--live-frame-p cfwm-drag--preview)
    (let ((frame cfwm-drag--preview))
      (setq cfwm-drag--preview nil)
      (ignore-errors (delete-frame frame t))))
  (setq cfwm-drag--preview nil
        cfwm-drag--preview-rect nil
        cfwm-drag--shown nil))

(defun cfwm-drag--forget ()
  "Drop every trace of the drag that just ended."
  (cfwm-drag--preview-hide)
  (setq cfwm-drag--hover nil
        cfwm-drag--active nil))


;;;; Hit testing

(defconst cfwm-drag--sides '(left right top bottom)
  "The four halves a drop can take.")

(defun cfwm-drag--pane-frames ()
  "Return the live visible pane frames sorted front-to-back by stacking order."
  (let ((frames (seq-filter (lambda (frame)
                              (and (cfwm--live-frame-p frame)
                                   (frame-visible-p frame)
                                   (frame-parameter frame 'cfwm-window-id)))
                            (frame-list))))
    (sort frames
          (lambda (a b)
            (let* ((ca (frame-parameter a 'cfwm-controller))
                   (cb (frame-parameter b 'cfwm-controller))
                   (ia (frame-parameter a 'cfwm-window-id))
                   (ib (frame-parameter b 'cfwm-window-id))
                   (pa (and ca (cl-position ia (cfwm--controller-stack ca))))
                   (pb (and cb (cl-position ib (cfwm--controller-stack cb)))))
              (< (or pa most-positive-fixnum)
                 (or pb most-positive-fixnum)))))))

(defun cfwm-drag--pointer-point (position)
  "Return POSITION, as `mouse-pixel-position' reports it, in parent pixels.
The window system reports the pointer relative to the frame under it; adding
that frame's own origin converts child-frame-local readings into the shared
parent coordinate space."
  (let ((frame (car position)))
    (when (and (framep frame) (cfwm--live-frame-p frame)
               (numberp (cadr position)) (numberp (cddr position)))
      (let ((origin (if (frame-parent frame)
                        (frame-position frame)
                      '(0 . 0))))
        (cons (+ (car origin) (cadr position))
              (+ (cdr origin) (cddr position)))))))

(defun cfwm-drag--pointer-pane ()
  "Return (CONTROLLER ID WINDOW SIDE) for the pane under the pointer, or nil."
  (let ((pt (cfwm-drag--pointer-point (mouse-pixel-position))))
    (when pt
      (cfwm-drag--pane-at (car pt) (cdr pt)))))

(defun cfwm-drag--pane-at (x y)
  "Return (CONTROLLER ID WINDOW SIDE) for the pane holding parent pixels X Y.
The panes are scanned here rather than asking the pointer which frame it is
over: that answer lags behind while the pointer crosses child frames, so it
keeps naming the pane the pointer has already left, and the half it reports
then belongs to a pane the user is not pointing at."
  (cl-loop for frame in (cfwm-drag--pane-frames)
           for position = (frame-position frame)
           for width = (frame-pixel-width frame)
           for height = (frame-pixel-height frame)
           for dx = (- x (car position))
           for dy = (- y (cdr position))
           when (and (>= dx 0) (< dx width) (>= dy 0) (< dy height))
           return (let ((window (cfwm--live-window frame)))
                    (when (window-live-p window)
                      (list (frame-parameter frame 'cfwm-controller)
                            (frame-parameter frame 'cfwm-window-id)
                            window
                            (cfwm-drag--half-at window dx dy))))))

(defun cfwm-drag--same-pane (a b)
  "Return non-nil when A and B name the same pane.
Pane ids travel through frame parameters and position events, so they are
compared as text: `eq' is false for two equal strings and would make every
guard against dragging a pane onto itself pass."
  (and a b (string= (format "%s" a) (format "%s" b))))

(defun cfwm-drag--title-of (controller id)
  "Return the title of pane ID in CONTROLLER, or nil."
  (let ((record (and controller (cfwm--window-record controller id))))
    (and record (cfwm--window-title record))))


;;;; Drag

(defun cfwm-drag--sample (dragged)
  "Show the preview for the half under the pointer, naming DRAGGED.
Motion events stop at a child frame's border, so the pointer's position is read
directly and the pane under it is found by scanning the panes."
  (let ((pane (cfwm-drag--pointer-pane)))
    (cond
     ((null pane)
      (cfwm-drag--preview-hide)
      (setq cfwm-drag--hover nil))
     ((cfwm-drag--same-pane (nth 1 pane) dragged)
      (cfwm-drag--preview-hide)
      (setq cfwm-drag--hover nil))
     (t
      (setq cfwm-drag--hover pane)
      (cfwm-drag--preview-show (nth 2 pane) (nth 3 pane)
                               (or (cfwm-drag--title-of (nth 0 pane) dragged)
                                   "pane"))))))

(defun cfwm-drag--release (dragged)
  "Split the pane the drag was over, putting DRAGGED on its half."
  (let* ((here (cfwm-drag--pointer-pane))
         (target (if (and here (not (cfwm-drag--same-pane (nth 1 here) dragged)))
                     here
                   cfwm-drag--hover)))
    (when (and target (nth 0 target) (nth 1 target) (nth 3 target)
               (not (cfwm-drag--same-pane (nth 1 target) dragged)))
      (childframe-wm-tree-drop (nth 0 target) dragged (nth 1 target) (nth 3 target)))))

(defun cfwm-drag--loop (dragged)
  "Follow the pointer until the drag of DRAGGED ends.
Returns `cancel' when cancelled with Escape or `C-g', else `release'."
  (let ((start (float-time))
        (stop nil))
    (cfwm-drag--sample dragged)
    (while (and (not stop) (< (- (float-time) start) cfwm-drag--timeout))
      (setq stop (cfwm-drag--wait-step cfwm-drag--poll-interval))
      (unless stop
        (cfwm-drag--sample dragged)))
    (or stop 'release)))

(defun cfwm-drag--move-loop (target &optional controller id)
  "Move TARGET's frame with the pointer until the drag ends.
TARGET may be a frame or an Emacs window.  The floating layout places panes
where the user put them, so a grip drag there slides the pane instead of
splitting one: the same gesture honours the active layout."
  (let* ((frame (cond ((framep target) target)
                      ((windowp target) (window-frame target))))
         (controller (or controller (and frame (frame-parameter frame 'cfwm-controller))))
         (id (or id (and frame (frame-parameter frame 'cfwm-window-id))))
         (record (and controller id (cfwm--window-record controller id)))
         (start-pt (cfwm-drag--pointer-point (mouse-pixel-position)))
         (start-pos (and frame (frame-position frame)))
         (area (and controller (cfwm--usable-area controller)))
         (min-x (if area (nth 0 area) 0))
         (min-y (if area (nth 1 area) 0))
         (max-x (if area (+ min-x (max 0 (- (nth 2 area) 48))) most-positive-fixnum))
         (max-y (if area (+ min-y (max 0 (- (nth 3 area) 28))) most-positive-fixnum))
         (start (float-time))
         (undo-pushed nil)
         (stop nil))
    (when (and (cfwm--live-frame-p frame) start-pos)
      (condition-case nil
          (while (and (not stop) (< (- (float-time) start) cfwm-drag--timeout))
            (setq stop (cfwm-drag--wait-step 0.02))
            (unless (eq stop 'cancel)
              (let ((pt (cfwm-drag--pointer-point (mouse-pixel-position))))
                (when (and pt start-pt)
                  (let ((left (min max-x (max min-x (+ (car start-pos) (- (car pt) (car start-pt))))))
                        (top (min max-y (max min-y (+ (cdr start-pos) (- (cdr pt) (cdr start-pt)))))))
                    (unless (equal (cons left top) (frame-position frame))
                      (unless undo-pushed
                        (setq undo-pushed t)
                        (when controller (cfwm--push-undo controller)))
                      (set-frame-position frame left top)
                      (when (cfwm--window-p record)
                        (setf (cfwm--window-saved record) nil
                              (cfwm--window-rect record)
                              (list left top
                                    (frame-pixel-width frame)
                                    (frame-pixel-height frame))))))))))
        (quit (setq stop 'cancel)))
      (when (and (eq stop 'cancel) undo-pushed)
        (if controller
            (ignore-errors (childframe-wm-undo controller))
          (set-frame-position frame (car start-pos) (cdr start-pos))
          (when (cfwm--window-p record)
            (setf (cfwm--window-rect record)
                  (list (car start-pos) (cdr start-pos)
                        (frame-pixel-width frame)
                        (frame-pixel-height frame)))))))
    id))

(defun cfwm-drag-pane (event)
  "Drag the pane whose title EVENT pressed, and split the half it lands on."
  (interactive "e")
  (let* ((start (event-start event))
         (target (posn-window start))
         (frame (cond ((window-live-p target) (window-frame target))
                      ((cfwm--live-frame-p target) target)))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (id (and frame (frame-parameter frame 'cfwm-window-id))))
    (when (and controller id (not cfwm-drag--active))
      (ignore-errors (childframe-wm-focus controller id))
      (setq cfwm-drag--active t)
      (unwind-protect
          (if (cfwm--window-floating-p controller (cfwm--window-record controller id))
              ;; floating pane: slide freely without altering the tiled tree
              (cfwm-drag--move-loop frame controller id)
            (condition-case nil
                (unless (eq (cfwm-drag--loop id) 'cancel)
                  (cfwm-drag--release id))
              (quit nil)))
        (cfwm-drag--forget))
      controller)))

;;;; Dragging a tab

(defun cfwm-drag--tab-line-hit (start)
  "Return `(KIND . TAB-ID)' from text properties at tab-line event START, or nil.
KIND is `grip', `overflow' or `tab'.  Using `posn-string' makes hit-testing
exact for any font, CJK title or DPI."
  (let* ((ps (posn-string start))
         (str (car-safe ps))
         (idx (cdr-safe ps)))
    (when (and (stringp str) (integerp idx) (>= idx 0) (< idx (length str)))
      (let ((kind (get-text-property idx 'cfwm-hit str)))
        (when kind
          (cons kind (when (eq kind 'tab)
                       (get-text-property idx 'cfwm-tab-id str))))))))

(defun cfwm-drag--strip-p (window y)
  "Return non-nil when Y in WINDOW is within the height of the `tab-line' strip."
  (< y (max (window-tab-line-height window)
            (frame-char-height (window-frame window)))))

(defun cfwm-drag--grip-p (window x y)
  "Return non-nil when (X . Y) in WINDOW is the strip's leading drag padding."
  (let* ((frame (window-frame window))
         (char (frame-char-width frame)))
    (and (cfwm-drag--strip-p window y)
         (< x (* char (string-width cfwm-title--lead))))))

(defun cfwm-drag--strip-tab (window x)
  "Return the tab id (or `overflow') at X on WINDOW's `tab-line' strip, or nil."
  (let* ((frame (window-frame window))
         (controller (frame-parameter frame 'cfwm-controller))
         (id (frame-parameter frame 'cfwm-window-id))
         (record (and controller id (cfwm--window-record controller id)))
         (hit (and record (cfwm-title--tab-at record x
                                              (window-total-width window) frame))))
    (if (consp hit) (car hit) hit)))

(defun cfwm-drag--pick-overflow-tab (controller id)
  "Prompt the user to switch to any tab of pane ID in CONTROLLER."
  (let* ((record (cfwm--window-record controller id))
         (frame (and record (cfwm--window-frame record)))
         (tabs (and record (cfwm--window-tabs record))))
    (when tabs
      (when (cfwm--live-frame-p frame)
        (select-frame-set-input-focus frame))
      (let* ((choices (cl-loop for tab in tabs
                               for idx from 1
                               collect (cons (format "%d: %s" idx (cfwm--tab-title tab))
                                             (cfwm--tab-id tab))))
             (chosen (completing-read "Switch to tab: " (mapcar #'car choices) nil t))
             (tab-id (cdr (assoc chosen choices))))
        (when tab-id
          (childframe-wm-tab-select controller id tab-id))))))

(defun cfwm-drag-tab-at (event controller pane tab)
  "Drag TAB of PANE, of CONTROLLER, from the press EVENT.
One press means both click and drag: a press that does not travel selects the
tab, and one that travels moves it."
  (interactive "e")
  (when (and tab controller pane (not cfwm-drag--active))
    (setq cfwm-drag--active t)
    (unwind-protect
        (let* ((start (event-start event))
               (window (posn-window start))
               (frame (window-frame window))
               (origin (if (frame-parent frame) (frame-position frame) '(0 . 0)))
               (edges (window-pixel-edges window))
               (at (posn-x-y start))
               (ptr (cfwm-drag--pointer-point (mouse-pixel-position)))
               (start-x (if ptr (car ptr) (+ (car origin) (nth 0 edges) (or (car at) 0))))
               (start-y (if ptr (cdr ptr) (+ (cdr origin) (nth 1 edges) (or (cdr at) 0))))
               (record (cfwm--window-record controller pane))
               (multi-tab (and record (cdr (cfwm--window-tabs record)) t))
               (result (cfwm-drag--tab-loop start-x start-y
                                            pane
                                            (or (cfwm--tab-title
                                                 (or (cfwm--window-tab record tab)
                                                     (cfwm--window-active record)))
                                                "tab")
                                            multi-tab))
               (target (nth 0 result))
               (moved (nth 1 result))
               (drop-pt (nth 2 result)))
          (cond
           ((eq target :cancel) nil)
           ((not moved)
            (childframe-wm-tab-select controller pane tab)
            (ignore-errors (childframe-wm-focus controller pane)))
           ((eq (car-safe target) :tabs)
            (childframe-wm-tab-move controller pane tab
                                    (nth 1 target) (nth 2 target) (nth 3 target)))
           ((eq (car-safe target) :content)
            (cfwm-drag--tab-split controller pane tab
                                  (nth 1 target) (nth 2 target) (nth 3 target)))
           ((null target)
            ;; dropped on empty space: pop the tab out into its own pane
            (cfwm-drag--tab-detach controller pane tab drop-pt))
           (t nil)))
      (cfwm-drag--preview-hide)
      (when (consp cfwm-title--pending)
        (let ((frame (car cfwm-title--pending)))
          (setq cfwm-title--pending nil)
          (when (cfwm--live-frame-p frame)
            (cfwm-surface--title-bar frame))))
      (setq cfwm-drag--active nil
            cfwm-drag--shown nil
            cfwm-drag--hover nil))))

(defun cfwm-drag--tab-target (x y)
  "Return where a tab dropped at parent pixels X Y would go.
`(:tabs CONTROLLER PANE INDEX)' when the pointer is on a pane's title row, which
means the tab joins that pane's strip at INDEX; `(:content CONTROLLER PANE
SIDE WINDOW)' when the pointer is over the body of a pane, which means a new
pane takes that half.  The title row is one line high, so it is tested first:
it is the precise target and the body is the forgiving one."
  (let* ((pane (cfwm-drag--pane-at x y))
         (controller (nth 0 pane))
         (id (nth 1 pane))
         (window (nth 2 pane)))
    (when (and controller id window (window-live-p window))
      (let* ((frame (window-frame window))
             (origin (frame-position frame))
             (edges (window-pixel-edges window))
             (dx (- x (car origin) (nth 0 edges)))
             (dy (- y (cdr origin) (nth 1 edges)))
             (line (max (window-tab-line-height window)
                        (frame-char-height frame))))
        (if (and (>= dy 0) (< dy line))
            (let* ((record (cfwm--window-record controller id))
                   (hit (and record
                             (cfwm-title--tab-at record dx
                                                 (window-total-width window) frame)))
                   (lead-px (* (frame-char-width frame)
                               (string-width cfwm-title--lead))))
              (list :tabs controller id
                    (cond
                     ((consp hit) (cdr hit))
                     ((< dx lead-px) 0)
                     (t (length (cfwm--window-tabs record))))))
          (list :content controller id
                (cfwm-drag--half-at window (- x (car origin)) (- y (cdr origin)))
                window))))))

(defun cfwm-drag--clamp-floating-rect (controller x y w h)
  "Return a floating `(rect X Y W H)' clamped inside CONTROLLER's usable area."
  (let* ((area (cfwm--usable-area controller))
         (ax (nth 0 area))
         (ay (nth 1 area))
         (aw (nth 2 area))
         (ah (nth 3 area))
         (fw (min w (max 120 aw)))
         (fh (min h (max 80 ah)))
         (fx (min (+ ax (max 0 (- aw 48))) (max ax x)))
         (fy (min (+ ay (max 0 (- ah 28))) (max ay y))))
    (list 'rect fx fy fw fh)))

(defun cfwm-drag--tab-detach (controller pane tab &optional point)
  "Open TAB of PANE as a new standalone pane in CONTROLLER.
When POINT is `(X . Y)' and layout is `floating', place the pane at POINT."
  (let* ((source (cfwm--window-record controller pane))
         (record (and source (cfwm--window-tab source tab)))
         (floating (cfwm--window-floating-p controller source)))
    (when (and record (cdr (cfwm--window-tabs source)))
      (cfwm--push-undo controller)
      (let* ((intent (when (and point floating)
                       (cfwm-drag--clamp-floating-rect
                        controller (car point) (cdr point) 640 360)))
             (new-id (childframe-wm-open controller
                                         :title (cfwm--tab-title record)
                                         :buffer (cfwm--tab-buffer record)
                                         :floating (and floating
                                                        (eq (cfwm--controller-layout controller) 'tiled))
                                         :intent intent)))
        (cfwm--tab-remove source tab)
        (cfwm--tab-show source controller)
        (childframe-wm-retile controller)
        new-id))))

(defun cfwm-drag--tab-split (source-controller source-pane tab
                                               &optional target-controller target-pane side)
  "Move TAB out of SOURCE-PANE into a new pane on SIDE of TARGET-PANE.
When TARGET-CONTROLLER is nil, defaults to SOURCE-CONTROLLER; when TARGET-PANE
is nil, defaults to SOURCE-PANE (or the 4-argument form where TARGET-CONTROLLER
is actually SIDE)."
  ;; Backward compatibility if called as (cfwm-drag--tab-split ctrl pane tab side)
  (when (and (memq target-controller cfwm-drag--sides)
             (null target-pane) (null side))
    (setq side target-controller
          target-controller source-controller
          target-pane source-pane))
  (let* ((target-controller (or target-controller source-controller))
         (target-pane (or target-pane source-pane))
         (source (cfwm--window-record source-controller source-pane))
         (record (and source (cfwm--window-tab source tab)))
         (last (and source (null (cdr (cfwm--window-tabs source))))))
    (when (and record (not (and last (eq source-controller target-controller)
                                (eq source-pane target-pane))))
      (cfwm--push-undo target-controller)
      (if (eq (cfwm--controller-layout target-controller) 'floating)
          (let* ((target-rec (cfwm--window-record target-controller target-pane))
                 (trect (and target-rec (cfwm--window-rect target-rec)))
                 (intent (when trect
                           (let* ((tx (nth 0 trect))
                                  (ty (nth 1 trect))
                                  (tw (nth 2 trect))
                                  (th (nth 3 trect))
                                  (half (pcase side
                                          ('left (list tx ty (/ tw 2) th))
                                          ('right (list (+ tx (/ tw 2)) ty (- tw (/ tw 2)) th))
                                          ('top (list tx ty tw (/ th 2)))
                                          ('bottom (list tx (+ ty (/ th 2)) tw (- th (/ th 2))))
                                          (_ trect))))
                             (cfwm-drag--clamp-floating-rect
                              target-controller
                              (nth 0 half) (nth 1 half) (nth 2 half) (nth 3 half)))))
                 (new-id (childframe-wm-open target-controller
                                             :title (cfwm--tab-title record)
                                             :buffer (cfwm--tab-buffer record)
                                             :intent intent)))
            (if last
                (let ((cfwm--suppress-undo t))
                  (ignore-errors (childframe-wm-close source-controller source-pane)))
              (cfwm--tab-remove source tab)
              (cfwm--tab-show source source-controller))
            new-id)
        (let* ((old-ids (mapcar #'cfwm--window-id (cfwm--layout-windows target-controller)))
               (base-tree (or (cfwm--controller-tree target-controller)
                              (cfwm-tree--build old-ids))))
          (cfwm--ensure-tiled-layout target-controller)
          (let ((new-id (childframe-wm-open target-controller
                                            :title (cfwm--tab-title record)
                                            :buffer (cfwm--tab-buffer record))))
            (if last
                (let ((cfwm--suppress-undo t))
                  (ignore-errors (childframe-wm-close source-controller source-pane)))
              (cfwm--tab-remove source tab)
              (cfwm--tab-show source source-controller))
            (let* ((trimmed (if (and last (eq source-controller target-controller))
                                (cfwm-tree--without base-tree source-pane)
                              base-tree))
                   (tree (or trimmed
                             (cfwm-tree--build
                              (mapcar #'cfwm--window-id
                                      (cfwm--layout-windows target-controller)))))
                   (placed (cfwm-tree--split-at tree target-pane new-id side))
                   (axis (if (memq side '(left right)) 'h 'v)))
              (when placed
                (cfwm--set-controller-tree target-controller
                                           (cfwm-tree--balance-axis placed axis)
                                           t))
              (childframe-wm-retile target-controller)
              new-id)))))))

(defun cfwm-drag--tab-pending (target)
  "Mark where a drop of TARGET's kind would insert the tab, or clear it.
Only a title row has an insertion point; anywhere else the marker goes away."
  (let* ((old-frame (car-safe cfwm-title--pending))
         (wanted (and (eq (car-safe target) :tabs)
                      (let ((rec (cfwm--window-record (nth 1 target) (nth 2 target))))
                        (and rec
                             (cons (cfwm--window-frame rec) (nth 3 target)))))))
    (unless (equal cfwm-title--pending wanted)
      (setq cfwm-title--pending wanted)
      ;; redraw both the frame that lost the marker and the frame that gained it
      (dolist (frame (delete-dups (delq nil (list old-frame (car-safe wanted)))))
        (when (cfwm--live-frame-p frame)
          (cfwm-surface--title-bar frame))))))

(defun cfwm-drag--tab-feedback (target dragged label &optional allow-self)
  "Show where dropping LABEL at TARGET would put it.
A title row takes an insertion bar, because the drop inserts between chips and a
half-area tint cannot say which side.  A body takes the same tinted half a pane
drag shows, because the question there is which half of that pane.  When
ALLOW-SELF is non-nil (dragging a tab out of a multi-tab pane), hovering its
own body also shows the split preview so feedback matches the drop action."
  (cfwm-drag--tab-pending target)
  (if (and (eq (car-safe target) :content)
           (nth 4 target)
           (or allow-self
               (not (cfwm-drag--same-pane (nth 2 target) dragged))))
      (cfwm-drag--preview-show (nth 4 target) (nth 3 target) label)
    (cfwm-drag--preview-hide)))

(defun cfwm-drag--tab-loop (start-x start-y dragged label &optional allow-self)
  "Follow the pointer from START-X START-Y and return (TARGET MOVED POINT).
START-X and START-Y are in parent pixels.  DRAGGED is the pane it came from and
LABEL names the tab.  ALLOW-SELF permits splitting DRAGGED's own body when it
has multiple tabs.  MOVED says whether the pointer travelled far enough to mean
a drag rather than a click, which is how one press can do both."
  (let ((start (float-time))
        (stop nil)
        (hover nil)
        (last-pt nil)
        (moved nil))
    (condition-case nil
        (while (and (not stop) (< (- (float-time) start) cfwm-drag--timeout))
          (let ((pt (cfwm-drag--pointer-point (mouse-pixel-position))))
            (when pt
              (setq last-pt pt)
              (let* ((sx (car pt))
                     (sy (cdr pt))
                     (target (cfwm-drag--tab-target sx sy)))
                (setq hover target)
                (when (> (+ (abs (- sx start-x)) (abs (- sy start-y))) 8)
                  (setq moved t))
                (when moved
                  (cfwm-drag--tab-feedback target dragged label allow-self)))))
          (setq stop (cfwm-drag--wait-step 0.025)))
      (quit (setq stop 'cancel)))
    (if (eq stop 'cancel)
        (list :cancel nil last-pt)
      ;; sample one last time at release position so quick drags land accurately
      (let ((pt (cfwm-drag--pointer-point (mouse-pixel-position))))
        (when pt
          (setq last-pt pt
                hover (cfwm-drag--tab-target (car pt) (cdr pt)))
          (when (> (+ (abs (- (car pt) start-x)) (abs (- (cdr pt) start-y))) 8)
            (setq moved t))))
      (list hover moved last-pt))))

;;;; Resize

(defvar cfwm-drag--trace nil
  "The last drag samples: what the pointer said and what was asked of it.
A drag that does nothing looks the same from the outside on every platform, so
the samples are kept where a user can show them.")

(defun cfwm-drag--note (entry)
  "Keep ENTRY in the drag trace, newest first."
  (setq cfwm-drag--trace (cons entry (seq-take cfwm-drag--trace 20))))

(defun cfwm-drag--resize-loop (window id sides)
  "Follow the pointer until the button is released, resizing pane ID by SIDES.
Every sample says where the boundary belongs, not how far it moved: a lost or
coalesced sample then costs nothing, because the next one places the boundary
from the pointer again.  `cfwm-drag--wait-step' uses `read-event' with a
bounded timeout so quick clicks, double-clicks, Escape and `C-g' never hang;
cancelling with Escape or `C-g' reverts the drag cleanly."
  (let* ((frame (cond ((framep window) window)
                      ((window-live-p window) (window-frame window))))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (sides (if (listp sides) sides (list sides)))
         (start-pt (cfwm-drag--pointer-point (mouse-pixel-position)))
         (started (float-time))
         (undo-pushed nil)
         (moved nil)
         (stop nil))
    (when controller
      (setq cfwm-drag--active t)
      (unwind-protect
          (progn
            (condition-case nil
                (while (and (not stop)
                            (< (- (float-time) started) cfwm-drag--timeout))
                  (setq stop (cfwm-drag--wait-step 0.02))
                  (when stop
                    (cfwm-drag--note (list :release stop)))
                  (unless (eq stop 'cancel)
                    (let ((point (cfwm-drag--pointer-point (mouse-pixel-position))))
                      (when point
                        (when (or moved
                                  (null start-pt)
                                  (> (+ (abs (- (car point) (car start-pt)))
                                        (abs (- (cdr point) (cdr start-pt))))
                                     2))
                          (setq moved t)
                          (unless undo-pushed
                            (setq undo-pushed t)
                            (cfwm--push-undo controller))
                          (cfwm-drag--note (list :point point :sides sides))
                          (childframe-wm-resize-to controller id sides point))))))
              (quit (setq stop 'cancel)))
            (when (and (eq stop 'cancel) undo-pushed)
              (ignore-errors (childframe-wm-undo controller))))
        (setq cfwm-drag--active nil)))))

(defun cfwm-drag--mat-seam-at (controller x y)
  "Return (FRAME ID SIDES) for the nearest interior seam at parent X Y, or nil.
Lets the user grab the visible gutter between two tiled panes directly on the
mat frame instead of aiming at a 1-pixel frame border."
  (when (and controller (eq (cfwm--controller-layout controller) 'tiled))
    (let* ((reach (+ (max 8 (or childframe-wm-tile-gap 8)) 8))
           (best-v nil) (best-vd reach)
           (best-h nil) (best-hd reach))
      (dolist (win (cfwm--layout-windows controller))
        (let* ((id (cfwm--window-id win))
               (frame (cfwm--window-frame win))
               (rect (cfwm--window-rect win))
               (l (nth 0 rect)) (top (nth 1 rect))
               (r (+ l (nth 2 rect))) (b (+ top (nth 3 rect))))
          (when rect
            ;; vertical seams (left/right edges)
            (when (and (>= y (- top reach)) (<= y (+ b reach)))
              (dolist (pair (list (cons 'left l) (cons 'right r)))
                (let ((d (abs (- x (cdr pair)))))
                  (when (and (< d best-vd) (cfwm--has-seam-p controller id (car pair)))
                    (setq best-vd d best-v (list frame id (car pair)))))))
            ;; horizontal seams (top/bottom edges)
            (when (and (>= x (- l reach)) (<= x (+ r reach)))
              (dolist (pair (list (cons 'top top) (cons 'bottom b)))
                (let ((d (abs (- y (cdr pair)))))
                  (when (and (< d best-hd) (cfwm--has-seam-p controller id (car pair)))
                    (setq best-hd d best-h (list frame id (car pair))))))))))
      (cond
       ((and best-v best-h (eq (nth 1 best-v) (nth 1 best-h)))
        (list (nth 0 best-v) (nth 1 best-v) (list (nth 2 best-v) (nth 2 best-h))))
       ((and best-v best-h)
        ;; At a 4-way corner intersection, prefer combining both axes on the
        ;; closer pane if it owns both interior seams.
        (let ((v-id (nth 1 best-v)) (v-side (nth 2 best-v))
              (h-id (nth 1 best-h)) (h-side (nth 2 best-h)))
          (cond
           ((cfwm--has-seam-p controller v-id h-side)
            (list (nth 0 best-v) v-id (list v-side h-side)))
           ((cfwm--has-seam-p controller h-id v-side)
            (list (nth 0 best-h) h-id (list v-side h-side)))
           ((<= best-vd best-hd)
            (list (nth 0 best-v) v-id (list v-side)))
           (t
            (list (nth 0 best-h) h-id (list h-side))))))
       (best-v (list (nth 0 best-v) (nth 1 best-v) (list (nth 2 best-v))))
       (best-h (list (nth 0 best-h) (nth 1 best-h) (list (nth 2 best-h))))))))

(defun cfwm-drag--mat-press (event)
  "Handle a mouse press on the mat gutter by resizing the nearest interior seam."
  (interactive "e")
  (when (not cfwm-drag--active)
    (let* ((start (event-start event))
           (target (posn-window start))
           (mat (cond ((window-live-p target) (window-frame target))
                      ((cfwm--live-frame-p target) target)))
           (parent (and (cfwm--live-frame-p mat) (frame-parent mat)))
           (controller (and (cfwm--live-frame-p parent)
                            (frame-parameter parent 'cfwm-controller)))
           (pt (or (cfwm-drag--pointer-point (mouse-pixel-position))
                   (let ((xy (posn-x-y start))
                         (pos (and (cfwm--live-frame-p mat) (frame-position mat))))
                     (when (and xy pos)
                       (cons (+ (car pos) (car xy))
                             (+ (cdr pos) (cdr xy)))))))
           (hit (and controller pt
                     (cfwm-drag--mat-seam-at controller (car pt) (cdr pt)))))
      (when (and hit (cfwm--live-frame-p (nth 0 hit)))
        (cfwm-drag--resize-loop (nth 0 hit) (nth 1 hit) (nth 2 hit))))))

(defconst cfwm-drag--edge-zone 6
  "How close to a pane's border a press has to land to move that boundary.")

(defun cfwm-drag--outer-area-p (area)
  "Return non-nil when posn AREA is a frame border, corner, fringe or margin."
  (memq area '(left-edge right-edge top-edge bottom-edge
               top-left-corner top-right-corner
               bottom-left-corner bottom-right-corner
               left-fringe right-fringe
               left-margin right-margin)))

(defun cfwm-drag--border-sides (start)
  "Return the pane borders START lands on, or nil.
Handles frame edges, corners, left/right fringes and margins without stealing
clicks from the title strip's tabs."
  (let* ((area (posn-area start))
         (target (posn-window start))
         (window (cond ((window-live-p target) target)
                       ((cfwm--live-frame-p target) (cfwm--live-window target))))
         (position (posn-x-y start)))
    (pcase area
      ('left-edge '(left))
      ('right-edge '(right))
      ('top-edge '(top))
      ('bottom-edge '(bottom))
      ('top-left-corner '(left top))
      ('top-right-corner '(right top))
      ('bottom-left-corner '(left bottom))
      ('bottom-right-corner '(right bottom))
      ('tab-line nil)
      ((or 'left-fringe 'right-fringe 'left-margin 'right-margin)
       (let* ((side (if (memq area '(left-fringe left-margin)) 'left 'right))
              (y (and position (cdr position)))
              (height (and (window-live-p window) (window-body-height window t))))
         (delq nil (list side
                         (when (and y (<= y 4)) 'top)
                         (when (and y height (>= y (- height 8))) 'bottom)))))
      (_
       (when (and (cfwm--live-frame-p target) position)
         (let ((x (car position))
               (y (cdr position))
               (width (frame-pixel-width target))
               (height (frame-pixel-height target))
               (zone cfwm-drag--edge-zone))
           (delq nil (list (when (<= x zone) 'left)
                           (when (>= x (- width zone 1)) 'right)
                           (when (<= y zone) 'top)
                           (when (>= y (- height zone 1)) 'bottom)))))))))

(defun cfwm-drag--press-intent (sides strip grip tab tabs &optional button outer-edge)
  "Return what a press means, from what lies under it.
SIDES are the borders it touched, STRIP and GRIP say whether it landed on the
pane's row and its handle, TAB is the chip (or `overflow') under it, TABS how
many chips the pane has, BUTTON is `mouse-1' or `mouse-2', and OUTER-EDGE says
the click hit a frame edge, corner or margin.  The answer is `resize', `pane',
`tab', `overflow' or `body'."
  (cond
   ((and outer-edge sides (not (eq button 'mouse-2))) 'resize)
   ((and strip (eq tab 'overflow)) 'overflow)
   ((and strip tab (eq button 'mouse-2)) 'tab)
   ((and strip grip (not (eq button 'mouse-2))) 'pane)
   ((and strip tab (not (eq button 'mouse-2)))
    (if (> (or tabs 1) 1) 'tab 'pane))
   ((and sides (not (eq button 'mouse-2))) 'resize)
   ((not strip) 'body)
   (t 'pane)))

(defun cfwm-drag--fallback-mouse (event)
  "Invoke the buffer's ordinary mouse binding for EVENT without pane mode."
  (let* ((start (event-start event))
         (area (posn-area start))
         (target (posn-window start))
         (buffer (and (window-live-p target) (window-buffer target)))
         (ev-type (car event))
         (key (if area (vector area ev-type) (vector ev-type)))
         (pos (and (window-live-p target) (posn-point start)))
         (cmd (if (buffer-live-p buffer)
                  (with-current-buffer buffer
                    (let ((cfwm-surface--pane-mode nil)
                          (childframe-wm-mode nil))
                      (key-binding key nil t pos)))
                (let ((cfwm-surface--pane-mode nil)
                      (childframe-wm-mode nil))
                  (key-binding key nil t)))))
    (cond
     ((and (commandp cmd)
           (not (memq cmd '(cfwm-drag--press cfwm-drag--mouse-2-up cfwm-drag--tab-line-up))))
      (call-interactively cmd))
     ((and (null area) (eq ev-type 'mouse-2))
      (when (fboundp 'mouse-yank-primary)
        (mouse-yank-primary event)))
     ((and (null area) (eq ev-type 'down-mouse-1))
      (mouse-drag-region event)))))

(defun cfwm-drag--tab-line-up (event)
  "Consume `mouse-1' release on a pane's `tab-line', else fall back."
  (interactive "e")
  (let* ((target (posn-window (event-start event)))
         (frame (cond ((window-live-p target) (window-frame target))
                      ((cfwm--live-frame-p target) target))))
    (unless (and frame (frame-parameter frame 'cfwm-window-id))
      (cfwm-drag--fallback-mouse event))))

(defun cfwm-drag--mouse-2-up (event)
  "Ignore the release of a middle-click that closed a tab, else fall back."
  (interactive "e")
  (if cfwm-drag--consumed-mouse-2
      (setq cfwm-drag--consumed-mouse-2 nil)
    (let* ((target (posn-window (event-start event)))
           (frame (cond ((window-live-p target) (window-frame target))
                        ((cfwm--live-frame-p target) target))))
      (unless (and frame (frame-parameter frame 'cfwm-window-id)
                   (eq (posn-area (event-start event)) 'tab-line))
        (cfwm-drag--fallback-mouse event)))))

(defun cfwm-drag--press (event)
  "Answer a press on a pane's `tab-line' or border, deciding what was hit.
A press outside a pane frame falls straight through to the ordinary binding.
On a pane: an edge, margin or corner starts a resize; on `tab-line', a chip
selects/drags (or middle-clicks to close) that tab, `+N' opens the tab picker,
and the grip or blank bar drags the pane."
  (interactive "e")
  (let* ((start (event-start event))
         (area (posn-area start))
         (target (posn-window start))
         (frame (cond ((window-live-p target) (window-frame target))
                      ((cfwm--live-frame-p target) target)))
         (window (cond ((window-live-p target) target)
                       ((cfwm--live-frame-p frame) (cfwm--live-window frame))))
         (position (posn-x-y start))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (id (and frame (frame-parameter frame 'cfwm-window-id))))
    (if (not (and controller id (window-live-p window)))
        (cfwm-drag--fallback-mouse event)
      (let* ((record (cfwm--window-record controller id))
             (button (event-basic-type event))
             (outer-edge (cfwm-drag--outer-area-p area))
             (sides (and id (cfwm-drag--border-sides start)))
             (strip (eq area 'tab-line))
             (prop-hit (and strip (cfwm-drag--tab-line-hit start)))
             (grip (cond
                    ((memq (car-safe prop-hit) '(grip bar)) t)
                    ((and strip (null prop-hit) position)
                     (cfwm-drag--grip-p window (car position) (cdr position)))))
             (tab (cond
                   ((eq (car-safe prop-hit) 'overflow) 'overflow)
                   ((eq (car-safe prop-hit) 'tab) (cdr prop-hit))
                   ((and record strip (null prop-hit) (not grip) position)
                    (cfwm-drag--strip-tab window (car position)))))
             (tabs (and record (length (cfwm--window-tabs record))))
             (intent (cfwm-drag--press-intent sides strip grip tab tabs button outer-edge)))
        (pcase intent
          ('overflow
           ;; Drain the matching mouse-up before opening `completing-read' so
           ;; the release cannot steal focus back from the minibuffer popup.
           (let ((t0 (float-time)))
             (while (and (< (- (float-time) t0) 0.5)
                         (not (cfwm-drag--wait-step 0.02)))))
           (run-at-time 0 nil #'cfwm-drag--pick-overflow-tab controller id))
          ('resize (cfwm-drag-resize event id sides))
          ('tab (if (eq button 'mouse-2)
                    (progn
                      (setq cfwm-drag--consumed-mouse-2 t)
                      (childframe-wm-tab-close controller id tab))
                  (cfwm-drag-tab-at event controller id tab)))
          ('pane (if (eq button 'mouse-2)
                     (cfwm-drag--fallback-mouse event)
                   (cfwm-drag-pane event)))
          (_ (cfwm-drag--fallback-mouse event)))))))

(defun cfwm-drag-resize (event id sides)
  "Move the boundary at SIDES of the pane EVENT pressed.
SIDES is a list: one edge, or two for a corner."
  (interactive "e")
  (let* ((start (event-start event))
         (target (posn-window start))
         (window (cond ((window-live-p target) target)
                       ((cfwm--live-frame-p target) (cfwm--live-window target)))))
    (when (and (window-live-p window) (not cfwm-drag--active))
      (cfwm-drag--resize-loop window id sides))))


(provide 'childframe-wm-drag)
;;; childframe-wm-drag.el ends here
