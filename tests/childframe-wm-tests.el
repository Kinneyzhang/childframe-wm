;;; -*- lexical-binding: t; -*-
;;; Tests for childframe-wm.  Public behaviour only.

(require 'ert)
(require 'childframe-wm)

(defun cfwm-tests--buffer (&optional name)
  (let ((buffer (generate-new-buffer (or name "*cfwm-test*"))))
    (with-current-buffer buffer (insert "hello"))
    buffer))

(defun cfwm-tests--controller ()
  "A controller that keeps windows exactly where they are put.
The scenarios below assert the geometry they asked for, so they run in the
layout that does not rearrange it; tiling and tree placement have their own." 
  (childframe-wm-create :presenter 'null :workspaces '(main work) :layout 'floating))

(ert-deftest childframe-wm-create-starts-tiled ()
  "A controller made without a layout argument tiles what it opens."
  (let* ((controller (childframe-wm-create :presenter 'null))
         (buffer (cfwm-tests--buffer)))
    (should (eq 'tile (plist-get (childframe-wm-state controller) :layout)))
    (childframe-wm-open controller :buffer buffer :title "one")
    (childframe-wm-open controller :buffer buffer :title "two")
    ;; the tiled layout places every window it is given, which the geometry
    ;; itself only proves in a real frame
    (should (= 2 (childframe-wm-retile controller))))
  (should (eq 'floating
              (plist-get (childframe-wm-state
                          (childframe-wm-create :presenter 'null :layout 'floating))
                         :layout))))

(ert-deftest childframe-wm-create-describes-itself ()
  "A new controller starts on its first workspace with no windows."
  (let ((state (childframe-wm-state (cfwm-tests--controller))))
    (should (equal 'main (plist-get state :active)))
    (should (equal '(main work) (plist-get state :workspaces)))
    (should (null (plist-get state :stack)))
    (should (null (plist-get state :focused)))))

(ert-deftest childframe-wm-create-rejects-bad-workspaces ()
  "Workspaces must be a nonempty list of unique symbols."
  (should-error (childframe-wm-create :workspaces '(main main)) :type 'childframe-wm-error)
  (should-error (childframe-wm-create :workspaces '("main")) :type 'childframe-wm-error))

(ert-deftest childframe-wm-open-describes-the-window ()
  "Opening a buffer records one window with the requested title and geometry."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer)))
    (let ((id (childframe-wm-open controller :buffer buffer
                                  :title "notes" :intent '(rect 10 20 400 200))))
      (should (symbolp id))
      (let ((state (childframe-wm-windows controller)))
        (should (= 1 (length state)))
        (should (eq id (plist-get (car state) :id)))
        (should (equal "notes" (plist-get (car state) :title)))
        (should (equal '(10 20 400 200) (plist-get (car state) :rect)))
        (should (eq 'main (plist-get (car state) :workspace)))
        (should (eq 'normal (plist-get (car state) :state)))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-open-defaults-to-the-buffer-name-and-a-rect ()
  "Without a title or an intent the window takes the buffer name and the default rectangle."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer "*cfwm-named*")))
    (let* ((id (childframe-wm-open controller :buffer buffer))
           (state (childframe-wm-window controller id)))
      (should (equal "*cfwm-named*" (plist-get state :title)))
      (should (equal 4 (length (plist-get state :rect)))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-open-rejects-invalid-input ()
  "A dead buffer, an unknown policy, a bad dismiss or rect, or an unknown workspace signals."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer))
         (gone (generate-new-buffer "gone")))
    (kill-buffer gone)
    (should-error (childframe-wm-open controller :buffer gone) :type 'childframe-wm-error)
    (should-error (childframe-wm-open controller :buffer buffer :close 'explode)
                  :type 'childframe-wm-error)
    (should-error (childframe-wm-open controller :buffer buffer :dismiss "soon")
                  :type 'childframe-wm-error)
    (should-error (childframe-wm-open controller :buffer buffer :intent '(rect 0 0 0 4))
                  :type 'childframe-wm-error)
    (should-error (childframe-wm-open controller :buffer buffer :intent '(floating 1 2))
                  :type 'childframe-wm-error)
    (should-error (childframe-wm-open controller :buffer buffer :workspace 'nope)
                  :type 'childframe-wm-error)
    (kill-buffer buffer)))

(ert-deftest childframe-wm-close-keeps-the-buffer-by-default ()
  "The default close policy leaves the content alone and the second close is a no-op."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer)))
    (let ((id (childframe-wm-open controller :buffer buffer)))
      (should (childframe-wm-close controller id))
      (should (buffer-live-p buffer))
      (should (null (childframe-wm-close controller id)))
      (should (null (childframe-wm-windows controller))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-close-kills-when-asked ()
  "A kill close policy kills the buffer it was told to own."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer)))
    (let ((id (childframe-wm-open controller :buffer buffer :close 'kill)))
      (should (childframe-wm-close controller id))
      (should-not (buffer-live-p buffer)))))

(ert-deftest childframe-wm-focus-orders-the-stack ()
  "Focusing an older window moves it to the top of the stack."
  (let* ((controller (cfwm-tests--controller))
         (first (childframe-wm-open controller :buffer (cfwm-tests--buffer)))
         (second (childframe-wm-open controller :buffer (cfwm-tests--buffer))))
    (should (eq second (plist-get (childframe-wm-state controller) :focused)))
    (should (eq first (childframe-wm-focus controller first)))
    (let ((state (childframe-wm-state controller)))
      (should (eq first (plist-get state :focused)))
      (should (equal (list first second) (plist-get state :stack))))
    (should-error (childframe-wm-focus controller 'missing) :type 'childframe-wm-error)))

(ert-deftest childframe-wm-close-returns-focus-to-the-newest-live-window ()
  "Closing the focused window focuses the newest window that is still open."
  (let* ((controller (cfwm-tests--controller))
         (first (childframe-wm-open controller :buffer (cfwm-tests--buffer)))
         (second (childframe-wm-open controller :buffer (cfwm-tests--buffer)))
         (third (childframe-wm-open controller :buffer (cfwm-tests--buffer))))
    (childframe-wm-close controller third)
    (let ((state (childframe-wm-state controller)))
      (should (eq second (plist-get state :focused)))
      (should (equal (list second first) (plist-get state :stack))))))

(ert-deftest childframe-wm-open-switches-workspace ()
  "Opening into another workspace makes it the active one."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer)))
    (let ((id (childframe-wm-open controller :buffer buffer :workspace 'work)))
      (should (eq 'work (plist-get (childframe-wm-state controller) :active)))
      (should (eq 'work (plist-get (childframe-wm-window controller id) :workspace))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-state-is-detached ()
  "Callers can retain the returned state without changing the controller."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer)))
    (let* ((id (childframe-wm-open controller :buffer buffer :intent '(rect 1 2 30 40)))
           (state (childframe-wm-window controller id)))
      (setf (nth 1 (plist-get state :rect)) 999)
      (should (equal '(1 2 30 40)
                     (plist-get (childframe-wm-window controller id) :rect))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-open-buffer-uses-the-default-controller ()
  "The interactive entry creates a default controller and titles from the buffer."
  (let ((childframe-wm-default-controller (cfwm-tests--controller))
        (buffer (cfwm-tests--buffer "*cfwm-interactive*")))
    (let* ((id (childframe-wm-open-buffer buffer))
           (state (childframe-wm-window childframe-wm-default-controller id)))
      (should (symbolp id))
      (should (equal "*cfwm-interactive*" (plist-get state :title)))
      (should (eq id (plist-get (childframe-wm-state childframe-wm-default-controller)
                                :focused))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-cycle-and-close-use-the-stack ()
  "Cycle walks the stack and close-focused removes the newest window."
  (let ((childframe-wm-default-controller (cfwm-tests--controller))
        (first-buffer (cfwm-tests--buffer))
        (second-buffer (cfwm-tests--buffer)))
    (let ((first (childframe-wm-open-buffer first-buffer))
          (second (childframe-wm-open-buffer second-buffer)))
      (should (eq second (plist-get (childframe-wm-state childframe-wm-default-controller)
                                    :focused)))
      (should (eq first (childframe-wm-cycle)))
      (should (eq first (plist-get (childframe-wm-state childframe-wm-default-controller)
                                   :focused)))
      (should (childframe-wm-close-focused))
      (should (null (childframe-wm-window childframe-wm-default-controller first)))
      (should (childframe-wm-window childframe-wm-default-controller second)))
    (kill-buffer first-buffer)
    (kill-buffer second-buffer)))

(ert-deftest childframe-wm-minimize-hides-and-restores ()
  "Minimize keeps the record, moves the focus and restore brings it back."
  (let* ((controller (cfwm-tests--controller))
         (first-buffer (cfwm-tests--buffer))
         (second-buffer (cfwm-tests--buffer))
         (first (childframe-wm-open controller :buffer first-buffer :title "first"))
         (second (childframe-wm-open controller :buffer second-buffer :title "second")))
    (should (childframe-wm-minimize controller second))
    (should (eq 'minimized (plist-get (childframe-wm-window controller second) :state)))
    (should (eq first (plist-get (childframe-wm-state controller) :focused)))
    (should (childframe-wm-restore controller second))
    (should (eq 'normal (plist-get (childframe-wm-window controller second) :state)))
    (should (eq second (plist-get (childframe-wm-state controller) :focused)))
    (kill-buffer first-buffer)
    (kill-buffer second-buffer)))

(ert-deftest childframe-wm-focus-restores-a-minimized-window ()
  "Focusing a minimized window shows it again."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer))
         (id (childframe-wm-open controller :buffer buffer :title "solo")))
    (childframe-wm-minimize controller id)
    (should (null (plist-get (childframe-wm-state controller) :focused)))
    (childframe-wm-focus controller id)
    (should (eq 'normal (plist-get (childframe-wm-window controller id) :state)))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-workspace-switch-hides-the-others ()
  "Switching a workspace makes its own windows visible and hides the rest."
  (let* ((controller (cfwm-tests--controller))
         (main-buffer (cfwm-tests--buffer))
         (work-buffer (cfwm-tests--buffer))
         (main-id (childframe-wm-open controller :buffer main-buffer :title "m"))
         (work-id (childframe-wm-open controller :buffer work-buffer :title "w"
                                      :workspace 'work)))
    (should (eq 'work (plist-get (childframe-wm-state controller) :active)))
    (should (plist-get (childframe-wm-window controller work-id) :visible))
    (should-not (plist-get (childframe-wm-window controller main-id) :visible))
    (childframe-wm-switch-workspace controller 'main)
    (should (plist-get (childframe-wm-window controller main-id) :visible))
    (should-not (plist-get (childframe-wm-window controller work-id) :visible))
    (should (eq main-id (plist-get (childframe-wm-state controller) :focused)))
    (kill-buffer main-buffer)
    (kill-buffer work-buffer)))

(ert-deftest childframe-wm-geometry-moves-resizes-and-maximizes ()
  "Move, resize and maximize keep the record in step with the window."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer))
         (id (childframe-wm-open controller :buffer buffer :title "geo"
                                 :intent '(rect 10 20 400 300))))
    ;; The parent frame's own geometry decides where a window may go, so the
    ;; assertions follow the deltas instead of a fixed origin.
    (let* ((start (plist-get (childframe-wm-window controller id) :rect))
           (moved (childframe-wm-move controller id 20 20))
           (sized (childframe-wm-resize controller id 100 60)))
      (should (equal (+ 20 (nth 0 start)) (nth 0 moved)))
      (should (equal (+ 20 (nth 1 start)) (nth 1 moved)))
      (should (equal (+ (nth 2 moved) 100) (nth 2 sized)))
      (should (equal (+ (nth 3 moved) 60) (nth 3 sized)))
      (should (equal sized (plist-get (childframe-wm-window controller id) :rect)))
      (childframe-wm-maximize controller id)
      (should (plist-get (childframe-wm-window controller id) :maximized))
      (should-not (equal sized (plist-get (childframe-wm-window controller id) :rect)))
      (childframe-wm-unmaximize controller id)
      (should-not (plist-get (childframe-wm-window controller id) :maximized))
      (should (equal sized (plist-get (childframe-wm-window controller id) :rect))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-close-policies-release-the-content ()
  "Bury keeps the buffer, kill removes it and stop leaves it alone."
  (let ((controller (cfwm-tests--controller)))
    (let* ((keep (cfwm-tests--buffer))
           (id (childframe-wm-open controller :buffer keep :title "keep" :close 'bury)))
      (childframe-wm-close controller id)
      (should (buffer-live-p keep)))
    (let* ((doomed (cfwm-tests--buffer))
           (id (childframe-wm-open controller :buffer doomed :title "doomed" :close 'kill)))
      (childframe-wm-close controller id)
      (should-not (buffer-live-p doomed)))
    (let* ((kept (cfwm-tests--buffer))
           (id (childframe-wm-open controller :buffer kept :title "kept" :close 'stop)))
      (childframe-wm-close controller id)
      (should (buffer-live-p kept))
      (kill-buffer kept))))

(ert-deftest childframe-wm-dismiss-closes-after-its-delay ()
  "A numeric dismiss policy closes the window on its own."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer))
         (id (childframe-wm-open controller :buffer buffer :title "brief" :dismiss 0.05)))
    (should (childframe-wm-window controller id))
    (sleep-for 0.3)
    (should-not (childframe-wm-window controller id))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-session-round-trips ()
  "A saved session reopens the same windows with their geometry."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer))
         (file (make-temp-file "cfwm-session" nil ".el"))
         (id (childframe-wm-open controller :buffer buffer :title "kept"
                                 :intent '(rect 15 25 350 250))))
    (unwind-protect
        (progn
          (childframe-wm-save-session controller file)
          (let* ((saved (with-temp-buffer
                          (insert-file-contents file)
                          (read (current-buffer))))
                 (entry (car (plist-get saved :windows))))
            (should (equal "kept" (plist-get entry :title)))
            (should (equal '(15 25 350 250) (plist-get entry :rect)))
            (should (eq 'main (plist-get entry :workspace)))))
      (childframe-wm-close controller id)
      (delete-file file)
      (kill-buffer buffer))))

(ert-deftest childframe-wm-dock-mode-edits-the-tab-bar ()
  "The dock mode adds its formatter to the tab bar and takes it away again."
  (unwind-protect
      (progn
        (childframe-wm-dock-mode 1)
        (should (memq 'childframe-wm-dock-tabs tab-bar-format))
        (childframe-wm-dock-mode -1)
        (should-not (memq 'childframe-wm-dock-tabs tab-bar-format)))
    (childframe-wm-dock-mode -1)))

(ert-deftest childframe-wm-nudge-moves-and-resizes ()
  "One arrow key moves the focused window, Shift plus an arrow resizes it."
  (let* ((childframe-wm-default-controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer))
         (id (childframe-wm-open-buffer buffer)))
    (let* ((start (plist-get (childframe-wm-window childframe-wm-default-controller id)
                             :rect))
           (step childframe-wm-nudge-step))
      (setq last-command-event 'right)
      (childframe-wm-nudge)
      (should (equal (list (+ step (nth 0 start)) (nth 1 start)
                           (nth 2 start) (nth 3 start))
                     (plist-get (childframe-wm-window childframe-wm-default-controller id)
                                :rect)))
      (setq last-command-event 'S-down)
      (childframe-wm-nudge)
      (should (equal (list (+ step (nth 0 start)) (nth 1 start)
                           (nth 2 start) (+ step (nth 3 start)))
                     (plist-get (childframe-wm-window childframe-wm-default-controller id)
                                :rect))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-toggle-maximize-round-trips ()
  "The toggle maximizes once and restores on the second call."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer))
         (id (childframe-wm-open controller :buffer buffer :title "t")))
    (childframe-wm-toggle-maximize controller id)
    (should (plist-get (childframe-wm-window controller id) :maximized))
    (childframe-wm-toggle-maximize controller id)
    (should-not (plist-get (childframe-wm-window controller id) :maximized))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-dock-shows-the-active-workspace ()
  "The dock lists the windows of the active workspace and marks minimized ones."
  (let* ((childframe-wm-default-controller (cfwm-tests--controller))
         (main-buffer (cfwm-tests--buffer "*dock-main*"))
         (work-buffer (cfwm-tests--buffer "*dock-work*"))
         (main-id (childframe-wm-open-buffer main-buffer)))
    (let ((work-id (childframe-wm-open childframe-wm-default-controller
                                       :buffer work-buffer :title "work-one"
                                       :workspace 'work)))
      (childframe-wm-switch-workspace childframe-wm-default-controller 'main)
      (let ((dock (childframe-wm-dock-labels)))
        (should (string-match-p "dock-main" dock))
        (should-not (string-match-p "work-one" dock))
        (childframe-wm-minimize childframe-wm-default-controller main-id)
        (let ((minimized-dock (childframe-wm-dock-labels)))
          (should (string-match-p "dock-main" minimized-dock))
          (should (string-match-p "◦" minimized-dock))))
      (childframe-wm-close childframe-wm-default-controller work-id))
    (kill-buffer main-buffer)
    (kill-buffer work-buffer)))

(ert-deftest childframe-wm-open-records-the-input-and-fit-policies ()
  "KEYS nil is recorded and FIT is reported, so a presenter can honour them."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer)))
    (let* ((id (childframe-wm-open controller :buffer buffer :title "quiet" :keys nil))
           (state (childframe-wm-window controller id)))
      (should-not (plist-get state :keys)))
    (let* ((id (childframe-wm-open controller :buffer buffer :title "fit" :fit t))
           (state (childframe-wm-window controller id)))
      (should (plist-get state :fit)))
    (kill-buffer buffer)))

(provide 'childframe-wm-tests)
;;; childframe-wm-tests.el ends here

(ert-deftest childframe-wm-drops-keep-every-pane-the-same-width ()
  "Dropping panes on each other never squeezes one of them narrower.
A drop turns the target into a split, and a split nested in a split on the same
axis divides that pane's share again; four drops in a row used to leave a
column 176 pixels wide out of 1440.  The frame is given a real size first: in a
batch frame of 80 by 80 pixels the gutter alone is most of a pane's cell, so the
widths would say nothing about balance."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let ((controller (cfwm-tests--controller)))
            (dotimes (i 4)
              (childframe-wm-open controller
                                  :title (format "w%d" (1+ i))
                                  :buffer (cfwm-tests--buffer)))
            (childframe-wm-set-layout controller 'tree)
            ;; a fixed sequence: random sides build a different tree on every
            ;; run, and the point is the arrangement, not the draw
            (let ((sides '(left top left top left top)))
              (dolist (side sides)
                (let* ((ids (mapcar (lambda (pane) (plist-get pane :id))
                                    (childframe-wm-windows controller)))
                       (dragged (car ids))
                       (target (cadr ids)))
                  (childframe-wm-tree-drop controller dragged target side))))
            (let* ((panes (childframe-wm-windows controller))
                   (rects (mapcar (lambda (pane) (plist-get pane :rect)) panes))
                   (widths (mapcar (lambda (r) (nth 2 r)) rects))
                   (left (apply #'min (mapcar #'car rects)))
                   (right (apply #'max (mapcar (lambda (r) (+ (car r) (nth 2 r)))
                                               rects)))
                   (third (/ (- right left) 3)))
              (should (= 4 (length panes)))
              ;; no pane may end up squeezed into a fraction of the frame: the
              ;; regression this guards left one of them at 176 of 1440 pixels
              (should (>= (apply #'min widths) third)))))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

;;;; Tabs

(defun cfwm-tests--pane (controller id)
  "Return the state plist of pane ID."
  (cl-find id (childframe-wm-windows controller) :key (lambda (p) (plist-get p :id))))

(defun cfwm-tests--titles (controller &optional id)
  "Return the tab titles of pane ID, or of the only pane."
  (let* ((panes (childframe-wm-windows controller))
         (id (or id (plist-get (car panes) :id)))
         (pane (cfwm-tests--pane controller id)))
    (mapcar (lambda (tab) (plist-get tab :title))
            (plist-get pane :tabs))))

(ert-deftest childframe-wm-open-starts-with-one-tab ()
  "A new pane shows one tab, named after the buffer."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer "*first*")))
    (childframe-wm-open controller :buffer buffer :title "first")
    (should (equal '("first") (cfwm-tests--titles controller)))
    (should (equal '("first")
                   (mapcar (lambda (tab) (plist-get tab :title))
                           (plist-get (car (childframe-wm-windows controller))
                                      :tabs))))))

(ert-deftest childframe-wm-tab-add-appends-and-shows ()
  "Adding a tab makes it the one the pane shows."
  (let* ((controller (cfwm-tests--controller))
         (first (cfwm-tests--buffer "*one*"))
         (second (cfwm-tests--buffer "*two*"))
         (id (childframe-wm-open controller :buffer first :title "one")))
    (childframe-wm-tab-add controller id second "two")
    (should (equal '("one" "two") (cfwm-tests--titles controller id)))
    (should (equal "two" (plist-get (cfwm-tests--pane controller id) :title)))
    (should (eq second (plist-get (cfwm-tests--pane controller id) :buffer)))))

(ert-deftest childframe-wm-tab-next-wraps ()
  "Walking the strip wraps at both ends."
  (let* ((controller (cfwm-tests--controller))
         (id (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "a")))
    (childframe-wm-tab-add controller id (cfwm-tests--buffer) "b")
    (childframe-wm-tab-add controller id (cfwm-tests--buffer) "c")
    (should (equal "c" (plist-get (cfwm-tests--pane controller id) :title)))
    (childframe-wm-tab-next controller id 1)
    (should (equal "a" (plist-get (cfwm-tests--pane controller id) :title)))
    (childframe-wm-tab-next controller id -1)
    (should (equal "c" (plist-get (cfwm-tests--pane controller id) :title)))))

(ert-deftest childframe-wm-tab-close-keeps-the-pane-alive ()
  "Closing one of several tabs shows another tab, not an empty pane."
  (let* ((controller (cfwm-tests--controller))
         (id (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "a")))
    (childframe-wm-tab-add controller id (cfwm-tests--buffer) "b")
    (childframe-wm-tab-close controller id)
    (should (equal '("a") (cfwm-tests--titles controller id)))
    (should (= 1 (length (childframe-wm-windows controller))))))

(ert-deftest childframe-wm-tab-close-last-closes-the-pane ()
  "A pane with no tab left closes."
  (let* ((controller (cfwm-tests--controller))
         (id (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "a")))
    (childframe-wm-tab-close controller id)
    (should (null (childframe-wm-windows controller)))))

;;;; Splitting and undo

(ert-deftest childframe-wm-split-shows-the-same-buffer ()
  "Splitting a pane makes a second pane with the same content and its own id."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer))
         (id (childframe-wm-open controller :buffer buffer :title "notes")))
    (childframe-wm-set-layout controller 'tree)
    (let ((new (childframe-wm-split controller id 'right)))
      (should (not (eq id new)))
      (should (= 2 (length (childframe-wm-windows controller))))
      (should (eq buffer (plist-get (cfwm-tests--pane controller new) :buffer)))
      (should (equal "notes" (plist-get (cfwm-tests--pane controller new) :title))))))

(ert-deftest childframe-wm-undo-closes-the-pane-a-split-made ()
  "Undo takes the layout back and removes the pane the split added."
  (let* ((controller (cfwm-tests--controller))
         (id (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "a"))
         (id2 (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "b")))
    (ignore id2)
    (childframe-wm-set-layout controller 'tree)
    (childframe-wm-split controller id 'bottom)
    (should (= 3 (length (childframe-wm-windows controller))))
    (childframe-wm-undo controller)
    (should (= 2 (length (childframe-wm-windows controller))))))

;;;; Workspaces

(ert-deftest childframe-wm-add-workspace-appends-and-switches ()
  "A new workspace becomes the active one and keeps the old one."
  (let ((controller (cfwm-tests--controller)))
    (childframe-wm-add-workspace controller 'docs)
    (let ((state (childframe-wm-state controller)))
      (should (member 'docs (plist-get state :workspaces)))
      (should (eq 'docs (plist-get state :active))))))

(ert-deftest childframe-wm-move-workspace-keeps-tabs ()
  "Moving a pane to another workspace takes its tabs and leaves the layout."
  (let* ((controller (cfwm-tests--controller))
         (id (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "a"))
         (other (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "b")))
    (ignore other)
    (childframe-wm-set-layout controller 'tree)
    (childframe-wm-move-workspace controller id 'work)
    (should (eq 'work (plist-get (cfwm-tests--pane controller id) :workspace)))
    (should (equal '("a") (cfwm-tests--titles controller id)))))

;;;; Session

(ert-deftest childframe-wm-session-carries-the-tree-and-tabs ()
  "A saved session records the arrangement and every tab."
  (let* ((controller (cfwm-tests--controller))
         (id (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "one")))
    (childframe-wm-tab-add controller id (cfwm-tests--buffer) "two")
    (childframe-wm-set-layout controller 'tree)
    (let ((saved (childframe-wm-session controller)))
      (should (= 2 (plist-get saved :version)))
      (should (equal 'tree (plist-get saved :layout)))
      (should (plist-get saved :tree))
      (should (equal '("one" "two")
                     (mapcar (lambda (tab) (plist-get tab :title))
                             (plist-get (car (plist-get saved :windows)) :tabs)))))))

(ert-deftest childframe-wm-restore-rebuilds-tabs-and-geometry ()
  "Restoring a session puts every tab back where it was."
  (let* ((controller (cfwm-tests--controller))
         (file (make-temp-file "cfwm-session" nil ".el"))
         (first (cfwm-tests--buffer "*alpha*"))
         (second (cfwm-tests--buffer "*beta*"))
         (id (childframe-wm-open controller :buffer first :title "alpha"
                                 :intent '(rect 0 0 300 300))))
    (childframe-wm-tab-add controller id second "beta")
    (childframe-wm-set-layout controller 'tree)
    (let ((rect-before (plist-get (cfwm-tests--pane controller id) :rect)))
      (childframe-wm-save-session controller file)
      (let ((fresh (cfwm-tests--controller)))
        (childframe-wm-restore-session file fresh)
        (let ((panes (childframe-wm-windows fresh)))
          (should (= 1 (length panes)))
          (should (equal '("alpha" "beta")
                         (mapcar (lambda (tab) (plist-get tab :title))
                                 (plist-get (car panes) :tabs))))
          (should (equal rect-before (plist-get (car panes) :rect))))))))

(ert-deftest childframe-wm-undo-brings-back-a-closed-tab ()
  "Undo restores a tab that was closed, with its buffer."
  (let* ((controller (cfwm-tests--controller))
         (id (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "a"))
         (second (cfwm-tests--buffer "*b*")))
    (childframe-wm-set-layout controller 'tree)
    (childframe-wm-tab-add controller id second "b")
    (should (equal '("a" "b") (cfwm-tests--titles controller id)))
    (childframe-wm-tab-close controller id)
    (should (equal '("a") (cfwm-tests--titles controller id)))
    (childframe-wm-undo controller)
    (should (equal '("a" "b") (cfwm-tests--titles controller id)))))

(ert-deftest childframe-wm-tab-move-keeps-both-panes-tabs-right ()
  "Moving one tab leaves the rest behind, and moving the last one closes the pane."
  (let* ((controller (cfwm-tests--controller))
         (one (cfwm-tests--buffer))
         (two (cfwm-tests--buffer "*two*"))
         (three (cfwm-tests--buffer "*three*"))
         (from (childframe-wm-open controller :buffer one :title "one"))
         (to (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "other")))
    (childframe-wm-set-layout controller 'tree)
    (childframe-wm-tab-add controller from two "two")
    (childframe-wm-tab-add controller from three "three")
    ;; one of three: the source keeps the other two
    (let ((tab (plist-get (nth 1 (plist-get (cfwm-tests--pane controller from) :tabs)) :id)))
      (should (childframe-wm-tab-move controller from tab controller to 0))
      (should (equal '("one" "three") (cfwm-tests--titles controller from)))
      (should (equal '("two" "other") (cfwm-tests--titles controller to))))
    ;; the second one leaves the pane with a single tab
    (let ((tab (plist-get (car (plist-get (cfwm-tests--pane controller from) :tabs)) :id)))
      (should (childframe-wm-tab-move controller from tab controller to 0))
      (should (equal '("three") (cfwm-tests--titles controller from)))
      (should (equal '("one" "two" "other") (cfwm-tests--titles controller to))))
    ;; the last one: the emptied pane closes
    (let ((tab (plist-get (car (plist-get (cfwm-tests--pane controller from) :tabs)) :id)))
      (should (childframe-wm-tab-move controller from tab controller to 0))
      (should (null (cfwm-tests--pane controller from)))
      (should (equal '("three" "one" "two" "other") (cfwm-tests--titles controller to))))))

(ert-deftest childframe-wm-rename-workspace-moves-its-panes ()
  "Renaming a workspace takes its panes and refuses a name already in use."
  (let* ((controller (cfwm-tests--controller))
         (id (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "a")))
    (childframe-wm-move-workspace controller id 'work)
    (childframe-wm-switch-workspace controller 'work)
    (childframe-wm-rename-workspace controller 'work 'docs)
    (let ((state (childframe-wm-state controller)))
      (should (member 'docs (plist-get state :workspaces)))
      (should-not (member 'work (plist-get state :workspaces)))
      (should (eq 'docs (plist-get state :active)))
      (should (eq 'docs (plist-get (cfwm-tests--pane controller id) :workspace))))
    (should-error (childframe-wm-rename-workspace controller 'docs 'main)
                  :type 'childframe-wm-error)))


(ert-deftest childframe-wm-close-releases-every-tab ()
  "Closing a pane applies its close policy to all of its tabs."
  (let* ((controller (cfwm-tests--controller))
         (first (cfwm-tests--buffer "*one*"))
         (second (cfwm-tests--buffer "*two*"))
         (id (childframe-wm-open controller :buffer first :title "one"
                                 :close 'bury)))
    (childframe-wm-tab-add controller id second "two")
    (childframe-wm-close controller id)
    (should (buffer-live-p second))
    (should (buffer-live-p first))))


(ert-deftest childframe-wm-gap-separates-panes-evenly ()
  "The gap is one number: it separates neighbours and holds at the edges.
A pane left free of space would show the frame behind it, so the rectangles
tile the area and the panes paint the gutter themselves."
  (let* ((controller (cfwm-tests--controller))
         (one (cfwm-tests--buffer "*gap-one*"))
         (two (cfwm-tests--buffer "*gap-two*"))
         (_left (childframe-wm-open controller :buffer one :title "one"))
         (_right (childframe-wm-open controller :buffer two :title "two")))
    (childframe-wm-set-layout controller 'tree)
    (childframe-wm-set-tile-gap 8)
    (let* ((rects (mapcar (lambda (pane) (plist-get pane :rect))
                          (childframe-wm-windows controller)))
           (a (nth 0 rects))
           (b (nth 1 rects))
           (l (if (< (nth 0 a) (nth 0 b)) a b))
           (r (if (< (nth 0 a) (nth 0 b)) b a)))
      ;; the rectangles leave the gap less the two one pixel outlines, which
      ;; the panes draw themselves
      (should (= 6 (- (nth 0 r) (+ (nth 0 l) (nth 2 l)))))
      (childframe-wm-set-tile-gap 16)
      (setq rects (mapcar (lambda (pane) (plist-get pane :rect))
                          (childframe-wm-windows controller))
            a (nth 0 rects)
            b (nth 1 rects)
            l (if (< (nth 0 a) (nth 0 b)) a b)
            r (if (< (nth 0 a) (nth 0 b)) b a))
      (should (= 14 (- (nth 0 r) (+ (nth 0 l) (nth 2 l)))))
      (should (= 16 childframe-wm-tile-gap)))))


(ert-deftest childframe-wm-palette-reads-in-both-themes ()
  "The palette keeps its relationships in a light theme and in a dark one.
Every role is derived from the theme's own background and foreground, so the
panes have to lift off the desk, the outline has to be visible, the chips have
to stay readable and the muted label has to remain legible in either palette."
  (dolist (theme '(("light" "#ffffff" "#101010") ("dark" "#1e1e1e" "#dddddd")))
    (cl-destructuring-bind (name background foreground) theme
      (let* ((palette (childframe-wm-palette-for background foreground))
             (surface (plist-get palette :surface))
             (canvas (plist-get palette :canvas))
             (bar (plist-get palette :bar))
             (ink (plist-get palette :ink))
             (muted (plist-get palette :ink-muted)))
        (should (>= (childframe-wm-palette-contrast ink surface) 7.0))
        (should (>= (childframe-wm-palette-contrast (plist-get palette :line) surface) 1.10))
        (should (not (equal surface canvas)))
        (should (>= (childframe-wm-palette-contrast muted bar) 4.5))
        (dolist (chip (plist-get palette :chips))
          (let ((chip-ink (cdr (childframe-wm-palette-chip palette
                                                (cl-position chip
                                                             (plist-get palette :chips))))))
            (should (>= (childframe-wm-palette-contrast chip-ink chip) 4.5))))
        (should (stringp (plist-get palette :accent)))
        (cl-assert (stringp surface) nil "%s surface" name)))))



(defun cfwm-tests--place (controller id rect)
  "Put pane ID at RECT through the public geometry commands."
  (let* ((pane (cfwm-tests--pane controller id))
         (now (plist-get pane :rect)))
    (childframe-wm-move controller id (- (nth 0 rect) (nth 0 now))
                        (- (nth 1 rect) (nth 1 now)))
    (childframe-wm-resize controller id (- (nth 2 rect) (nth 2 now))
                          (- (nth 3 rect) (nth 3 now)))
    (plist-get (cfwm-tests--pane controller id) :rect)))

(ert-deftest childframe-wm-focus-goes-the-way-it-is-told ()
  "A direction command lands on the pane whose centre lies that way.
The nearest centre wins, so a pane beside the current one is chosen even when
the two are different sizes, which is what `windmove' does for real windows."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 300 220)
          (let* ((controller (cfwm-tests--controller))
                 (buffer (cfwm-tests--buffer))
                 (middle (childframe-wm-open controller :buffer buffer :title "middle"))
                 (right (childframe-wm-open controller :buffer buffer :title "right"))
                 (left (childframe-wm-open controller :buffer buffer :title "left"))
                 (below (childframe-wm-open controller :buffer buffer :title "below"))
                 (above (childframe-wm-open controller :buffer buffer :title "above"))
                 (focused (lambda () (plist-get (childframe-wm-state controller) :focused))))
            (cfwm-tests--place controller middle '(100 40 80 40))
            (cfwm-tests--place controller right '(180 40 80 40))
            (cfwm-tests--place controller left '(20 40 80 40))
            (cfwm-tests--place controller below '(100 80 80 40))
            (cfwm-tests--place controller above '(100 0 80 40))
            (childframe-wm-focus controller middle)
            (childframe-wm-focus-right controller)
            (should (eq (funcall focused) right))
            (childframe-wm-focus controller middle)
            (childframe-wm-focus-left controller)
            (should (eq (funcall focused) left))
            (childframe-wm-focus controller middle)
            (childframe-wm-focus-down controller)
            (should (eq (funcall focused) below))
            (childframe-wm-focus controller middle)
            (childframe-wm-focus-up controller)
            (should (eq (funcall focused) above))
            ;; nothing lies beyond the right pane, and saying so beats moving
            (childframe-wm-focus controller right)
            (should-error (childframe-wm-focus-right controller) :type 'user-error)))
      (set-frame-size (selected-frame) (car size) (cdr size)))))


(ert-deftest childframe-wm-restore-replaces-what-is-open ()
  "Restoring into a controller that still has panes does not double them.
A session is the arrangement the user left, so the panes that come back are the
saved ones, not the saved ones plus whatever happened to be open."
  (let* ((controller (cfwm-tests--controller))
         (file (make-temp-file "cfwm-session" nil ".el"))
         (buffer (cfwm-tests--buffer "*saved*"))
         (id (childframe-wm-open controller :buffer buffer :title "saved")))
    (ignore id)
    (childframe-wm-set-layout controller 'tree)
    (childframe-wm-save-session controller file)
    (let ((live (cfwm-tests--controller)))
      (childframe-wm-open live :buffer (cfwm-tests--buffer "*live*") :title "live")
      (childframe-wm-restore-session file live)
      (let ((panes (childframe-wm-windows live)))
        (should (= 1 (length panes)))
        (should (equal '("saved")
                       (mapcar (lambda (tab) (plist-get tab :title))
                               (plist-get (car panes) :tabs))))))))


(ert-deftest childframe-wm-restore-keeps-each-pane-in-its-place ()
  "Restoring a tree puts every pane back where it was, not just every title.
The arrangement is built by splitting, so the tree and the rectangles describe
the same thing; a saved index counted in a different order would then show up as
contents that come back in their neighbours' places."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 300 120)
          (let* ((controller (cfwm-tests--controller))
                 (file (make-temp-file "cfwm-tree" nil ".el"))
                 (buffer (cfwm-tests--buffer))
                 (a (childframe-wm-open controller :buffer buffer :title "a"))
                 (b (childframe-wm-split controller a 'right))
                 (c (childframe-wm-split controller a 'bottom))
                 (d (childframe-wm-split controller b 'bottom))
                 (places nil))
            (ignore c d)
            (childframe-wm-set-layout controller 'tree)
            (childframe-wm-retile controller)
            (setq places (mapcar (lambda (pane)
                                   (cons (plist-get pane :title) (plist-get pane :rect)))
                                 (childframe-wm-windows controller)))
            (should (= 4 (length places)))
            (childframe-wm-save-session controller file)
            (let ((fresh (cfwm-tests--controller)))
              (childframe-wm-restore-session file fresh)
              (let ((restored (mapcar (lambda (pane)
                                        (cons (plist-get pane :title)
                                              (plist-get pane :rect)))
                                      (childframe-wm-windows fresh))))
                (should (equal (sort (copy-sequence places)
                                     (lambda (one other) (string< (car one) (car other))))
                               (sort (copy-sequence restored)
                                     (lambda (one other) (string< (car one) (car other))))))))))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-a-pane-without-a-record-does-nothing ()
  "A command aimed at a pane that is gone answers, it does not crash.
A reload builds a fresh controller while the frames of the old one are still on
screen, so a command can name a window the controller no longer knows.  The
answer has to be the package's own error, not a signal from inside a record
accessor, and the calls that only report a state say nil."
  (let* ((controller (cfwm-tests--controller))
         (buffer (cfwm-tests--buffer "*gone*"))
         (id (childframe-wm-open controller :buffer buffer :title "gone")))
    (ignore id)
    (childframe-wm-close controller id)
    (should (null (childframe-wm-close controller id)))
    (should (null (childframe-wm-minimize controller id)))
    (dolist (call (list (lambda () (childframe-wm-focus controller id))
                        (lambda () (childframe-wm-maximize controller id))
                        (lambda () (childframe-wm-move controller id 1 1))))
      (should-error (funcall call) :type 'childframe-wm-error))))

(ert-deftest childframe-wm-edge-resize-follows-the-layout ()
  "A boundary drag changes what the layout owns and nothing else.
In a tree arrangement the neighbour across the boundary gives up the space, so
the panes stay tiled and the areas still add up; a floating pane changes size
alone, because nothing shares its edges."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 300 120)
          (let* ((controller (cfwm-tests--controller))
                 (buffer (cfwm-tests--buffer))
                 (one (childframe-wm-open controller :buffer buffer :title "one"))
                 (two (childframe-wm-split controller one 'right))
                 (rect-of (lambda (id)
                            (plist-get (childframe-wm-window controller id) :rect))))
            (childframe-wm-set-layout controller 'tree)
            (childframe-wm-retile controller)
            (let* ((left (funcall rect-of one))
                   (right (funcall rect-of two))
                   (gap (- (nth 0 right) (+ (nth 0 left) (nth 2 left))))
                   (total (+ (nth 2 left) (nth 2 right))))
              ;; the first child's right edge is the shared boundary
              (childframe-wm-resize-edge controller one 'right 90)
              (let* ((left2 (funcall rect-of one))
                     (right2 (funcall rect-of two))
                     (moved (- (+ (nth 0 left2) (nth 2 left2))
                               (+ (nth 0 left) (nth 2 left)))))
                ;; the boundary followed the pointer, less the gutter it has to
                ;; keep between the two panes
                (should (<= 60 moved 96))
                ;; still tiled: the seam, the left edge and the total width
                (should (= gap (- (nth 0 right2) (+ (nth 0 left2) (nth 2 left2)))))
                (should (= (nth 0 left) (nth 0 left2)))
                (should (<= (abs (- total (+ (nth 2 left2) (nth 2 right2)))) 2)))
              ;; an outer edge belongs to the grid, so the tree cannot move it
              (let* ((before (funcall rect-of one))
                     (after (progn (childframe-wm-resize-edge controller one 'left 60)
                                   (funcall rect-of one))))
                (should (equal before after))))
            ;; tile: the master column's seam is the boundary it owns
            (childframe-wm-set-layout controller 'tile)
            (setq childframe-wm-tile-style 'master
                  childframe-wm-master-size 0.5)
            (childframe-wm-retile controller)
            (let* ((before (funcall rect-of one))
                   (other (funcall rect-of two))
                   (setting childframe-wm-master-size))
              (childframe-wm-resize-edge controller one 'right 60)
              (let ((after (funcall rect-of one)))
                ;; the seam moved and its neighbour gave up exactly that much,
                ;; so the two still fill the area with the same gutter
                (should (> (nth 2 after) (nth 2 before)))
                (let ((right2 (funcall rect-of two)))
                  (should (= (- (nth 0 right2) (+ (nth 0 after) (nth 2 after)))
                             (- (nth 0 other) (+ (nth 0 before) (nth 2 before)))))
                  (should (= (+ (nth 2 after) (nth 2 right2))
                             (+ (nth 2 before) (nth 2 other)))))
                ;; the proportions belong to the controller, not to the setting
                ;; every other arrangement reads
                (should (= setting childframe-wm-master-size))))
            ;; grid and columns own their column seams as well
            (dolist (style '(grid columns))
              (childframe-wm-set-layout controller 'tree)
              (childframe-wm-retile controller)
              (childframe-wm-set-layout controller 'tile)
              (setq childframe-wm-tile-style style)
              (childframe-wm-retile controller)
              (let* ((before-one (funcall rect-of one))
                     (before-two (funcall rect-of two))
                     (total (+ (nth 2 (funcall rect-of one))
                               (nth 2 (funcall rect-of two)))))
                (childframe-wm-resize-edge controller one 'right 40)
                (let* ((after-one (funcall rect-of one))
                       (after-two (funcall rect-of two)))
                  ;; the seam moved, the neighbour gave up the same amount, the
                  ;; panes still do not overlap and the pair keeps its width
                  (should (= (+ (nth 2 before-one) 40) (nth 2 after-one)))
                  (should (= (- (nth 0 after-two) (+ (nth 0 after-one)
                                                     (nth 2 after-one)))
                             (- (nth 0 before-two) (+ (nth 0 before-one)
                                                      (nth 2 before-one)))))
                  (should (= (+ (nth 2 after-one) (nth 2 after-two)) total)))))
            ;; floating: only this pane changes
            (childframe-wm-set-layout controller 'floating)
            (let* ((before (funcall rect-of one))
                   (other (funcall rect-of two))
                   (after (childframe-wm-resize-edge controller one 'right 40)))
              (should (= (+ (nth 2 before) 40) (nth 2 after)))
              (should (equal other (funcall rect-of two))))))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(defun cfwm-tests--tiled-p (rects gutter)
  "Return non-nil when RECTS fill one area with GUTTER between neighbours.
The arrangement may divide the area however it likes; what it may not do is
leave a pane short of its cell, overlap another pane, or run outside the area
the panes together cover."
  (let* ((left (apply #'min (mapcar (lambda (r) (nth 0 r)) rects)))
         (top (apply #'min (mapcar (lambda (r) (nth 1 r)) rects)))
         (right (apply #'max (mapcar (lambda (r) (+ (nth 0 r) (nth 2 r))) rects)))
         (bottom (apply #'max (mapcar (lambda (r) (+ (nth 1 r) (nth 3 r))) rects)))
         (tolerance (1+ gutter)))
    (and (cl-every (lambda (r)
                     (and (>= (nth 0 r) left) (>= (nth 1 r) top)
                          (<= (+ (nth 0 r) (nth 2 r)) right)
                          (<= (+ (nth 1 r) (nth 3 r)) bottom)))
                   rects)
         (cl-every (lambda (a)
                     (cl-every (lambda (b)
                                 (or (eq a b)
                                     (>= (nth 0 b) (+ (nth 0 a) (nth 2 a)))
                                     (>= (nth 0 a) (+ (nth 0 b) (nth 2 b)))
                                     (>= (nth 1 b) (+ (nth 1 a) (nth 3 a)))
                                     (>= (nth 1 a) (+ (nth 1 b) (nth 3 b)))))
                               rects))
                   rects)
         ;; nothing may stop short of the area: every edge faces a neighbour or
         ;; the area's own edge
         (cl-every (lambda (r)
                     (let ((r-right (+ (nth 0 r) (nth 2 r)))
                           (r-bottom (+ (nth 1 r) (nth 3 r))))
                       (and (or (>= (+ r-right tolerance) right)
                                (cl-some (lambda (o)
                                           (and (not (eq o r))
                                                (<= (abs (- (nth 0 o) r-right)) tolerance)))
                                         rects))
                            (or (>= (+ r-bottom tolerance) bottom)
                                (cl-some (lambda (o)
                                           (and (not (eq o r))
                                                (<= (abs (- (nth 1 o) r-bottom)) tolerance)))
                                         rects)))))
                   rects))))

(ert-deftest childframe-wm-tiled-panes-fill-the-area ()
  "No seam drag may leave a hole in a tiled arrangement.
Six panes, each style, a seam dragged in each direction: the panes still cover
one area with the gutter between them, so nothing of the frame behind shows
through."
  (let ((childframe-wm-tile-gap 8))
    (dolist (style '(master grid columns))
      (let* ((controller (cfwm-tests--controller))
             (buffer (cfwm-tests--buffer))
             (ids nil))
        (setq childframe-wm-tile-style style)
        (childframe-wm-set-layout controller 'tile)
        (dotimes (i 6)
          (push (childframe-wm-open controller :buffer buffer
                                    :title (format "p%d" i))
                ids))
        (setq ids (nreverse ids))
        (childframe-wm-retile controller)
        (let ((rects (lambda ()
                       (mapcar (lambda (id)
                                 (plist-get (childframe-wm-window controller id) :rect))
                               ids))))
          (should (cfwm-tests--tiled-p (funcall rects) childframe-wm-tile-gap))
          (dolist (id (list (car ids) (nth 2 ids) (car (last ids))))
            (dolist (edge '(right left bottom top))
              (ignore-errors (childframe-wm-resize-edge controller id edge 37))
              (unless (cfwm-tests--tiled-p (funcall rects) childframe-wm-tile-gap)
                (error "hole after %s %s: %S" style edge (funcall rects))))))))))

(ert-deftest childframe-wm-a-second-tab-answers-pane-keys ()
  "Every tab of a pane behaves like the pane, not only the one it opened with.
The pane mode, the grip and the edge handles are buffer-local, so a tab that
became visible later has to be given them; otherwise its keys would fall through
to the frame's own commands."
  (let* ((controller (cfwm-tests--controller))
         (first (cfwm-tests--buffer "*first*"))
         (second (cfwm-tests--buffer "*second*"))
         (id (childframe-wm-open controller :buffer first :title "first")))
    (childframe-wm-tab-add controller id second "second")
    (let ((pane (childframe-wm-window controller id)))
      (should (eq (plist-get pane :buffer) second))
      (with-current-buffer second
        (should (eq (command-remapping 'split-window-below)
                    'childframe-wm-split-below))
        (should (eq (command-remapping 'delete-window)
                    'childframe-wm-close-focused))))))
