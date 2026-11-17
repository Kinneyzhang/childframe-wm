;;; childframe-wm-tree.el --- Split tree for a tiled workspace -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: a tiled workspace is a binary tree of splits and leaves, not a
;; row of equal columns.  A leaf is `(leaf . ID)'; a split is
;; `(split AXIS RATIO FIRST SECOND)' where AXIS is `h' for two panes side by
;; side, and RATIO is FIRST's share of the split's own length.
;;
;; The tree is what a drop needs: releasing a pane on the left half of another
;; turns that leaf into `(split h 0.5 dragged other)', which is exactly the
;; half the preview showed.  Geometry is answered in pixels, because the panes
;; are child frames and a frame moves in pixels.

;;; Code:

(require 'cl-lib)

(defconst cfwm-tree--minimum 80
  "Smallest pixel edge a leaf may keep when a split divides it.")

(defun cfwm-tree--leaf (id)
  "Return the leaf carrying window ID."
  (cons 'leaf id))

(defun cfwm-tree--split (axis ratio first second)
  "Return a split on AXIS of RATIO between FIRST and SECOND."
  (list 'split axis ratio first second))

(defun cfwm-tree--leaf-p (node)
  "Return non-nil when NODE is a leaf."
  (and (consp node) (eq (car node) 'leaf)))

(defun cfwm-tree--axis (node)
  "Return the axis of split NODE."
  (nth 1 node))

(defun cfwm-tree--ratio (node)
  "Return the ratio of split NODE."
  (nth 2 node))

(defun cfwm-tree--first (node)
  "Return the first child of split NODE."
  (nth 3 node))

(defun cfwm-tree--second (node)
  "Return the second child of split NODE."
  (nth 4 node))

(defun cfwm-tree--leaves (node)
  "Return the window ids below NODE, left to right and top to bottom."
  (cond ((null node) nil)
        ((cfwm-tree--leaf-p node) (list (cdr node)))
        (t (append (cfwm-tree--leaves (cfwm-tree--first node))
                   (cfwm-tree--leaves (cfwm-tree--second node))))))

(defun cfwm-tree--rects (node x y width height)
  "Return ((ID X Y WIDTH HEIGHT) ...) for NODE placed at X Y WIDTH HEIGHT."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node)
    (list (list (cdr node) x y width height)))
   (t
    (let* ((ratio (cfwm-tree--ratio node))
           (h (eq (cfwm-tree--axis node) 'h))
           (length (if h width height))
           (share (max cfwm-tree--minimum
                       (min (- length cfwm-tree--minimum)
                            (round (* length ratio)))))
           (share (if (< (- length cfwm-tree--minimum) cfwm-tree--minimum)
                      (/ length 2)
                    share)))
      (if h
          (append (cfwm-tree--rects (cfwm-tree--first node) x y share height)
                  (cfwm-tree--rects (cfwm-tree--second node)
                                    (+ x share) y (- width share) height))
        (append (cfwm-tree--rects (cfwm-tree--first node) x y width share)
                (cfwm-tree--rects (cfwm-tree--second node)
                                  x (+ y share) width (- height share))))))))

(defun cfwm-tree--replace (node id replacement)
  "Return NODE with window ID's leaf replaced by REPLACEMENT."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node)
    (if (eq (cdr node) id) replacement node))
   (t (cfwm-tree--split (cfwm-tree--axis node) (cfwm-tree--ratio node)
                        (cfwm-tree--replace (cfwm-tree--first node) id replacement)
                        (cfwm-tree--replace (cfwm-tree--second node) id replacement)))))

(defun cfwm-tree--without (node id)
  "Return NODE with window ID's leaf removed; its sibling takes its place."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node)
    (unless (eq (cdr node) id) node))
   (t (let ((first (cfwm-tree--without (cfwm-tree--first node) id))
            (second (cfwm-tree--without (cfwm-tree--second node) id)))
        (cond ((null first) second)
              ((null second) first)
              (t (cfwm-tree--split (cfwm-tree--axis node) (cfwm-tree--ratio node)
                                   first second)))))))

(defun cfwm-tree--split-at (node target dragged side)
  "Return NODE with DRAGGED taken from its leaf and dropped on TARGET's SIDE.
SIDE is `left', `right', `top' or `bottom'.  TARGET keeps the other half, which
is the half the preview left uncovered."
  (let* ((without (cfwm-tree--without node dragged))
         (target (if (eq target dragged)
                     (car (cfwm-tree--leaves without))
                   target))
         (dragged-node (cfwm-tree--leaf dragged))
         (target-node (cfwm-tree--leaf target)))
    (when (and without target
               (memq side '(left right top bottom)))
      (cfwm-tree--replace
       without target
       (pcase side
         ('left (cfwm-tree--split 'h 0.5 dragged-node target-node))
         ('right (cfwm-tree--split 'h 0.5 target-node dragged-node))
         ('top (cfwm-tree--split 'v 0.5 dragged-node target-node))
         ('bottom (cfwm-tree--split 'v 0.5 target-node dragged-node)))))))

