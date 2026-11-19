;;; childframe-wm-drag.el --- Drag a pane onto half of another -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: moving a pane by its title, and moving the split at a pane edge.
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

(declare-function cfwm--window-record "childframe-wm" (controller id))
(declare-function cfwm--window-title "childframe-wm-record" (window))
(declare-function cfwm--window-id "childframe-wm-record" (window))
(declare-function cfwm--window-tabs "childframe-wm-record" (window))
(declare-function cfwm--window-tab "childframe-wm-record" (window &optional id))
(declare-function cfwm--window-active-tab "childframe-wm-record" (window))
(declare-function cfwm--tab-id "childframe-wm-record" (tab))
(declare-function cfwm--tab-title "childframe-wm-record" (tab))
(declare-function cfwm--tab-buffer "childframe-wm-record" (tab))
(declare-function cfwm--tab-remove "childframe-wm-record" (window id))
(declare-function cfwm--tab-show "childframe-wm" (window &optional controller))
(declare-function cfwm-title--tab-at "childframe-wm-title" (pane x))
(declare-function cfwm--window-frame "childframe-wm-record" (window))
(declare-function cfwm-surface--title-bar "childframe-wm-surface" (&optional frame))
(defvar cfwm-title--pending)
(declare-function childframe-wm-open "childframe-wm" (&rest args))
(declare-function childframe-wm-close "childframe-wm" (controller id))
(declare-function cfwm--visible-windows "childframe-wm" (controller))
(declare-function childframe-wm-tab-select "childframe-wm" (controller id tab-id))
(declare-function childframe-wm-tab-move "childframe-wm"
                  (from-controller from-id tab-id to-controller to-id index))
(declare-function cfwm--controller-tree "childframe-wm" (controller))
(declare-function cfwm--controller-tree-locked "childframe-wm" (controller))
(declare-function cfwm--controller-layout "childframe-wm" (controller))
(declare-function cfwm--window-rect "childframe-wm-record" (window))
(declare-function childframe-wm-retile "childframe-wm" (controller))
(declare-function childframe-wm-resize-edge "childframe-wm"
                  (controller id edge pixels))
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
  "The (PANE-ID . SIDE) the preview frame currently shows.")

