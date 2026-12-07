;;; childframe-wm-tree.el --- Split tree for a tiled workspace -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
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
  "Smallest pixel edge a leaf keeps on wide frames when a split divides it.")

(defun cfwm-tree--min-share (length)
  "Return the smallest pixel share allowed inside a split of LENGTH pixels.
Keeps `cfwm-tree--minimum' on full-sized frames while scaling down smoothly on
compact subtrees or batch character frames so seams never lock at 50%."
  (min cfwm-tree--minimum (max 4 (/ length 6))))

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
           (min-s (cfwm-tree--min-share length))
           (share (max min-s
                       (min (- length min-s)
                            (round (* length ratio)))))
           (share (if (< (- length min-s) min-s)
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

(defun cfwm-tree--axis-span (node axis)
  "Return how many slots NODE spans along AXIS (`h' or `v').
Splits on the same axis sum their children's spans; splits on the orthogonal
axis take the maximum so splitting one column vertically does not shrink its
horizontal neighbours."
  (cond
   ((null node) 0)
   ((cfwm-tree--leaf-p node) 1)
   ((eq (cfwm-tree--axis node) axis)
    (+ (cfwm-tree--axis-span (cfwm-tree--first node) axis)
       (cfwm-tree--axis-span (cfwm-tree--second node) axis)))
   (t
    (max (cfwm-tree--axis-span (cfwm-tree--first node) axis)
         (cfwm-tree--axis-span (cfwm-tree--second node) axis)))))

(defun cfwm-tree--balance (node)
  "Return NODE with every split dividing its length by its same-axis span.
A drop turns a leaf into a split, and a split nested inside a split on the same
axis keeps halving one pane's share: four panes dropped in a row used to leave a
column 176 pixels wide.  Setting each ratio from its same-axis span gives every
column or row an equal share without letting vertical splits shrink adjacent
columns."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node) node)
   (t (let* ((axis (cfwm-tree--axis node))
             (first (cfwm-tree--balance (cfwm-tree--first node)))
             (second (cfwm-tree--balance (cfwm-tree--second node)))
             (n1 (cfwm-tree--axis-span first axis))
             (n2 (cfwm-tree--axis-span second axis)))
        (cfwm-tree--split axis
                          (/ (float n1) (max 1 (+ n1 n2)))
                          first second)))))

(defun cfwm-tree--balance-axis (node axis)
  "Return NODE with only AXIS splits rebalanced by same-axis span.
Splits on the orthogonal axis keep their existing ratios untouched, so a
vertical split in the right column preserves a custom width on the left."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node) node)
   (t (let* ((node-axis (cfwm-tree--axis node))
             (first (cfwm-tree--balance-axis (cfwm-tree--first node) axis))
             (second (cfwm-tree--balance-axis (cfwm-tree--second node) axis))
             (ratio (if (eq node-axis axis)
                        (let ((n1 (cfwm-tree--axis-span first axis))
                              (n2 (cfwm-tree--axis-span second axis)))
                          (/ (float n1) (max 1 (+ n1 n2))))
                      (cfwm-tree--ratio node))))
        (cfwm-tree--split node-axis ratio first second)))))

(defun cfwm-tree--stack-nodes (nodes axis)
  "Combine NODES along AXIS (`h' or `v') with equal shares."
  (let ((count (length nodes)))
    (cond
     ((= count 0) nil)
     ((= count 1) (car nodes))
     (t (cfwm-tree--split axis (/ 1.0 count)
                          (car nodes)
                          (cfwm-tree--stack-nodes (cdr nodes) axis))))))