(defun cfwm-tree--balance (node)
  "Return NODE with every split dividing its length by its leaf count.
A drop turns a leaf into a split, and a split nested inside a split on the same
axis keeps halving one pane's share: four panes dropped in a row leave a column
176 pixels wide.  Setting each ratio from the number of leaves below it gives
every pane an equal share and leaves the arrangement exactly as the user made
it, which is why this rescales instead of rebuilding."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node) node)
   (t (let* ((first (cfwm-tree--balance (cfwm-tree--first node)))
             (second (cfwm-tree--balance (cfwm-tree--second node)))
             (n1 (length (cfwm-tree--leaves first)))
             (n2 (length (cfwm-tree--leaves second))))
        (cfwm-tree--split (cfwm-tree--axis node)
                          (/ (float n1) (max 1 (+ n1 n2)))
                          first second)))))

(defun cfwm-tree--build (ids &optional axis)
  "Return a balanced tree of IDS, splitting on AXIS and then alternating."
  (cond
   ((null ids) nil)
   ((= 1 (length ids)) (cfwm-tree--leaf (car ids)))
   (t (let* ((half (/ (length ids) 2))
             (first (cl-subseq ids 0 half))
             (second (cl-subseq ids half))
             (next (if (eq (or axis 'h) 'h) 'v 'h)))
        (cfwm-tree--split (or axis 'h) (/ (float half) (length ids))
                          (cfwm-tree--build first next)
                          (cfwm-tree--build second next))))))

(defun cfwm-tree--child-leaf-p (node id)
  "Return non-nil when NODE is the leaf of window ID."
  (and (cfwm-tree--leaf-p node) (eq (cdr node) id)))

(defun cfwm-tree--resize (node id delta)
  "Return NODE with the split holding ID moved by DELTA.
DELTA is a fraction of that split's own length, so a pointer move of half a
pane is half the split.  Both sides keep at least a sixth, which is what stops
a drag from collapsing a pane to nothing."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node) node)
   ((or (cfwm-tree--child-leaf-p (cfwm-tree--first node) id)
        (cfwm-tree--child-leaf-p (cfwm-tree--second node) id))
    (cfwm-tree--split (cfwm-tree--axis node)
                      (max 0.16 (min 0.84 (+ (cfwm-tree--ratio node) delta)))
                      (cfwm-tree--first node)
                      (cfwm-tree--second node)))
   (t (cfwm-tree--split (cfwm-tree--axis node) (cfwm-tree--ratio node)
                        (cfwm-tree--resize (cfwm-tree--first node) id delta)
                        (cfwm-tree--resize (cfwm-tree--second node) id delta)))))

(defun cfwm-tree--keep (node ids)
  "Return NODE with only the leaves whose id is in IDS."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node)
    (when (memq (cdr node) ids) node))
   (t (let ((first (cfwm-tree--keep (cfwm-tree--first node) ids))
            (second (cfwm-tree--keep (cfwm-tree--second node) ids)))
        (cond ((null first) second)
              ((null second) first)
              (t (cfwm-tree--split (cfwm-tree--axis node) (cfwm-tree--ratio node)
                                   first second)))))))

(defun cfwm-tree--append (node id)
  "Return NODE with a leaf for ID sharing with the last leaf it has."
  (cond
   ((null node) (cfwm-tree--leaf id))
   ((cfwm-tree--leaf-p node)
    (cfwm-tree--split 'h 0.5 node (cfwm-tree--leaf id)))
   (t (cfwm-tree--split (cfwm-tree--axis node) (cfwm-tree--ratio node)
                        (cfwm-tree--first node)
                        (cfwm-tree--append (cfwm-tree--second node) id)))))

(defun cfwm-tree--adjust (tree ids)
  "Return TREE holding exactly IDS, in IDS order for the ones it knew.
A window that joined since the last call is appended beside the last leaf; a
window that left takes its sibling's place.  A nil TREE builds a balanced grid,
which is what a fresh workspace shows."
  (if (null ids)
      nil
    (let ((kept (cfwm-tree--keep tree ids)))
      (dolist (id ids)
        (unless (memq id (cfwm-tree--leaves kept))
          (setq kept (if kept (cfwm-tree--append kept id) (cfwm-tree--leaf id)))))
      (or kept (cfwm-tree--build ids)))))

(provide 'childframe-wm-tree)
;;; childframe-wm-tree.el ends here
