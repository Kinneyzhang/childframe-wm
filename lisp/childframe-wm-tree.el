;;; childframe-wm-tree.el --- Pure binary split tree for tiled panes -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: pure binary split tree geometry for a tiled workspace.
;; A leaf is `(leaf . ID)'; a split is `(split AXIS RATIO FIRST SECOND)' where
;; AXIS is `h' (side by side) or `v' (top over bottom) and RATIO is FIRST's
;; share of the split length.  Zero GUI or controller dependencies.

;;; Code:

(require 'cl-lib)

(defconst cfwm-tree--minimum 80
  "Smallest pixel edge a leaf keeps on wide frames when a split divides it.")

(defun cfwm-tree--min-share (length)
  "Return the smallest pixel share allowed inside a split of LENGTH pixels."
  (min cfwm-tree--minimum (max 4 (/ length 6))))

(defun cfwm-tree--split-share (length ratio)
  "Return the pixel share for FIRST child of a split of LENGTH with RATIO."
  (let* ((min-s (cfwm-tree--min-share length))
         (share (max min-s (min (- length min-s) (round (* length ratio))))))
    (if (< (- length min-s) min-s) (/ length 2) share)))

(defun cfwm-tree--leaf (id)
  "Return a leaf carrying window ID."
  (cons 'leaf id))

(defun cfwm-tree--split (axis ratio first second)
  "Return a split on AXIS of RATIO between FIRST and SECOND."
  (list 'split axis ratio first second))

(defun cfwm-tree--leaf-p (node)
  "Return non-nil when NODE is a leaf."
  (and (consp node) (eq (car node) 'leaf)))

(defun cfwm-tree--axis (node)
  "Return the axis (`h' or `v') of split NODE."
  (nth 1 node))

(defun cfwm-tree--ratio (node)
  "Return the split ratio of split NODE."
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
    (let* ((h (eq (cfwm-tree--axis node) 'h))
           (share (cfwm-tree--split-share (if h width height)
                                          (cfwm-tree--ratio node))))
      (if h
          (append (cfwm-tree--rects (cfwm-tree--first node) x y share height)
                  (cfwm-tree--rects (cfwm-tree--second node)
                                    (+ x share) y (- width share) height))
        (append (cfwm-tree--rects (cfwm-tree--first node) x y width share)
                (cfwm-tree--rects (cfwm-tree--second node)
                                  x (+ y share) width (- height share))))))))

(defun cfwm-tree--node-bounds (node target x y width height)
  "Return un-inset (X Y WIDTH HEIGHT) for split TARGET within NODE."
  (cond
   ((null node) nil)
   ((eq node target) (list x y width height))
   ((cfwm-tree--leaf-p node) nil)
   (t
    (let* ((h (eq (cfwm-tree--axis node) 'h))
           (share (cfwm-tree--split-share (if h width height)
                                          (cfwm-tree--ratio node))))
      (if h
          (or (cfwm-tree--node-bounds (cfwm-tree--first node) target
                                      x y share height)
              (cfwm-tree--node-bounds (cfwm-tree--second node) target
                                      (+ x share) y (- width share) height))
        (or (cfwm-tree--node-bounds (cfwm-tree--first node) target
                                    x y width share)
            (cfwm-tree--node-bounds (cfwm-tree--second node) target
                                    x (+ y share) width (- height share))))))))

(defun cfwm-tree--set-ratio (node target ratio)
  "Return NODE with split TARGET's ratio updated to RATIO."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node) node)
   ((and (equal (cfwm-tree--first node) (cfwm-tree--first target))
         (equal (cfwm-tree--second node) (cfwm-tree--second target)))
    (cfwm-tree--split (cfwm-tree--axis node) ratio
                      (cfwm-tree--first node) (cfwm-tree--second node)))
   (t (cfwm-tree--split
       (cfwm-tree--axis node) (cfwm-tree--ratio node)
       (cfwm-tree--set-ratio (cfwm-tree--first node) target ratio)
       (cfwm-tree--set-ratio (cfwm-tree--second node) target ratio)))))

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
  "Return NODE with DRAGGED dropped on SIDE (`left'/`right'/`top'/`bottom')."
  (let* ((without (cfwm-tree--without node dragged))
         (target (if (eq target dragged)
                     (car (cfwm-tree--leaves without))
                   target))
         (dragged-node (cfwm-tree--leaf dragged))
         (target-node (cfwm-tree--leaf target)))
    (when (and without target (memq side '(left right top bottom)))
      (cfwm-tree--replace
       without target
       (pcase side
         ('left (cfwm-tree--split 'h 0.5 dragged-node target-node))
         ('right (cfwm-tree--split 'h 0.5 target-node dragged-node))
         ('top (cfwm-tree--split 'v 0.5 dragged-node target-node))
         ('bottom (cfwm-tree--split 'v 0.5 target-node dragged-node)))))))

(defun cfwm-tree--axis-span (node axis)
  "Return how many slots NODE spans along AXIS (`h' or `v').
Same-axis splits sum their children's spans; orthogonal splits take the max so
vertical splits never shrink adjacent horizontal columns."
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
  "Return NODE with every split dividing its length by its same-axis span."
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
  "Return NODE with only AXIS splits rebalanced by same-axis span."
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
  "Return a balanced binary tree of IDS, alternating split axes from AXIS."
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

(defun cfwm-tree--contains-p (node id)
  "Return non-nil when subtree NODE contains window ID."
  (cond
   ((null node) nil)
   ((cfwm-tree--leaf-p node) (eq (cdr node) id))
   (t (or (cfwm-tree--contains-p (cfwm-tree--first node) id)
          (cfwm-tree--contains-p (cfwm-tree--second node) id)))))

(defun cfwm-tree--edge-split (node id edge)
  "Return the deepest split in NODE whose divider sits on EDGE of pane ID.
EDGE is `left', `right', `top' or `bottom'; outer boundaries return nil."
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
  "Return NODE retaining only leaves whose id appears in IDS."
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
  "Return NODE with a leaf for ID split beside the rightmost/bottom leaf."
  (cond
   ((null node) (cfwm-tree--leaf id))
   ((cfwm-tree--leaf-p node)
    (cfwm-tree--split 'h 0.5 node (cfwm-tree--leaf id)))
   (t (cfwm-tree--split (cfwm-tree--axis node) (cfwm-tree--ratio node)
                        (cfwm-tree--first node)
                        (cfwm-tree--append (cfwm-tree--second node) id)))))

(defun cfwm-tree--adjust (tree ids)
  "Return TREE holding exactly IDS, preserving known splits and appending new ids."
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

(defun cfwm-tree--to-index (tree ids)
  "Return TREE with each leaf id replaced by its 0-based index in IDS."
  (cond
   ((null tree) nil)
   ((cfwm-tree--leaf-p tree)
    (cfwm-tree--leaf (or (cl-position (cdr tree) ids) 0)))
   (t (cfwm-tree--split (cfwm-tree--axis tree) (cfwm-tree--ratio tree)
                        (cfwm-tree--to-index (cfwm-tree--first tree) ids)
                        (cfwm-tree--to-index (cfwm-tree--second tree) ids)))))

(defun cfwm-tree--from-index (tree ids)
  "Return TREE with numeric leaves mapped back to IDS, pruning missing entries."
  (cond
   ((null tree) nil)
   ((cfwm-tree--leaf-p tree)
    (let* ((idx (cdr tree))
           (id (and (integerp idx) (>= idx 0) (nth idx ids))))
      (when id (cfwm-tree--leaf id))))
   (t
    (let ((first (cfwm-tree--from-index (cfwm-tree--first tree) ids))
          (second (cfwm-tree--from-index (cfwm-tree--second tree) ids)))
      (cond
       ((null first) second)
       ((null second) first)
       (t (cfwm-tree--split (cfwm-tree--axis tree) (cfwm-tree--ratio tree)
                            first second)))))))

(provide 'childframe-wm-tree)
;;; childframe-wm-tree.el ends here