(defvar cfwm-drag--hover nil
  "The (CONTROLLER ID SIDE) the pointer was last over, or nil.
A release that arrives with no pane under it lands here, because this is the
half the user was looking at.")

(defvar cfwm-drag--touch 0
  "The time of the last pointer sample, read by the preview's keepalive.")

(defvar cfwm-drag--keepalive nil
  "Timer that removes the preview frame once the drag that made it stopped.")

(defvar cfwm-drag--accent-cache nil
  "Cons of the frame and the accent colour chosen for it.")


;;;; Colour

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
  (let* ((frame (make-frame (list (cons 'parent-frame parent)
                                  (cons 'cfwm-role 'preview)
                                  (cons 'undecorated t)
                                  (cons 'no-accept-focus t)
                                  (cons 'no-focus-on-map t)
                                  (cons 'skip-taskbar t)
                                  (cons 'tab-bar-lines 0)
                                  (cons 'tab-line-lines 0)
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
         (columns (max 1 (- (window-body-width (frame-root-window frame)) 2))))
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
         (stale (not (and (frame-live-p cfwm-drag--preview)
                          (eq (frame-parent cfwm-drag--preview) parent))))
         (rect (cfwm-drag--half-rect window side)))
    (when stale
      (cfwm-drag--preview-hide)
      (setq cfwm-drag--preview (cfwm-drag--preview-make parent accent)))
    (unless (equal rect cfwm-drag--preview-rect)
      (setq cfwm-drag--preview-rect rect)
      (set-frame-position cfwm-drag--preview (nth 0 rect) (nth 1 rect))
      (set-frame-size cfwm-drag--preview (nth 2 rect) (nth 3 rect) t))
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
   ((not (frame-live-p cfwm-drag--preview))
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
  (when (frame-live-p cfwm-drag--preview)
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
  "Return the live pane frames of every controller on this display."
  (seq-filter (lambda (frame)
                (and (frame-live-p frame)
                     (frame-parameter frame 'cfwm-window-id)))
              (frame-list)))

(defun cfwm-drag--pointer-pane ()
  "Return (CONTROLLER ID WINDOW SIDE) for the pane under the pointer, or nil.
`mouse-pixel-position' reports the frame the pointer is over and the position
inside that frame, not a screen position, so the frame's own origin is added
back before the panes are scanned.  The frame it names can trail the pointer by
one sample while it crosses child frames; that costs one poll interval, where
subtracting an origin from an already frame-relative position would put the
pointer in the wrong pane."
  (let* ((reading (mouse-pixel-position))
         (frame (car reading))
         (x (cadr reading))
         (y (cddr reading)))
    (when (and (framep frame) (numberp x) (numberp y))
      (let ((origin (frame-position frame)))
        (cfwm-drag--pane-at (+ (car origin) x) (+ (cdr origin) y))))))

(defun cfwm-drag--pane-at (x y)
  "Return (CONTROLLER ID WINDOW SIDE) for the pane holding screen pixels X Y.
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
           return (let ((window (frame-root-window frame)))
                    (list (frame-parameter frame 'cfwm-controller)
                          (frame-parameter frame 'cfwm-window-id)
                          window
                          (cfwm-drag--half-at window dx dy)))))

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
      (setq cfwm-drag--hover (list (nth 0 pane) (nth 1 pane) (nth 3 pane)))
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
`sit-for' is what lets redisplay, timers and arriving input run, and the events
that arrive are only inspected for the release that ends the drag."
  (let ((start (float-time))
        (finished nil))
    (cfwm-drag--sample dragged)
    (while (and (not finished) (< (- (float-time) start) cfwm-drag--timeout))
      (sit-for cfwm-drag--poll-interval)
      (cfwm-drag--sample dragged)
      (when (input-pending-p)
        (let ((event (read-event)))
          (when (or (and (consp event)
                         (memq (car event)
                               '(mouse-1 drag-mouse-1 mouse-2 mouse-3)))
                    (and (numberp event) (memq event (list 27 7))))
            (setq finished t)))))))

(defun cfwm-drag--move-loop (window)
  "Move WINDOW's frame with the pointer until the drag ends.
The floating layout places panes where the user put them, so a grip drag there
slides the pane instead of splitting one: the same gesture has to do what the
current layout can honour."
  (let* ((frame (window-frame window))
         (grab (mouse-pixel-position))
         (gx (or (cadr grab) 0))
         (gy (or (cddr grab) 0))
         (start (float-time))
         (finished nil))
    (while (and (not finished) (< (- (float-time) start) cfwm-drag--timeout))
      (sit-for cfwm-drag--poll-interval)
      (let* ((reading (mouse-pixel-position))
             (at (car reading))
             (x (cadr reading))
             (y (cddr reading)))
        (when (and (framep at) (numberp x) (numberp y))
          (let* ((origin (frame-position at))
                 (left (- (+ (car origin) x) gx))
                 (top (- (+ (cdr origin) y) gy)))
            (set-frame-position frame left top)
            (setf (cfwm--window-rect window)
                  (list left top
                        (frame-pixel-width frame)
                        (frame-pixel-height frame))))))
      (when (input-pending-p)
        (let ((event (read-event)))
          (when (or (and (consp event)
                         (memq (car event) '(mouse-1 drag-mouse-1 mouse-2 mouse-3)))
                    (and (numberp event) (memq event (list 27 7))))
            (setq finished t)))))
    (cfwm--window-id window)))

(defun cfwm-drag-pane (event)
  "Drag the pane whose title EVENT pressed, and split the half it lands on."
  (interactive "e")
  (let* ((start (event-start event))
         (window (posn-window start))
         (pane (and (window-live-p window)
                    (let ((frame (window-frame window)))
                      (when (frame-parameter frame 'cfwm-window-id)
                        (cons (frame-parameter frame 'cfwm-controller)
                              (frame-parameter frame 'cfwm-window-id)))))))
    (when (and pane (not cfwm-drag--active))
      (setq cfwm-drag--active t)
      (unwind-protect
          (if (eq (cfwm--controller-layout
                   (frame-parameter (selected-frame) 'cfwm-controller))
                  'floating)
              ;; floating: slide the pane, there is no arrangement to split
              (cfwm-drag--move-loop (frame-root-window (window-frame window)))
            (cfwm-drag--loop (cdr pane))
            (cfwm-drag--release (cdr pane)))
        (cfwm-drag--forget))
      (car pane))))

;;;; Dragging a tab

(defun cfwm-drag--tab-press (event)
  "Return (CONTROLLER PANE TAB) for the tab EVENT pressed, or nil."
  (let* ((start (event-start event))
         (window (posn-window start))
         (string (car (posn-string start)))
         (index (cdr (posn-string start)))
         (tab (and (stringp string) (get-text-property index 'cfwm-tab-id string)))
         (frame (and (window-live-p window) (window-frame window)))
         (controller (and frame (frame-parameter frame 'cfwm-controller)))
         (pane (and frame (frame-parameter frame 'cfwm-window-id))))
    (when (and tab controller pane)
      (list controller pane tab))))

(defun cfwm-drag--tab-target (x y)
  "Return where a tab dropped at screen pixels X Y would go.
`(:tabs CONTROLLER PANE INDEX)' when the pointer is on a pane's title row, which
means the tab joins that pane's strip at INDEX; `(:content CONTROLLER PANE
SIDE)' when the pointer is over the body of a pane, which means a new pane takes
that half.  The title row is one line high, so it is tested first: it is the
precise target and the body is the forgiving one."
  (let* ((pane (cfwm-drag--pane-at x y))
         (controller (nth 0 pane))
         (id (nth 1 pane))
         (window (nth 2 pane)))
    (when (and controller id window)
      (let* ((frame (window-frame window))
             (origin (frame-position frame))
             (dy (- y (cdr origin)))
             (dx (- x (car origin)))
             (line (frame-char-height frame)))
        (if (< dy line)
            (let ((hit (cfwm-title--tab-at (cfwm--window-record controller id) dx)))
              (list :tabs controller id (if hit (cdr hit) 99)))
          (list :content controller id (cfwm-drag--half-at window dx dy) window))))))

(defun cfwm-drag--tab-split (controller pane tab side)
  "Move TAB out of PANE and show it in a new pane on SIDE of PANE."
  (let* ((source (cfwm--window-record controller pane))
         (record (and source (cfwm--window-tab source tab))))
    (when record
      (let* ((new-id (childframe-wm-open controller
                                         :title (cfwm--tab-title record)
                                         :buffer (cfwm--tab-buffer record)))
             (target (cfwm--window-record controller new-id)))
        (when (and target (cdr (cfwm--window-tabs source)))
          (cfwm--tab-remove source tab)
          (cfwm--tab-show source controller))
        (let* ((ids (mapcar #'cfwm--window-id (cfwm--visible-windows controller)))
               (tree (or (cfwm--controller-tree controller) (cfwm-tree--build ids)))
               (placed (cfwm-tree--split-at tree pane new-id side)))
          (when placed
            (setf (cfwm--controller-tree controller) (cfwm-tree--balance placed)
                  (cfwm--controller-tree-locked controller) t))
          (childframe-wm-retile controller)
          new-id)))))

(defun cfwm-drag--tab-pending (target)
  "Mark where a drop of TARGET's kind would insert the tab, or clear it.
Only a title row has an insertion point; anywhere else the marker goes away."
  (let* ((wanted (and (eq (car-safe target) :tabs)
                      (cons (cfwm--window-frame
                             (cfwm--window-record (nth 1 target) (nth 2 target)))
                            (nth 3 target))))
         (changed (not (equal (car-safe cfwm-title--pending)
                              (car-safe wanted)))))
    (unless (equal cfwm-title--pending wanted)
      (setq cfwm-title--pending wanted)
      ;; the frame whose row must be redrawn is the one that gained or lost the
      ;; marker, not necessarily the one the pointer is over
      (dolist (frame (list (car-safe cfwm-title--pending)
                           (car-safe wanted)))
        (when (frame-live-p frame)
          (cfwm-surface--title-bar frame)))
      (ignore changed))))
(defun cfwm-drag--tab-feedback (target dragged label)
  "Show where dropping LABEL at TARGET would put it.
A title row takes an insertion bar, because the drop inserts between chips and a
half-area tint cannot say which side.  A body takes the same tinted half a pane
drag shows, because the question there is which half of that pane."
  (cfwm-drag--tab-pending target)
  (if (and (eq (car-safe target) :content)
           (nth 4 target)
           (not (cfwm-drag--same-pane (nth 2 target) dragged)))
      (cfwm-drag--preview-show (nth 4 target) (nth 3 target) label)
    (cfwm-drag--preview-hide)))

(defun cfwm-drag--tab-loop (start-x start-y dragged label)
  "Follow the pointer from START-X START-Y and return (TARGET . MOVED).
DRAGGED is the pane it came from and LABEL names the tab, so the feedback can
leave that pane alone and name what is being carried.  MOVED says whether the
pointer travelled far enough to mean a drag rather than a click, which is how
one press can do both."
  (let ((start (float-time))
        (finished nil)
        (hover nil)
        (moved nil))
    (while (and (not finished) (< (- (float-time) start) cfwm-drag--timeout))
      (let* ((position (mouse-pixel-position))
             (frame (car position))
             (x (cadr position))
             (y (cddr position)))
        (when (and (framep frame) (numberp x) (numberp y))
          (let ((origin (frame-position frame)))
            (let ((target (cfwm-drag--tab-target (+ (car origin) x) (+ (cdr origin) y))))
              (setq hover target)
              (cfwm-drag--tab-feedback target dragged label)
              (when (> (+ (abs (- x start-x)) (abs (- y start-y))) 8)
                (setq moved t))))))
      (sit-for cfwm-drag--poll-interval)
      (when (input-pending-p)
        (let ((event (read-event)))
          (when (or (and (consp event)
                         (memq (car event) '(mouse-1 drag-mouse-1 mouse-2 mouse-3)))
                    (and (numberp event) (memq event (list 27 7))))
            (setq finished t)))))
    (cons hover moved)))

(defun cfwm-drag-tab (event)
  "Drag the tab EVENT pressed to another pane or another place in its strip."
  (interactive "e")
  (let ((press (cfwm-drag--tab-press event)))
    (when (and press (not cfwm-drag--active))
      (setq cfwm-drag--active t)
      (unwind-protect
          (let* ((controller (nth 0 press))
                 (pane (nth 1 press))
                 (tab (nth 2 press))
                 (start (event-start event))
                 (origin (frame-position (window-frame (posn-window start))))
                 (at (posn-x-y start))
                 (result (cfwm-drag--tab-loop (+ (car origin) (car at))
                                              (+ (cdr origin) (cdr at))
                                              pane (or (cfwm--tab-title
                                        (or (cfwm--window-tab
                                             (cfwm--window-record controller pane) tab)
                                            (cfwm--window-active
                                             (cfwm--window-record controller pane))))
                                       "tab")))
                 (target (car result))
                 (moved (cdr result)))
            (cond
             ;; a press that did not travel is a click: switch to that tab
             ((not moved) (childframe-wm-tab-select controller pane tab))
             ((eq (car-safe target) :tabs)
              (childframe-wm-tab-move controller pane tab
                                      (nth 1 target) (nth 2 target) (nth 3 target)))
             ((eq (car-safe target) :content)
              (cfwm-drag--tab-split controller pane tab (nth 3 target)))
             (t nil)))
        (cfwm-drag--preview-hide)
        ;; the marker belongs to the drag, not to the pane
        (when (consp cfwm-title--pending)
          (let ((frame (car cfwm-title--pending)))
            (setq cfwm-title--pending nil)
            (when (frame-live-p frame)
              (cfwm-surface--title-bar frame))))
        (setq cfwm-drag--active nil
              cfwm-drag--shown nil
              cfwm-drag--hover nil)))))

;;;; Resize

(defun cfwm-drag--split-share (side step window)
  "Return the ratio change STEP pixels cause at the SIDE edge of WINDOW.
Kept for the ratio-based callers; the drag itself asks the controller, which
knows what the layout can move at that edge."
  (let ((pixels (if (memq side '(left right))
                    (window-body-width window t)
                  (window-body-height window t))))
    (/ (float step) (max 1 (* 2 pixels)))))

(defun cfwm-drag--screen-position (event)
  "Return EVENT's pointer position in screen pixels, or nil.
A drag crosses panes, so the event's window changes under the pointer and its
own coordinates restart at every crossing: only the frame's position plus the
event's offset describes one continuous motion."
  (let* ((start (event-start event))
         (window (posn-window start))
         (position (and (windowp window) (posn-x-y start))))
    (when (and (window-live-p window) position
               (numberp (car position)) (numberp (cdr position)))
      (let ((origin (frame-position (window-frame window))))
        (cons (+ (car origin) (car position))
              (+ (cdr origin) (cdr position)))))))

(defvar cfwm-drag--trace nil
  "The last few drag samples: what arrived and what it asked for.
A drag that does nothing looks the same from the outside on every platform, so
the events themselves are kept where a user can show them.")

(defun cfwm-drag--note (entry)
  "Keep ENTRY in the drag trace, newest first."
  (setq cfwm-drag--trace (cons entry (seq-take cfwm-drag--trace 20))))

(defun cfwm-drag--resize-step (controller id sides from to)
  "Move the boundaries of SIDES from FROM to TO, both screen pixels."
  (when (and controller from to)
    (let* ((horizontal (or (memq 'left sides) (memq 'right sides)))
           (vertical (or (memq 'top sides) (memq 'bottom sides)))
           (dx (and horizontal (- (car to) (car from))))
           (dy (and vertical (- (cdr to) (cdr from))))
           (side-x (if (memq 'left sides) 'left 'right))
           (side-y (if (memq 'top sides) 'top 'bottom)))
      (cfwm-drag--note (list :from from :to to :dx dx :dy dy
                             :layout (cfwm--controller-layout controller)))
      (when (and dx (/= dx 0))
        (childframe-wm-resize-edge controller id side-x dx))
      (when (and dy (/= dy 0))
        (childframe-wm-resize-edge controller id side-y dy)))))

(defun cfwm-drag--resize-loop (window id sides position)
  "Move the boundary at SIDES of the pane in WINDOW by following the pointer.
SIDES is one edge or, on a corner, two: a corner moves both boundaries with
the one pointer, and each is asked of the controller, which knows what its
layout can move.

The release is a position like any other.  A press and release with no motion
event in between is the common case on macOS, and dropping its travel would
make every quick drag do nothing."
  (let* ((controller (frame-parameter (window-frame window) 'cfwm-controller))
         (sides (if (listp sides) sides (list sides)))
         (origin (frame-position (window-frame window)))
         (last (cons (+ (car origin) (car position))
                     (+ (cdr origin) (cdr position))))
         (finished nil))
    (when controller
      (setq cfwm-drag--active t)
      (unwind-protect
          (track-mouse
            (while (not finished)
              (let ((event (read-event)))
                (cond
                 ((mouse-movement-p event)
                  (let ((now (cfwm-drag--screen-position event)))
                    (when now
                      (cfwm-drag--resize-step controller id sides last now)
                      (setq last now))))
                 ((or (and (consp event)
                           (memq (car event) '(mouse-1 drag-mouse-1 mouse-2 mouse-3)))
                      (and (numberp event) (memq event (list 27 7))))
                  (cfwm-drag--note (list :release (and (consp event) (car event))
                                         :at (and (consp event)
                                                  (cfwm-drag--screen-position event))))
                  ;; a release event still carries where the pointer ended up
                  (let ((now (and (consp event)
                                  (cfwm-drag--screen-position event))))
                    (when now
                      (cfwm-drag--resize-step controller id sides last now)))
                  (setq finished t))))))
        (setq cfwm-drag--active nil)))))

(defconst cfwm-drag--edge-zone 6
  "How close to a pane's border a press has to land to move that boundary.
A pane's text rarely reaches its border, so the border itself has to answer, not
the last character of each line.")

(defun cfwm-drag--border-sides (start)
  "Return the pane borders START lands on, or nil.
Pressing the border is the obvious way to resize a pane, and it cannot depend
on there being a character drawn there: a buffer with short lines leaves most of
the border empty."
  (let* ((window (posn-window start))
         (position (posn-x-y start)))
    (when (and (window-live-p window) position)
      (let* ((x (car position))
             (y (cdr position))
             (width (window-body-width window t))
             (height (window-body-height window t))
             (zone cfwm-drag--edge-zone))
        (delq nil (list (when (<= x zone) 'left)
                        (when (>= x (- width zone 1)) 'right)
                        (when (<= y zone) 'top)
                        (when (>= y (- height zone 1)) 'bottom)))))))

(defun cfwm-drag--press (event)
  "Start a resize when EVENT presses a pane's border, otherwise set point.
One press handler for the whole pane, so every pixel of every border answers
whether or not the buffer happens to have a character there."
  (interactive "e")
  (let* ((start (event-start event))
         (window (posn-window start))
         (frame (and (window-live-p window) (window-frame window)))
         (id (and frame (frame-parameter frame 'cfwm-window-id)))
         (sides (and id (cfwm-drag--border-sides start))))
    (if sides
        (cfwm-drag-resize event id sides)
      ;; anywhere else the press is the ordinary one, selection included: a
      ;; handler that only set point would make selecting text by dragging
      ;; impossible inside a pane
      (mouse-drag-region event))))

(defun cfwm-drag-resize (event id sides)
  "Move the boundary at SIDES of the pane EVENT pressed.
SIDES is a list: one edge, or two for a corner."
  (interactive "e")
  (let* ((start (event-start event))
         (window (posn-window start))
         (position (posn-x-y start)))
    (when (and (window-live-p window) position (not cfwm-drag--active))
      (cfwm-drag--resize-loop window id sides position))))


;;;; Bindings

(defun cfwm-drag-bind-grip (buffer)
  "Give BUFFER's first line the handle that starts a pane drag.
A header line belongs to the window system, and whether a press there reaches
Elisp depends on the port; the first line of the pane is plain buffer text, so
it starts the same drag wherever a press can be trusted."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      ;; a pane can show a buffer that is read-only, a directory listing for
      ;; one; text properties are not content, but writing them still asks the
      ;; buffer first
      (let ((inhibit-read-only t))
        (save-excursion
        (goto-char (point-min))
        (let* ((beg (point))
               (end (line-end-position))
               (map (make-sparse-keymap))
               ;; the first and last cell of the row belong to the resize
               ;; handles: a grip that covered them would take the corner drag
               (from (min end (1+ beg)))
               (to (max from (1- end))))
          (define-key map [down-mouse-1] #'cfwm-drag-pane)
          (when (< from to)
            (put-text-property from to 'local-map map)
            (put-text-property from to 'help-echo
                               "拖这一行，把窗格放到别的窗格的一半"))))))))

(defun cfwm-drag-bind-edges (buffer id)
  "Give BUFFER's edges the handles that move the boundary beside pane ID.
The first and last cell of every line take the split to the left or right, the
corner cells take two boundaries at once, and the last line is the bottom edge.
The grip keeps the middle of the first line, so pressing the row moves the pane
while pressing its ends resizes it."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      ;; read-only buffers show up here too, and text properties are not
      ;; content: a directory listing must still answer the pane's handles
      (let ((inhibit-read-only t))
      ;; the borders answer by pixel distance: the per-character handles only
      ;; cover the cells the text happens to reach
      (let ((map (copy-keymap (or (current-local-map) (make-sparse-keymap)))))
        (define-key map [down-mouse-1] #'cfwm-drag--press)
        (use-local-map map))
      (let ((maps (make-hash-table :test #'equal)))
        (cl-labels ((map-for (sides)
                             (or (gethash sides maps)
                                 (puthash sides
                                          (let ((m (make-sparse-keymap)))
                                            (define-key m [down-mouse-1]
                                                        (lambda (event)
                                                          (interactive "e")
                                                          (cfwm-drag-resize
                                                           event id sides)))
                                            m)
                                          maps)))
                    (mark (beg end sides)
                          (when (< beg end)
                            (let ((m (map-for sides)))
                              (put-text-property beg end 'local-map m)
                              (put-text-property beg end 'pointer 'hand)
                              (put-text-property beg end 'help-echo
                                                 (if (cdr sides)
                                                     "拖动这个角，同时移动两条边界"
                                                   "拖动这条边，移动这里的分屏边界"))))))
          (save-excursion
            ;; the per-line edges go on first and the corners last: a corner is
            ;; one cell of a row that also has an edge, and the more specific
            ;; handle is the one the pointer must find
            (goto-char (point-min))
            (while (not (eobp))
              (let ((beg (point))
                    (end (line-end-position)))
                (when (< (1+ beg) end)
                  (mark beg (1+ beg) '(left))
                  (mark (1- end) end '(right)))
                (forward-line 1)))
            (goto-char (point-min))
            (let ((first-end (line-end-position)))
              (mark (point-min) (min (1+ (point-min)) first-end) '(top left))
              (mark (max (point-min) (1- first-end)) first-end '(top right)))
            (goto-char (point-max))
            (skip-chars-backward "\n")
            (let* ((last-end (point))
                   (last-beg (progn (goto-char last-end) (line-beginning-position))))
              (when (> last-end last-beg)
                (mark last-beg last-end '(bottom))
                (mark (max last-beg (1- last-end)) last-end '(bottom right))
                (mark last-beg (min last-end (1+ last-beg)) '(bottom left)))))))))))

(provide 'childframe-wm-drag)
;;; childframe-wm-drag.el ends here
