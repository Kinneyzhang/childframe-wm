;;; childframe-wm-drag.el --- Drag a pane onto half of another -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: the drag that splits a pane.  The effect is the point of the tiled
;; layout: while the pointer travels, the pane under it shows the half a
;; release would give, its own text dimmed under a rule, with the dragged
;; pane's name on the top row.
;;
;; The preview is painted with overlays on the pane's own buffer.  A translucent
;; child frame would draw the tint with the window system's alpha, but on macOS
;; that alpha blends against the desktop rather than against the window below,
;; so the pane's text disappeared instead of dimming; an overlay keeps the text
;; and only recolours its cells, which is what "dimmed" means here.  The
;; controller owns the tree, so the release asks it for the split the overlays
;; showed and nothing moves twice.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-tree)
(require 'color)

(declare-function cfwm--window-record "childframe-wm" (controller id))
(declare-function cfwm--window-title "childframe-wm-record" (window))
(declare-function cfwm--window-id "childframe-wm-record" (window))
(declare-function cfwm--controller-tree "childframe-wm" (controller))
(declare-function cfwm--controller-tree-locked "childframe-wm" (controller))
(declare-function cfwm--controller-window-list "childframe-wm" (controller))
(declare-function childframe-wm-retile "childframe-wm" (controller))
(declare-function childframe-wm-tree-drop "childframe-wm" (controller dragged target side))

(defconst cfwm-drag--third 3.0
  "Divisor that turns a pane into edge bands and a middle band.")

(defvar cfwm-drag--preview nil
  "Overlays of the running preview, or nil.")

(defvar cfwm-drag--painted nil
  "What the preview last painted: (WINDOW SIDE), so a motion repaints once.")

(defvar cfwm-drag--padding nil
  "Cons of the buffer blank rows were lent to, and where they start.")

(defun cfwm-drag--frame-pane (frame)
  "Return (CONTROLLER . ID) when FRAME is one of our panes, or nil."
  (when (framep frame)
    (let ((controller (frame-parameter frame 'cfwm-controller))
          (id (frame-parameter frame 'cfwm-window-id)))
      (when (and controller id)
        (cons controller id)))))

(defun cfwm-drag--side (window x y)
  "Return the side of WINDOW that (X, Y) in pixels picks.
The outer third of each edge takes the split; the middle swaps the panes."
  (let* ((width (window-body-width window t))
         (height (window-body-height window t))
         (third-x (/ width cfwm-drag--third))
         (third-y (/ height cfwm-drag--third)))
    (cond
     ((< x third-x) 'left)
     ((>= x (- width third-x)) 'right)
     ((< y third-y) 'top)
     ((>= y (- height third-y)) 'bottom)
     (t 'center))))

(defun cfwm-drag--target (event)
  "Return (CONTROLLER ID WINDOW SIDE) for the pane EVENT lands on, or nil."
  (let* ((start (event-start event))
         (window (posn-window start))
         (position (posn-x-y start)))
    (when (window-live-p window)
      (let* ((frame (window-frame window))
             (pane (cfwm-drag--frame-pane frame))
             (x (car position))
             (y (cdr position)))
        (when (and pane x y)
          (list (car pane) (cdr pane) window (cfwm-drag--side window x y)))))))

(defun cfwm-drag--distance (a b)
  "Return how far colour A is from colour B, in rgb components."
  (sqrt (cl-loop for x in a for y in b sum (expt (- x y) 2))))

(defun cfwm-drag--vivid-p (colour)
  "Return non-nil when COLOUR is saturated enough to read as an accent."
  (let* ((rgb (and (stringp colour) (ignore-errors (color-name-to-rgb colour))))
         (sorted (and rgb (sort (copy-sequence rgb) #'<))))
    (and sorted (> (- (nth 2 sorted) (nth 0 sorted)) 0.18))))

(defun cfwm-drag--accent (&optional frame)
  "Return a colour that stands out against FRAME's own surface.
The preview must read as a target, so the colour is both far from the surface
and saturated; a theme colour that is neither falls through to the next one."
  (let* ((frame (or frame (selected-frame)))
         (base (face-attribute 'default :background nil frame))
         (base-rgb (ignore-errors (color-name-to-rgb base)))
         (candidates (append
                      (mapcar (lambda (pair)
                                (ignore-errors
                                  (face-attribute (car pair) (cdr pair) nil frame)))
                              '((warning . :foreground)
                                (error . :foreground)
                                (mode-line . :background)
                                (region . :background)))
                      (list "orange" "#E8A33D" "#D97706")))
         (found (cl-find-if
                 (lambda (colour)
                   (and (cfwm-drag--vivid-p colour)
                        (or (null base-rgb)
                            (ignore-errors
                              (> (cfwm-drag--distance base-rgb
                                                      (color-name-to-rgb colour))
                                 0.2)))))
                 candidates)))
    (or found "orange")))

;;;; Lending the buffer blank rows

(defun cfwm-drag--pad (window)
  "Lend WINDOW's buffer the blank rows a full-height preview needs.
The start position is recorded, not a count: the drag gives the buffer back
exactly as it found it even if the page changed while the pointer moved."
  (let* ((buffer (window-buffer window))
         (need (window-body-height window))
         (have (with-current-buffer buffer (line-number-at-pos (point-max)))))
    (when (> need have)
      (let* ((width (window-body-width window))
             (count (- need have))
             (blank (concat (make-string width ?\s) "\n")))
        (with-current-buffer buffer
          (let ((inhibit-read-only t)
                (buffer-undo-list t))
            (save-excursion
              (goto-char (point-max))
              (setq cfwm-drag--padding (cons buffer (point)))
              (unless (bolp) (insert "\n"))
              (insert (mapconcat #'identity (make-list count blank) "")))))))))

(defun cfwm-drag--unpad ()
  "Take back the blank rows the preview was lent."
  (when cfwm-drag--padding
    (let ((buffer (car cfwm-drag--padding))
          (start (cdr cfwm-drag--padding)))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (let ((inhibit-read-only t)
                (buffer-undo-list t))
            (when (and start (<= start (point-max)))
              (delete-region start (point-max)))))))
    (setq cfwm-drag--padding nil)))

;;;; Painting the half

(defun cfwm-drag--cells (window line start end)
  "Return the buffer region of LINE in WINDOW from cell START to END."
  (with-current-buffer (window-buffer window)
    (save-excursion
      (goto-char (point-min))
      (forward-line line)
      (let ((beg (progn (move-to-column start) (point)))
            (stop (progn (move-to-column end) (point))))
        (when (< beg stop) (cons beg stop))))))

(defun cfwm-drag--mix (base accent)
  "Return BASE tinted with ACCENT, which is how a text frame shows translucency."
  (condition-case nil
      (apply #'color-rgb-to-hex
             (cl-mapcar (lambda (a b) (+ (* 0.62 a) (* 0.38 b)))
                        (color-name-to-rgb base)
                        (color-name-to-rgb accent)))
    (error base)))

(defun cfwm-drag--clear ()
  "Delete the preview overlays and give the buffer its rows back."
  (mapc #'delete-overlay cfwm-drag--preview)
  (cfwm-drag--unpad)
  (setq cfwm-drag--preview nil
        cfwm-drag--painted nil))

(defun cfwm-drag--paint (window side label)
  "Paint the half SIDE of WINDOW as the place a release would put LABEL.
Every row of the half carries the tint and the two side rules, the first row
carries the top rule and the name, and the last row carries the bottom rule,
so the half reads as one framed area rather than as a run of bands."
  (cfwm-drag--pad window)
  (let* ((frame (window-frame window))
         (accent (cfwm-drag--accent frame))
         (base (or (face-attribute 'default :background nil frame) "white"))
         (ink (or (face-attribute 'default :foreground nil frame) "black"))
         (tint (cfwm-drag--mix base accent))
         (bar (propertize "│" 'face (list :foreground accent :background tint)))
         (tag (propertize (format " %s " label)
                          'face (list :background accent :foreground ink
                                      :weight 'bold)))
         (width (window-body-width window))
         (height (window-body-height window))
         (pixels (pcase side
                   ('left (list 0 0 (/ width 2) height))
                   ('right (list (/ width 2) 0 (- width (/ width 2)) height))
                   ('top (list 0 0 width (/ height 2)))
                   ('bottom (list 0 (/ height 2) width (- height (/ height 2))))
                   (_ (list 0 0 width height))))
         (first (nth 1 pixels))
         (last (1- (nth 3 pixels)))
         (rule-face (list :background tint :extend t)))
    (cl-loop for line from first below (nth 3 pixels)
             for cells = (cfwm-drag--cells window line (nth 0 pixels) (nth 2 pixels))
             when cells
             do (let* ((overlay (make-overlay (car cells) (cdr cells)
                                              (window-buffer window) t t))
                       (edge (if (or (= line first) (= line last)) accent tint))
                       (face (append rule-face
                                     (list :box (list :line-width (list 1 12)
                                                      :color edge)))))
                  (overlay-put overlay 'face face)
                  (overlay-put overlay 'evaporate t)
                  (overlay-put overlay 'before-string (if (= line first) (concat tag bar) bar))
                  (overlay-put overlay 'after-string bar)
                  (push overlay cfwm-drag--preview)))
    cfwm-drag--preview))

(defun cfwm-drag--show (event dragged)
  "Preview the half EVENT picks, unless it is DRAGGED's own pane."
  (let ((target (cfwm-drag--target event)))
    (if (or (null target) (eq (nth 1 target) dragged))
        (cfwm-drag--clear)
      (let ((controller (nth 0 target))
            (window (nth 2 target))
            (side (nth 3 target)))
        (unless (equal (list window side) cfwm-drag--painted)
          (cfwm-drag--clear)
          (setq cfwm-drag--painted (list window side))
          (cfwm-drag--paint window side
                            (or (when-let* ((record (cfwm--window-record
                                                     controller dragged)))
                                  (cfwm--window-title record))
                                "pane")))))))

;;;; Release and resize

(defun cfwm-drag--release (event dragged)
  "Split on the half EVENT picks, putting DRAGGED there.
The controller owns the tree, so the release is one call to it: read the tree
here and the two halves would disagree about who moved."
  (let ((target (cfwm-drag--target event)))
    (when target
      (let ((controller (nth 0 target))
            (target-id (nth 1 target))
            (side (nth 3 target)))
        (unless (eq target-id dragged)
          (childframe-wm-tree-drop controller dragged target-id side))))))

(defun cfwm-drag--ratio (side step window)
  "Return the split change STEP pixels cause on the SIDE edge of WINDOW.
Two panes share one split, so the split is about twice the pane it moves."
  (let* ((pixels (if (memq side '(left right))
                     (window-body-width window t)
                   (window-body-height window t)))
         (length (max 1 (* 2 pixels))))
    (/ (float step) length)))

(defun cfwm-drag--resize-step (controller id side window origin moved now)
  "Move the split by the distance the pointer travelled to NOW.
Return the distance travelled so far, measured from ORIGIN through MOVED."
  (let ((step (- now (+ origin moved))))
    (unless (= 0 step)
      (setf (cfwm--controller-tree controller)
            (cfwm-tree--resize (cfwm--controller-tree controller) id
                               (cfwm-drag--ratio side step window)))
      (setf (cfwm--controller-tree-locked controller) t)
      (childframe-wm-retile controller))
    (+ moved step)))

(defun cfwm-drag--resize-loop (window id side position)
  "Follow the pointer from POSITION, moving the split at WINDOW's SIDE edge."
  (let* ((pane (cfwm-drag--frame-pane (window-frame window)))
         (controller (car-safe pane))
         (origin (if (memq side '(left right)) (car position) (cdr position)))
         (moved 0)
         (finished nil))
    (when controller
      (track-mouse
        (while (not finished)
          (let ((next (read-event)))
            (cond
             ((mouse-movement-p next)
              (let* ((pos (posn-x-y (event-start next)))
                     (now (if (memq side '(left right)) (car pos) (cdr pos))))
                (when (and now (/= now origin))
                  (setq moved (cfwm-drag--resize-step
                               controller id side window origin moved now)))))
             ((and (consp next)
                   (memq (car next) '(mouse-1 drag-mouse-1 mouse-2 mouse-3)))
              (setq finished t))
             ((and (numberp next) (memq next (list 27 7)))
              (setq finished t)))))))))

(defun cfwm-drag-resize (event id side)
  "Move the split at the SIDE edge of the pane EVENT pressed.
The pane keeps its place and the split between it and its neighbour follows the
pointer, which is the other half of the effect the drop preview shows."
  (interactive "e")
  (let* ((start (event-start event))
         (window (posn-window start))
         (position (posn-x-y start)))
    (when (and (window-live-p window) position)
      (cfwm-drag--resize-loop window id side position))))

(defun cfwm-drag-bind-edges (buffer id)
  "Give BUFFER's first and last cell of each line the resize handles of ID.
The cell the frame draws as its rule is also the cell that moves the split, so
the picture and the control sit in one place."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (let ((left (make-sparse-keymap))
            (right (make-sparse-keymap)))
        (define-key left [down-mouse-1]
                    (lambda (event) (interactive "e") (cfwm-drag-resize event id 'left)))
        (define-key right [down-mouse-1]
                    (lambda (event) (interactive "e") (cfwm-drag-resize event id 'right)))
        (save-excursion
          (goto-char (point-min))
          (while (not (eobp))
            (let ((beg (point))
                  (end (line-end-position)))
              (when (< (1+ beg) end)
                (put-text-property beg (1+ beg) 'local-map left)
                (put-text-property (1- end) end 'local-map right)))
            (forward-line 1)))))))

(defun cfwm-drag--follow (dragged)
  "Follow the pointer until the drag ends, naming DRAGGED in the preview."
  (let ((finished nil))
    (while (not finished)
      (let ((next (read-event)))
        (cond
         ((mouse-movement-p next)
          (cfwm-drag--show next dragged))
         ((and (consp next)
               (memq (car next) '(mouse-1 drag-mouse-1 mouse-2 mouse-3)))
          (setq finished t)
          (cfwm-drag--release next dragged))
         ((and (numberp next) (memq next (list 27 7)))
          (setq finished t)))))))

(defun cfwm-drag-pane (event)
  "Drag the pane whose title EVENT pressed and split the half it lands on.
The preview recolours the cells the release would take, so the pane's own text
stays readable while the pointer travels."
  (interactive "e")
  (let* ((start (event-start event))
         (window (posn-window start))
         (pane (and (window-live-p window)
                    (cfwm-drag--frame-pane (window-frame window)))))
    (when pane
      (unwind-protect
          (progn
            (track-mouse (cfwm-drag--follow (cdr pane)))
            (car pane))
        (cfwm-drag--clear)))))

(provide 'childframe-wm-drag)
;;; childframe-wm-drag.el ends here