(defun cfwm-tree--stack (ids axis)
  "Arrange leaf IDS along AXIS (`h' or `v') with equal shares."
  (cfwm-tree--stack-nodes (mapcar #'cfwm-tree--leaf ids) axis))

(defun cfwm-tree--build-preset (style ids &optional master-count master-size)
  "Build a split tree for IDS matching preset STYLE.
STYLE is `master', `grid' or `columns'.  MASTER-COUNT and MASTER-SIZE govern
the `master' preset (defaults 1 and 0.6)."
  (let ((count (length ids)))
    (cond
     ((= count 0) nil)
     ((= count 1) (cfwm-tree--leaf (car ids)))
     ((eq style 'columns)
      (cfwm-tree--stack ids 'h))
     ((eq style 'grid)
      (let* ((cols (ceiling (sqrt count)))
             (counts (cl-loop for c below cols
                              collect (cl-loop for i below count
                                               when (= (mod i cols) c)
                                               count i)))
             (rest ids)
             (col-nodes nil))
        (dolist (rows counts)
          (when (> rows 0)
            (push (cfwm-tree--stack (cl-subseq rest 0 rows) 'v) col-nodes)
            (setq rest (nthcdr rows rest))))
        (cfwm-tree--stack-nodes (nreverse col-nodes) 'h)))
     (t
      ;; `master': two panes split evenly 50/50; three or more keep master-count
      ;; panes on the left at master-size and stack the rest on the right.
      (if (= count 2)
          (cfwm-tree--split 'h 0.5
                            (cfwm-tree--leaf (nth 0 ids))
                            (cfwm-tree--leaf (nth 1 ids)))
        (let* ((m (max 1 (min (max 1 (or master-count 1)) (1- count))))
               (share (max 0.1 (min 0.9 (float (or master-size 0.6)))))
               (left (cl-subseq ids 0 m))
               (right (cl-subseq ids m)))
          (cfwm-tree--split 'h share
                            (cfwm-tree--stack left 'v)
                            (cfwm-tree--stack right 'v))))))))

(defun cfwm-tree--swap (node a b)
  "Return NODE with leaves A and B swapped in place, preserving split ratios."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node)
    (cond
     ((eq (cdr node) a) (cfwm-tree--leaf b))
     ((eq (cdr node) b) (cfwm-tree--leaf a))
     (t node)))
   (t (cfwm-tree--split (cfwm-tree--axis node) (cfwm-tree--ratio node)
                        (cfwm-tree--swap (cfwm-tree--first node) a b)
                        (cfwm-tree--swap (cfwm-tree--second node) a b)))))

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

(defun cfwm-tree--contains-p (node id)
  "Return non-nil when subtree NODE contains window ID."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node) (eq (cdr node) id))
   (t (or (cfwm-tree--contains-p (cfwm-tree--first node) id)
          (cfwm-tree--contains-p (cfwm-tree--second node) id)))))

(defun cfwm-tree--edge-split (node id edge)
  "Return the deepest split in NODE whose divider sits on EDGE of pane ID.
EDGE is `left', `right', `top' or `bottom'.  Searching the ancestor chain rather
than only the immediate parent lets a nested layout such as a 2x2 grid resize
its outer divider from any pane touching that seam, while an outer boundary of
the whole arrangement still returns nil."
  (let ((wanted-axis (if (memq edge '(left right)) 'h 'v))
        (wanted-side (if (memq edge '(right bottom)) 'first 'second))
        (best nil)
        (cursor node))
    (while (and cursor (not (cfwm-tree--leaf-p cursor)))
      (let* ((first (cfwm-tree--first cursor))
             (second (cfwm-tree--second cursor))
             (in-first (cfwm-tree--contains-p first id))
             (in-second (and (not in-first) (cfwm-tree--contains-p second id)))
             (side (cond (in-first 'first) (in-second 'second))))
        (if (null side)
            (setq cursor nil)
          (when (and (eq (cfwm-tree--axis cursor) wanted-axis)
                     (eq side wanted-side))
            (setq best cursor))
          (setq cursor (if (eq side 'first) first second)))))
    best))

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
A window that joined since the last call is appended beside the last leaf and
horizontal spans are rebalanced; a window that left takes its sibling's place.
A nil TREE (or one with no surviving leaves) builds a balanced grid, which is
what a fresh workspace shows."
  (if (null ids)
      nil
    (let ((kept (cfwm-tree--keep tree ids))
          (added nil))
      (if (null kept)
          (cfwm-tree--build ids)
        (dolist (id ids)
          (unless (memq id (cfwm-tree--leaves kept))
            (setq kept (cfwm-tree--append kept id)
                  added t)))
        (if added
            (cfwm-tree--balance-axis kept 'h)
          kept)))))

(provide 'childframe-wm-tree)
;;; childframe-wm-tree.el ends here
