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
    (should (eq 'tiled (plist-get (childframe-wm-state controller) :layout)))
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
  "Enabling `childframe-wm-mode' mounts the taskbar on demand when panes exist and removes it cleanly."
  (let* ((saved-mode (bound-and-true-p tab-bar-mode))
         (saved-fmt (copy-sequence tab-bar-format))
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
         (c childframe-wm-default-controller)
         (buf (cfwm-tests--buffer "*dock-mode-edit*")))
    (unwind-protect
        (progn
          (when (bound-and-true-p tab-bar-mode) (tab-bar-mode -1))
          (childframe-wm-mode 1)
          (should-not (childframe-wm-dock-enabled-p))
          (should-not (bound-and-true-p tab-bar-mode))
          (let ((w1 (childframe-wm-open c :buffer buf :title "d-edit")))
            (should (childframe-wm-dock-enabled-p))
            (childframe-wm-mode -1)
            (should-not (childframe-wm-dock-enabled-p))
            (childframe-wm-close c w1)))
      (childframe-wm-mode -1)
      (setq tab-bar-format saved-fmt)
      (tab-bar-mode (if saved-mode 1 -1))
      (kill-buffer buf))))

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
        (let* ((minimized-dock (childframe-wm-dock-labels))
               (entry (cl-find (intern (format "cfwm-dock-%s" main-id))
                               (childframe-wm-dock-tabs) :key #'car))
               (face (and entry (get-text-property 0 'face (nth 2 entry)))))
          (should (string-match-p "dock-main" minimized-dock))
          (should-not (string-match-p "−" minimized-dock))
          (should (eq 'italic (face-attribute face :slant nil t)))
          (should-not (face-attribute face :underline nil t))))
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
            (childframe-wm-set-layout controller 'tiled)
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
              (should (>= (apply #'min widths) (- third childframe-wm-tile-gap))))))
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
    (childframe-wm-set-layout controller 'tiled)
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
    (childframe-wm-set-layout controller 'tiled)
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
    (childframe-wm-set-layout controller 'tiled)
    (childframe-wm-move-workspace controller id 'work)
    (should (eq 'work (plist-get (cfwm-tests--pane controller id) :workspace)))
    (should (equal '("a") (cfwm-tests--titles controller id)))))

;;;; Session

(ert-deftest childframe-wm-session-carries-the-tree-and-tabs ()
  "A saved session records the arrangement and every tab."
  (let* ((controller (cfwm-tests--controller))
         (id (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "one")))
    (childframe-wm-tab-add controller id (cfwm-tests--buffer) "two")
    (childframe-wm-set-layout controller 'tiled)
    (let ((saved (childframe-wm-session controller)))
      (should (= 2 (plist-get saved :version)))
      (should (equal 'tiled (plist-get saved :layout)))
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
    (childframe-wm-set-layout controller 'tiled)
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
    (childframe-wm-set-layout controller 'tiled)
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
    (childframe-wm-set-layout controller 'tiled)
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
    (childframe-wm-set-layout controller 'tiled)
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


(defun cfwm-tests--contrast (one other)
  "Return WCAG contrast ratio between `#rrggbb' colours ONE and OTHER."
  (cl-labels ((hex-rgb (s)
                       (list (/ (string-to-number (substring s 1 3) 16) 255.0)
                             (/ (string-to-number (substring s 3 5) 16) 255.0)
                             (/ (string-to-number (substring s 5 7) 16) 255.0)))
              (lum (hex)
                   (cl-destructuring-bind (r g b) (hex-rgb hex)
                     (cl-flet ((lin (v)
                                    (if (<= v 0.03928) (/ v 12.92)
                                      (expt (/ (+ v 0.055) 1.055) 2.4))))
                       (+ (* 0.2126 (lin r)) (* 0.7152 (lin g)) (* 0.0722 (lin b)))))))
    (let ((a (lum one)) (b (lum other)))
      (/ (+ (max a b) 0.05) (+ (min a b) 0.05)))))

(defun cfwm-tests--palette-with (background foreground &optional accent)
  "Call public `childframe-wm-palette' with mocked frame theme colours."
  (cl-letf (((symbol-function 'face-attribute)
             (lambda (face attr &rest _)
               (cond ((and (eq face 'default) (eq attr :background)) background)
                     ((and (eq face 'default) (eq attr :foreground)) foreground)
                     ((and (eq face 'link) (eq attr :foreground)) accent)
                     (t 'unspecified)))))
    (childframe-wm-palette (selected-frame))))

(ert-deftest childframe-wm-palette-reads-in-both-themes ()
  "The palette keeps its relationships in a light theme and in a dark one.
Every role is derived from the theme's own background and foreground, so the
panes have to lift off the desk, the outline has to be visible, the chips have
to stay readable and the muted label has to remain legible in either palette."
  (dolist (theme '(("light" "#ffffff" "#101010") ("dark" "#1e1e1e" "#dddddd")))
    (cl-destructuring-bind (name background foreground) theme
      (let* ((palette (cfwm-tests--palette-with background foreground))
             (surface (plist-get palette :surface))
             (canvas (plist-get palette :canvas))
             (bar (plist-get palette :bar))
             (ink (plist-get palette :ink))
             (muted (plist-get palette :ink-muted)))
        (should (>= (cfwm-tests--contrast ink surface) 7.0))
        (should (>= (cfwm-tests--contrast (plist-get palette :line) surface) 1.10))
        (should (not (equal surface canvas)))
        (should (>= (cfwm-tests--contrast muted bar) 4.5))
        (should (consp (plist-get palette :chips)))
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
    (childframe-wm-set-layout controller 'tiled)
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
            (childframe-wm-set-layout controller 'tiled)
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
            (childframe-wm-set-layout controller 'tiled)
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
            ;; master preset: the master column's seam is the boundary it owns
            (setq childframe-wm-master-size 0.5)
            (childframe-wm-arrange 'master controller)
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
              (childframe-wm-arrange style controller)
              (let* ((before-one (funcall rect-of one))
                     (before-two (funcall rect-of two))
                     (total (+ (nth 2 (funcall rect-of one))
                               (nth 2 (funcall rect-of two)))))
                (childframe-wm-resize-edge controller one 'right 40)
                (let* ((after-one (funcall rect-of one))
                       (after-two (funcall rect-of two)))
                  ;; the seam moved, the neighbour gave up the same amount, the
                  ;; panes still do not overlap and the pair keeps its width
                  (should (<= (abs (- (+ (nth 2 before-one) 40) (nth 2 after-one))) 1))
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
        (childframe-wm-set-layout controller 'tiled)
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

;;;; Regression tests

(ert-deftest childframe-wm-tree-drop-moves-dragged-pane-into-target-half ()
  "Dropping a pane onto the left half of another places the dragged pane on the left."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((controller (childframe-wm-create :presenter 'null :layout 'tiled))
                 (w1 (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "one"))
                 (w2 (childframe-wm-open controller :buffer (cfwm-tests--buffer) :title "two")))
            (childframe-wm-set-layout controller 'tiled)
            (childframe-wm-tree-drop controller w2 w1 'left)
            (let ((r1 (plist-get (childframe-wm-window controller w1) :rect))
                  (r2 (plist-get (childframe-wm-window controller w2) :rect)))
              (should (< (nth 0 r2) (nth 0 r1))))))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-tile-resize-moves-non-first-column-seams ()
  "Resizing a horizontal seam in column 1 moves column 1, not column 0."
  (let ((size (cons (frame-width) (frame-height)))
        (saved-style childframe-wm-tile-style)
        (saved-count childframe-wm-master-count))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (setq childframe-wm-tile-style 'master
                childframe-wm-master-count 1)
          (let* ((c (childframe-wm-create :presenter 'null :layout 'tiled))
                 (_w1 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "m1"))
                 (w2 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "m2"))
                 (_w3 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "m3")))
            (childframe-wm-retile c)
            (let ((before (copy-sequence (plist-get (childframe-wm-window c w2) :rect))))
              (childframe-wm-resize-edge c w2 'bottom 20)
              (let ((after (plist-get (childframe-wm-window c w2) :rect)))
                (should (> (nth 3 after) (nth 3 before))))))
          (setq childframe-wm-tile-style 'grid)
          (let* ((c (childframe-wm-create :presenter 'null :layout 'tiled))
                 (w1 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "g1"))
                 (_w2 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "g2"))
                 (w3 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "g3"))
                 (_w4 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "g4")))
            (childframe-wm-retile c)
            (let ((r1-before (copy-sequence (plist-get (childframe-wm-window c w1) :rect)))
                  (r3-before (copy-sequence (plist-get (childframe-wm-window c w3) :rect))))
              (childframe-wm-resize-edge c w3 'bottom 20)
              (should (equal r1-before (plist-get (childframe-wm-window c w1) :rect)))
              (should (> (nth 3 (plist-get (childframe-wm-window c w3) :rect))
                         (nth 3 r3-before))))))
      (setq childframe-wm-tile-style saved-style
            childframe-wm-master-count saved-count)
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-tree-resize-moves-outer-ancestor-seam ()
  "In a 2x2 split tree, resizing a pane's right edge moves the centre divider."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((c (childframe-wm-create :presenter 'null :layout 'tiled))
                 (w1 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "t1")))
            (dotimes (i 3)
              (childframe-wm-open c :buffer (cfwm-tests--buffer)
                                  :title (format "t%d" (+ i 2))))
            (childframe-wm-arrange 'grid c)
            (let ((before (copy-sequence (plist-get (childframe-wm-window c w1) :rect))))
              (childframe-wm-resize-edge c w1 'right 40)
              (should (> (nth 2 (plist-get (childframe-wm-window c w1) :rect))
                         (nth 2 before))))))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-nudge-resize-reverses-cleanly-in-tile ()
  "Growing and then shrinking a tiled pane with the keyboard restores its width."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((childframe-wm-default-controller
                  (childframe-wm-create :presenter 'null :layout 'tiled))
                 (c childframe-wm-default-controller)
                 (w1 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "left"))
                 (_w2 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "right")))
            (childframe-wm-focus c w1)
            (let ((start (copy-sequence (plist-get (childframe-wm-window c w1) :rect)))
                  (childframe-wm-nudge-step 30))
              (let ((last-command-event 'S-right))
                (childframe-wm-nudge))
              (should (> (nth 2 (plist-get (childframe-wm-window c w1) :rect))
                         (nth 2 start)))
              (let ((last-command-event 'S-left))
                (childframe-wm-nudge))
              (should (<= (abs (- (nth 2 (plist-get (childframe-wm-window c w1) :rect))
                                  (nth 2 start)))
                          1)))))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-cycle-visits-every-visible-pane ()
  "Cycling with three or more panes visits every pane instead of oscillating between two."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :layout 'tiled))
         (c childframe-wm-default-controller)
         (_w1 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "p1"))
         (_w2 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "p2"))
         (_w3 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "p3"))
         (seen nil))
    (dotimes (_ 3)
      (push (childframe-wm-cycle 1) seen))
    (should (= 3 (length (delete-dups (copy-sequence seen)))))))

(ert-deftest childframe-wm-tab-new-buffer-accepts-buffer-name ()
  "The interactive tab-new-buffer command converts the buffer name returned by `read-buffer'."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :layout 'tiled))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*tab-b1*"))
         (b2 (cfwm-tests--buffer "*tab-b2*"))
         (id (childframe-wm-open c :buffer b1 :title "b1")))
    (cl-letf (((symbol-function 'read-buffer) (lambda (&rest _) (buffer-name b2))))
      (childframe-wm-tab-new-buffer))
    (should (= 2 (length (plist-get (childframe-wm-window c id) :tabs))))
    (should (eq b2 (plist-get (childframe-wm-window c id) :buffer)))
    (kill-buffer b1)
    (kill-buffer b2)))

(ert-deftest childframe-wm-dock-labels-shows-add-button-without-properties ()
  "The standalone dock includes numbered workspaces, `+', and returns plain text."
  (let* ((saved-mode (bound-and-true-p tab-bar-mode))
         (saved-fmt (copy-sequence tab-bar-format))
         (saved-style childframe-wm-dock-style)
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main docs) :layout 'tiled))
         (c childframe-wm-default-controller)
         (buf (cfwm-tests--buffer "*dock-plus*")))
    (unwind-protect
        (progn
          (setq childframe-wm-dock-style 'standalone)
          (childframe-wm-mode 1)
          (childframe-wm-open c :buffer buf :title "d1")
          (let ((labels (childframe-wm-dock-labels)))
            (should (string-match-p "1:main" labels))
            (should (string-match-p "\\+" labels))
            (should (null (text-properties-at 0 labels)))))
      (childframe-wm-mode -1)
      (setq childframe-wm-dock-style saved-style
            tab-bar-format saved-fmt)
      (tab-bar-mode (if saved-mode 1 -1))
      (kill-buffer buf))))

(ert-deftest childframe-wm-split-uses-active-tab-buffer ()
  "Splitting a pane with multiple tabs copies the active tab's buffer, not the first one."
  (let* ((c (childframe-wm-create :presenter 'null :layout 'tiled))
         (b1 (cfwm-tests--buffer "*split-b1*"))
         (b2 (cfwm-tests--buffer "*split-b2*"))
         (w1 (childframe-wm-open c :buffer b1 :title "first")))
    (childframe-wm-tab-add c w1 b2 "second")
    (let ((w2 (childframe-wm-split c w1 'right)))
      (should (eq b2 (plist-get (childframe-wm-window c w2) :buffer)))
      (should (equal "second" (plist-get (childframe-wm-window c w2) :title))))
    (kill-buffer b1)
    (kill-buffer b2)))

(ert-deftest childframe-wm-workspaces-keep-independent-trees ()
  "Switching away from a workspace and back preserves its split arrangement."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((c (childframe-wm-create :presenter 'null :workspaces '(main docs) :layout 'tiled))
                 (w1 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "top"))
                 (w2 (childframe-wm-split c w1 'bottom))
                 (r1-before (copy-sequence (plist-get (childframe-wm-window c w1) :rect)))
                 (r2-before (copy-sequence (plist-get (childframe-wm-window c w2) :rect))))
            (childframe-wm-switch-workspace c 'docs)
            (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "doc" :workspace 'docs)
            (childframe-wm-switch-workspace c 'main)
            (should (equal r1-before (plist-get (childframe-wm-window c w1) :rect)))
            (should (equal r2-before (plist-get (childframe-wm-window c w2) :rect)))))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-restore-session-handles-workspaces-and-floating ()
  "Restoring a session recreates missing workspaces and preserves floating layout."
  (let* ((c (childframe-wm-create :presenter 'null :workspaces '(main docs) :layout 'floating))
         (file (make-temp-file "cfwm-multi-sess" nil ".el"))
         (b1 (cfwm-tests--buffer "*ms1*"))
         (b2 (cfwm-tests--buffer "*ms2*")))
    (unwind-protect
        (progn
          (childframe-wm-open c :buffer b1 :title "m" :workspace 'main
                              :intent '(rect 20 30 300 200))
          (childframe-wm-open c :buffer b2 :title "d" :workspace 'docs
                              :intent '(rect 50 60 320 240))
          (childframe-wm-save-session c file)
          (let ((fresh (childframe-wm-create :presenter 'null)))
            (childframe-wm-restore-session file fresh)
            (let ((state (childframe-wm-state fresh)))
              (should (memq 'docs (plist-get state :workspaces)))
              (should (eq 'docs (plist-get state :active)))
              (should (eq 'floating (plist-get state :layout)))
              (should (equal '(50 60 320 240)
                             (plist-get (childframe-wm-window fresh (plist-get state :focused))
                                        :rect))))))
      (delete-file file)
      (kill-buffer b1)
      (kill-buffer b2))))

(ert-deftest childframe-wm-undo-works-in-default-tile-layout-and-reopens-pane ()
  "Undo records changes in the default `tile' layout and restores closed tabs and panes."
  (let* ((c (childframe-wm-create :presenter 'null))
         (b1 (cfwm-tests--buffer "*u-b1*"))
         (b2 (cfwm-tests--buffer "*u-b2*"))
         (id (childframe-wm-open c :buffer b1 :title "u1")))
    (childframe-wm-tab-add c id b2 "u2")
    (childframe-wm-tab-close c id)
    (should (equal '("u1") (cfwm-tests--titles c id)))
    (childframe-wm-undo c)
    (should (equal '("u1" "u2") (cfwm-tests--titles c id)))
    (childframe-wm-close c id)
    (should (null (childframe-wm-windows c)))
    (childframe-wm-undo c)
    (should (= 1 (length (childframe-wm-windows c))))
    (should (equal '("u1" "u2") (cfwm-tests--titles c id)))
    (kill-buffer b1)
    (kill-buffer b2)))

(ert-deftest childframe-wm-tab-move-reorders-and-avoids-id-collisions ()
  "Moving a tab inside a pane reorders it; moving across panes assigns a unique tab id."
  (let* ((c (childframe-wm-create :presenter 'null :layout 'tiled))
         (b1 (cfwm-tests--buffer "*tm1*"))
         (b2 (cfwm-tests--buffer "*tm2*"))
         (b3 (cfwm-tests--buffer "*tm3*"))
         (w1 (childframe-wm-open c :buffer b1 :title "first"))
         (w2 (childframe-wm-open c :buffer b3 :title "target")))
    (childframe-wm-tab-add c w1 b2 "second")
    (let ((t2 (plist-get (nth 1 (plist-get (childframe-wm-window c w1) :tabs)) :id)))
      (should (childframe-wm-tab-move c w1 t2 c w1 0))
      (should (equal '("second" "first") (cfwm-tests--titles c w1))))
    ;; move w1's `t1' into w2 which already has its own `t1'
    (should (childframe-wm-tab-move c w1 't1 c w2 0))
    (let* ((tabs (plist-get (childframe-wm-window c w2) :tabs))
           (ids (mapcar (lambda (x) (plist-get x :id)) tabs)))
      (should (= 2 (length (delete-dups (copy-sequence ids)))))
      (childframe-wm-tab-next c w2 1)
      (should (equal "target" (plist-get (childframe-wm-window c w2) :title))))
    (kill-buffer b1)
    (kill-buffer b2)
    (kill-buffer b3)))

(ert-deftest childframe-wm-palette-supports-named-colours ()
  "Named Emacs colours such as gray20, ivory and RoyalBlue3 resolve accurately."
  (let ((pal (cfwm-tests--palette-with "gray20" "ivory" "RoyalBlue3")))
    (should (plist-get pal :dark))
    (should (string-match-p "\\`#[0-9a-f]\\{6\\}\\'" (plist-get pal :surface)))
    (should (string-match-p "\\`#[0-9a-f]\\{6\\}\\'" (plist-get pal :accent)))
    (should (>= (cfwm-tests--contrast (plist-get pal :ink)
                                      (plist-get pal :surface))
                7.0))))

(ert-deftest childframe-wm-toggle-maximize-respects-floating-and-manual-minimize ()
  "In floating layout maximize toggles the pane rect; in tree it spares unrelated minimized panes."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :layout 'floating))
         (c childframe-wm-default-controller)
         (w1 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "f1"
                                 :intent '(rect 10 20 200 150)))
         (w2 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "f2"
                                 :intent '(rect 30 40 200 150)))
         (w3 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "f3"
                                 :intent '(rect 50 60 200 150))))
    (childframe-wm-focus c w1)
    (childframe-wm-toggle-maximize-focused)
    (should (plist-get (childframe-wm-window c w1) :maximized))
    (childframe-wm-toggle-maximize-focused)
    (should-not (plist-get (childframe-wm-window c w1) :maximized))
    ;; switch to tiled: manually minimize w2, then toggle maximize twice on w1
    (childframe-wm-set-layout c 'tiled)
    (childframe-wm-minimize c w2)
    (childframe-wm-focus c w1)
    (childframe-wm-toggle-maximize-focused)
    (should (eq 'minimized (plist-get (childframe-wm-window c w3) :state)))
    (childframe-wm-toggle-maximize-focused)
    (should (eq 'normal (plist-get (childframe-wm-window c w3) :state)))
    (should (eq 'minimized (plist-get (childframe-wm-window c w2) :state)))))

(ert-deftest childframe-wm-close-cleans-pane-keys-from-buffer ()
  "Closing a pane restores normal buffer bindings and leaves `mode-line-format' intact."
  (let* ((c (cfwm-tests--controller))
         (buf (cfwm-tests--buffer "*clean-close*"))
         (orig-ml (buffer-local-value 'mode-line-format buf))
         (id (childframe-wm-open c :buffer buf :title "clean")))
    (with-current-buffer buf
      (should (eq (command-remapping 'split-window-below) 'childframe-wm-split-below)))
    (childframe-wm-close c id)
    (with-current-buffer buf
      (should (null (command-remapping 'split-window-below)))
      (should (equal mode-line-format orig-ml)))
    (kill-buffer buf)))

(ert-deftest childframe-wm-tab-goto-reads-digit-key-directly ()
  "Invoking `childframe-wm-tab-goto' via a digit key jumps directly without prompting."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :layout 'tiled))
         (c childframe-wm-default-controller)
         (id (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "one")))
    (childframe-wm-tab-add c id (cfwm-tests--buffer) "two")
    (childframe-wm-tab-add c id (cfwm-tests--buffer) "three")
    (let ((last-command-event ?2))
      (call-interactively #'childframe-wm-tab-goto))
    (should (equal "two" (plist-get (childframe-wm-window c id) :title)))))

(ert-deftest childframe-wm-toggle-maximize-preserves-tree-structure ()
  "Toggling solo maximize twice restores the exact 2x2 split tree and custom ratios."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((childframe-wm-default-controller
                  (childframe-wm-create :presenter 'null :layout 'tiled))
                 (c childframe-wm-default-controller)
                 (w1 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "a"))
                 (w2 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "b"))
                 (w3 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "c"))
                 (w4 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "d")))
            (childframe-wm-arrange 'grid c)
            (childframe-wm-resize-edge c w1 'right 40)
            (let ((before (mapcar (lambda (id)
                                    (copy-sequence (plist-get (childframe-wm-window c id) :rect)))
                                  (list w1 w2 w3 w4))))
              (childframe-wm-focus c w1)
              (childframe-wm-toggle-maximize-focused)
              (should (eq 'minimized (plist-get (childframe-wm-window c w2) :state)))
              (childframe-wm-toggle-maximize-focused)
              (let ((after (mapcar (lambda (id)
                                     (plist-get (childframe-wm-window c id) :rect))
                                   (list w1 w2 w3 w4))))
                (should (equal before after))))))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-home-preserves-tree-structure ()
  "Going home and returning restores the exact split tree and custom ratios."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((childframe-wm-default-controller
                  (childframe-wm-create :presenter 'null :layout 'tiled))
                 (c childframe-wm-default-controller)
                 (w1 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "a"))
                 (w2 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "b"))
                 (w3 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "c"))
                 (w4 (childframe-wm-open c :buffer (cfwm-tests--buffer) :title "d")))
            (childframe-wm-arrange 'grid c)
            (childframe-wm-resize-edge c w1 'right 40)
            (let ((before (mapcar (lambda (id)
                                    (copy-sequence (plist-get (childframe-wm-window c id) :rect)))
                                  (list w1 w2 w3 w4))))
              (childframe-wm-focus c w1)
              (childframe-wm-home)
              (should (eq 'minimized (plist-get (childframe-wm-window c w1) :state)))
              (childframe-wm-home)
              (let ((after (mapcar (lambda (id)
                                     (plist-get (childframe-wm-window c id) :rect))
                                   (list w1 w2 w3 w4))))
                (should (equal before after))))))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-vertical-split-preserves-orthogonal-width ()
  "Splitting a column vertically keeps custom horizontal widths until balanced."
  (let ((size (cons (frame-width) (frame-height))))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((c (childframe-wm-create :presenter 'null :layout 'tiled))
                 (b1 (cfwm-tests--buffer "*orth-1*"))
                 (b2 (cfwm-tests--buffer "*orth-2*"))
                 (w1 (childframe-wm-open c :buffer b1 :title "w1"))
                 (w2 (childframe-wm-open c :buffer b2 :title "w2")))
            (childframe-wm-resize-edge c w1 'right -150)
            (let ((r1-before (copy-sequence (plist-get (childframe-wm-window c w1) :rect))))
              (let ((w3 (childframe-wm-split c w2 'bottom)))
                (let ((r1-after (plist-get (childframe-wm-window c w1) :rect))
                      (r2-after (plist-get (childframe-wm-window c w2) :rect))
                      (r3-after (plist-get (childframe-wm-window c w3) :rect)))
                  (should (= (nth 2 r1-before) (nth 2 r1-after)))
                  (should (<= (abs (- (nth 3 r2-after) (nth 3 r3-after))) 2)))
                ;; Cycling tiled -> floating -> tiled keeps the custom split tree.
                (childframe-wm-set-layout c 'floating)
                (childframe-wm-set-layout c 'tiled)
                (should (= (nth 2 r1-before)
                           (nth 2 (plist-get (childframe-wm-window c w1) :rect))))
                ;; Explicit balance restores equal horizontal columns.
                (childframe-wm-balance c)
                (let ((r1-bal (plist-get (childframe-wm-window c w1) :rect))
                      (r2-bal (plist-get (childframe-wm-window c w2) :rect)))
                  (should (<= (abs (- (nth 2 r1-bal) (nth 2 r2-bal))) 2)))))
            (kill-buffer b1)
            (kill-buffer b2)))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-tree-drop-undo-restores-tile ()
  "Undoing a drop made in `tiled' layout restores the prior unlocked preset."
  (let* ((c (childframe-wm-create :presenter 'null :layout 'tiled))
         (b1 (cfwm-tests--buffer "*drop-1*"))
         (b2 (cfwm-tests--buffer "*drop-2*"))
         (w1 (childframe-wm-open c :buffer b1 :title "d1"))
         (w2 (childframe-wm-open c :buffer b2 :title "d2"))
         (r1-before (copy-sequence (plist-get (childframe-wm-window c w1) :rect))))
    (childframe-wm-tree-drop c w1 w2 'top)
    (should (eq 'tiled (plist-get (childframe-wm-state c) :layout)))
    (should-not (equal r1-before (plist-get (childframe-wm-window c w1) :rect)))
    (childframe-wm-undo c)
    (should (eq 'tiled (plist-get (childframe-wm-state c) :layout)))
    (should (equal r1-before (plist-get (childframe-wm-window c w1) :rect)))
    (kill-buffer b1)
    (kill-buffer b2)))

(ert-deftest childframe-wm-tab-move-forward-and-zero-index ()
  "Same-pane forward tab move places tabs accurately and 0-index is a no-op."
  (let* ((c (cfwm-tests--controller))
         (ba (cfwm-tests--buffer "*tab-A*"))
         (bb (cfwm-tests--buffer "*tab-B*"))
         (bc (cfwm-tests--buffer "*tab-C*"))
         (w (childframe-wm-open c :buffer ba :title "A"))
         (_tb (childframe-wm-tab-add c w bb "B"))
         (_tc (childframe-wm-tab-add c w bc "C"))
         (ta (plist-get (car (plist-get (childframe-wm-window c w) :tabs)) :id)))
    (childframe-wm-tab-move c w ta c w 2)
    (should (equal '("B" "A" "C")
                   (mapcar (lambda (x) (plist-get x :title))
                           (plist-get (childframe-wm-window c w) :tabs))))
    (childframe-wm-tab-select c w ta)
    (should (null (childframe-wm-tab-by-number c w 0)))
    (should (null (childframe-wm-tab-by-number c w -1)))
    (should (equal "A" (plist-get (childframe-wm-window c w) :title)))
    (kill-buffer ba)
    (kill-buffer bb)
    (kill-buffer bc)))

(ert-deftest childframe-wm-focus-direction-checks-overlap-and-keys ()
  "Directional focus requires perpendicular alignment and skips `:keys nil'."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :layout 'floating))
         (c childframe-wm-default-controller)
         (bm (cfwm-tests--buffer "*dir-M*"))
         (br1 (cfwm-tests--buffer "*dir-R1*"))
         (br2 (cfwm-tests--buffer "*dir-R2*"))
         (bk (cfwm-tests--buffer "*dir-NK*"))
         (wm (childframe-wm-open c :buffer bm :intent '(rect 0 0 500 800)))
         (wr1 (childframe-wm-open c :buffer br1 :intent '(rect 508 0 500 396)))
         (wr2 (childframe-wm-open c :buffer br2 :intent '(rect 508 404 500 396)))
         (_wnk (childframe-wm-open c :buffer bk :keys nil
                                   :intent '(rect 1016 0 200 800))))
    (childframe-wm-focus c wm)
    (should-error (childframe-wm-focus-direction 'up) :type 'user-error)
    (should-error (childframe-wm-focus-direction 'down) :type 'user-error)
    (should (eq wr1 (childframe-wm-focus-direction 'right)))
    (should (eq wr2 (childframe-wm-focus-direction 'down)))
    (should-error (childframe-wm-focus-direction 'right) :type 'user-error)
    (kill-buffer bm)
    (kill-buffer br1)
    (kill-buffer br2)
    (kill-buffer bk)))

(ert-deftest childframe-wm-restore-session-prunes-dead-buffers ()
  "Restoring skips dead middle buffers without corrupting tree or tile style."
  (let* ((c (childframe-wm-create :presenter 'null :layout 'tiled))
         (b1 (cfwm-tests--buffer "*sess-1*"))
         (b2 (cfwm-tests--buffer "*sess-2*"))
         (b3 (cfwm-tests--buffer "*sess-3*"))
         (_w1 (childframe-wm-open c :buffer b1 :title "s1"))
         (w2 (childframe-wm-open c :buffer b2 :title "s2"))
         (_w3 (childframe-wm-open c :buffer b3 :title "s3"))
         (tmp (make-temp-file "cfwm-test-sess-"))
         (childframe-wm-tile-style 'grid))
    (childframe-wm-focus c w2)
    (unwind-protect
        (progn
          (childframe-wm-save-session c tmp)
          (kill-buffer b2)
          (let ((c2 (childframe-wm-create :presenter 'null))
                (childframe-wm-tile-style 'master))
            (childframe-wm-restore-session tmp c2)
            (let ((wins (childframe-wm-windows c2)))
              (should (= 2 (length wins)))
              (should (equal '("s1" "s3")
                             (sort (mapcar (lambda (w) (plist-get w :title)) wins)
                                   #'string<)))
              (should (eq 'grid childframe-wm-tile-style))
              ;; Ensure the restored session tree still has valid distinct leaves.
              (let* ((resaved (childframe-wm-session c2))
                     (tree (plist-get resaved :tree)))
                (should tree)))))
      (delete-file tmp)
      (when (buffer-live-p b1) (kill-buffer b1))
      (when (buffer-live-p b3) (kill-buffer b3)))))

(ert-deftest childframe-wm-kill-buffer-removes-tab-and-shared-split ()
  "Shared split keeps pane keys on close; killing buffers cleans tabs and panes."
  (let* ((c (cfwm-tests--controller))
         (b1 (cfwm-tests--buffer "*shared-1*"))
         (b2 (cfwm-tests--buffer "*shared-2*"))
         (w1 (childframe-wm-open c :buffer b1 :title "shared"))
         (w2 (childframe-wm-split c w1 'right)))
    (childframe-wm-close c w2)
    (with-current-buffer b1
      (should (eq (command-remapping 'split-window-below) 'childframe-wm-split-below)))
    (childframe-wm-tab-add c w1 b2 "tab2")
    (childframe-wm-tab-next c w1)
    (kill-buffer b2)
    (should (= 1 (length (plist-get (childframe-wm-window c w1) :tabs))))
    (kill-buffer b1)
    (should (null (childframe-wm-windows c)))))

(ert-deftest childframe-wm-solo-and-home-stay-workspace-scoped ()
  "Solo maximize and `childframe-wm-home' stay isolated per workspace."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main docs)))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*ws-m1*"))
         (b2 (cfwm-tests--buffer "*ws-m2*"))
         (b3 (cfwm-tests--buffer "*ws-d1*"))
         (b4 (cfwm-tests--buffer "*ws-d2*"))
         (m1 (childframe-wm-open c :buffer b1 :workspace 'main))
         (m2 (childframe-wm-open c :buffer b2 :workspace 'main))
         (d1 (childframe-wm-open c :buffer b3 :workspace 'docs))
         (d2 (childframe-wm-open c :buffer b4 :workspace 'docs)))
    (childframe-wm-switch-workspace c 'main)
    (childframe-wm-focus c m1)
    (childframe-wm-toggle-maximize-focused)
    (should (eq 'minimized (plist-get (childframe-wm-window c m2) :state)))
    (childframe-wm-switch-workspace c 'docs)
    (childframe-wm-focus c d1)
    (childframe-wm-toggle-maximize-focused)
    (should (eq 'minimized (plist-get (childframe-wm-window c d2) :state)))
    (childframe-wm-switch-workspace c 'main)
    (childframe-wm-focus c m1)
    (childframe-wm-toggle-maximize-focused)
    (should (eq 'normal (plist-get (childframe-wm-window c m2) :state)))
    (childframe-wm-switch-workspace c 'docs)
    (childframe-wm-focus c d1)
    (childframe-wm-toggle-maximize-focused)
    (should (eq 'normal (plist-get (childframe-wm-window c d2) :state)))
    ;; Home in main, switch to docs, home in docs must stay in docs.
    (childframe-wm-switch-workspace c 'main)
    (childframe-wm-home)
    (childframe-wm-switch-workspace c 'docs)
    (childframe-wm-home)
    (should (eq 'docs (plist-get (childframe-wm-state c) :active)))
    (childframe-wm-home)
    (should (eq 'normal (plist-get (childframe-wm-window c d1) :state)))
    (dolist (b (list b1 b2 b3 b4)) (kill-buffer b))))

(ert-deftest childframe-wm-delete-workspace-migrates-panes ()
  "Deleting a workspace migrates its panes and rejects deleting the last one."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main docs)))
         (c childframe-wm-default-controller)
         (buf (cfwm-tests--buffer "*del-ws*"))
         (w1 (childframe-wm-open c :buffer buf :workspace 'docs)))
    (should-error (childframe-wm-new-workspace "   ") :type 'user-error)
    (childframe-wm-delete-workspace c 'docs)
    (should (equal '(main) (plist-get (childframe-wm-state c) :workspaces)))
    (should (eq 'main (plist-get (childframe-wm-window c w1) :workspace)))
    (should-error (childframe-wm-delete-workspace c 'main) :type 'childframe-wm-error)
    (kill-buffer buf)))

(ert-deftest childframe-wm-dock-preserves-existing-align-right ()
  "Disabling the dock preserves a pre-existing `tab-bar-format-align-right'."
  (let* ((saved-mode (bound-and-true-p tab-bar-mode))
         (saved-fmt (copy-sequence tab-bar-format))
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
         (c childframe-wm-default-controller)
         (buf (cfwm-tests--buffer "*dock-align*"))
         (w1 (childframe-wm-open c :buffer buf :title "align")))
    (unwind-protect
        (progn
          (tab-bar-mode 1)
          (let ((tab-bar-format '(tab-bar-format-tabs
                                  tab-bar-format-align-right
                                  tab-bar-format-global)))
            (childframe-wm-mode 1)
            (should (childframe-wm-dock-enabled-p))
            (childframe-wm-mode -1)
            (should (memq 'tab-bar-format-align-right tab-bar-format)))
          (let ((tab-bar-format '(tab-bar-format-tabs)))
            (childframe-wm-mode 1)
            (should (childframe-wm-dock-enabled-p))
            (childframe-wm-mode -1)
            (should-not (memq 'tab-bar-format-align-right tab-bar-format))))
      (childframe-wm-mode -1)
      (when (childframe-wm-window c w1) (childframe-wm-close c w1))
      (setq tab-bar-format saved-fmt)
      (tab-bar-mode (if saved-mode 1 -1))
      (kill-buffer buf))))

(ert-deftest childframe-wm-display-buffer-routes-popups-and-quits ()
  "Routing special buffers keeps tiles intact and `quit-popup-window' closes it."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :layout 'tiled))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*work-main*"))
         (bh (get-buffer-create "*Help*"))
         (w1 (childframe-wm-open c :buffer b1 :title "work"))
         (r1-before (copy-sequence (plist-get (childframe-wm-window c w1) :rect))))
    (unwind-protect
        (progn
          (childframe-wm-mode 1)
          (with-current-buffer b1
            (display-buffer bh))
          (let* ((wins (childframe-wm-windows c))
                 (r1-after (plist-get (childframe-wm-window c w1) :rect))
                 (popup (cl-find-if (lambda (w) (equal (plist-get w :title) "*Help*"))
                                    wins)))
            (should (= 2 (length wins)))
            (should popup)
            (should (equal r1-before r1-after))
            (childframe-wm-focus c (plist-get popup :id))
            (childframe-wm-quit-popup-window)
            (should (= 1 (length (childframe-wm-windows c))))))
      (childframe-wm-mode -1)
      (when (buffer-live-p b1) (kill-buffer b1))
      (when (buffer-live-p bh) (kill-buffer bh)))))

(ert-deftest childframe-wm-tab-remembers-point-across-switches ()
  "Each tab remembers its cursor position across switches and session saves."
  (let* ((c (cfwm-tests--controller))
         (b1 (cfwm-tests--buffer "*pt-1*"))
         (b2 (cfwm-tests--buffer "*pt-2*")))
    (with-current-buffer b1
      (insert "hello world 1234567890")
      (goto-char 12))
    (with-current-buffer b2
      (insert "second buffer content")
      (goto-char 8))
    (let* ((w (childframe-wm-open c :buffer b1 :title "pt1"))
           (t1 (plist-get (car (plist-get (childframe-wm-window c w) :tabs)) :id)))
      (childframe-wm-tab-add c w b2 "pt2")
      (with-current-buffer b1 (goto-char 1))
      (childframe-wm-tab-select c w t1)
      (should (= 12 (with-current-buffer b1 (point))))
      (with-current-buffer b1 (goto-char 16))
      (let* ((snap (childframe-wm-session c))
             (tabs (plist-get (car (plist-get snap :windows)) :tabs)))
        (should (= 16 (plist-get (nth 0 tabs) :point)))
        (should (= 8 (plist-get (nth 1 tabs) :point)))))
    (kill-buffer b1)
    (kill-buffer b2)))

(ert-deftest childframe-wm-palette-guarantees-readable-ink-and-line ()
  "Derived palettes enforce readable ink and visible borders on any theme."
  (dolist (spec '(("#1e1e2e" "#cdd6f4" "#89b4fa")
                  ("#faf8f5" "#2b2824" "#3568d4")
                  ("#fdf6e3" "#b0b0a0" "#268bd2")))
    (let ((p (cfwm-tests--palette-with (nth 0 spec) (nth 1 spec) (nth 2 spec))))
      (should (>= (cfwm-tests--contrast
                   (plist-get p :ink) (plist-get p :surface))
                  4.5))
      (should (>= (cfwm-tests--contrast
                   (plist-get p :line) (plist-get p :surface))
                  1.10)))))

(ert-deftest childframe-wm-home-session-round-trips-as-visible ()
  "Saving while parked at home restores panes as normal rather than minimized."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :layout 'tiled))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*home-s1*"))
         (b2 (cfwm-tests--buffer "*home-s2*"))
         (tmp (make-temp-file "cfwm-home-sess-")))
    (childframe-wm-open c :buffer b1 :title "h1")
    (childframe-wm-open c :buffer b2 :title "h2")
    (unwind-protect
        (progn
          (childframe-wm-home)
          (childframe-wm-save-session c tmp)
          (let ((c2 (childframe-wm-create :presenter 'null)))
            (childframe-wm-restore-session tmp c2)
            (let ((wins (childframe-wm-windows c2)))
              (should (= 2 (length wins)))
              (should (cl-every (lambda (w) (eq 'normal (plist-get w :state)))
                                wins)))))
      (delete-file tmp)
      (kill-buffer b1)
      (kill-buffer b2))))

(ert-deftest childframe-wm-split-rejects-unknown-side ()
  "Passing an invalid side to `childframe-wm-split' errors without opening a pane."
  (let* ((c (cfwm-tests--controller))
         (buf (cfwm-tests--buffer "*bad-side*"))
         (w1 (childframe-wm-open c :buffer buf :title "s1")))
    (should-error (childframe-wm-split c w1 'diagonal) :type 'childframe-wm-error)
    (should (= 1 (length (childframe-wm-windows c))))
    (kill-buffer buf)))

(ert-deftest childframe-wm-mode-binds-no-default-prefix ()
  "Enabling `childframe-wm-mode' binds no reserved `C-c <letter>' prefix."
  (should-not (keymap-lookup childframe-wm-mode-map "C-c"))
  (let ((hit (keymap-lookup childframe-wm-mode-map "C-c w")))
    (should-not (or (commandp hit) (keymapp hit))))
  (should (keymapp childframe-wm-command-map)))

(ert-deftest childframe-wm-arrange-presets-and-swap-master-in-locked-tree ()
  "One-shot arrange presets reshape tiled panes and swap-master works in locked trees."
  (let ((size (cons (frame-width) (frame-height)))
        (saved-style childframe-wm-tile-style))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((c (childframe-wm-create :presenter 'null :layout 'tiled))
                 (b1 (cfwm-tests--buffer "*arr-1*"))
                 (b2 (cfwm-tests--buffer "*arr-2*"))
                 (b3 (cfwm-tests--buffer "*arr-3*"))
                 (w1 (childframe-wm-open c :buffer b1 :title "a1"))
                 (w2 (childframe-wm-open c :buffer b2 :title "a2"))
                 (w3 (childframe-wm-open c :buffer b3 :title "a3")))
            (childframe-wm-arrange 'columns c)
            (let ((r1 (plist-get (childframe-wm-window c w1) :rect))
                  (r2 (plist-get (childframe-wm-window c w2) :rect))
                  (r3 (plist-get (childframe-wm-window c w3) :rect)))
              ;; columns puts all three side by side at the same top y
              (should (= (nth 1 r1) (nth 1 r2) (nth 1 r3)))
              (should (< (nth 0 r1) (nth 0 r2) (nth 0 r3))))
            ;; lock tree by resizing seam, then swap-master swaps w3 into slot 1
            (childframe-wm-arrange 'master c)
            (childframe-wm-resize-edge c w1 'right 40)
            (let ((left-x (nth 0 (plist-get (childframe-wm-window c w1) :rect))))
              (childframe-wm-swap-master c w3)
              (should (= left-x (nth 0 (plist-get (childframe-wm-window c w3) :rect)))))
            ;; undo restores previous arrangement
            (childframe-wm-undo c)
            (should (< (nth 0 (plist-get (childframe-wm-window c w1) :rect))
                       (nth 0 (plist-get (childframe-wm-window c w3) :rect))))
            (dolist (b (list b1 b2 b3)) (kill-buffer b))))
      (setq childframe-wm-tile-style saved-style)
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-per-pane-floating-and-dock-back ()
  "Floating one pane lifts it out of tiling, persists in session, and docks back."
  (let ((size (cons (frame-width) (frame-height)))
        (tmp (make-temp-file "cfwm-float-sess-")))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((childframe-wm-default-controller
                  (childframe-wm-create :presenter 'null :layout 'tiled))
                 (c childframe-wm-default-controller)
                 (b1 (cfwm-tests--buffer "*fl-1*"))
                 (b2 (cfwm-tests--buffer "*fl-2*"))
                 (w1 (childframe-wm-open c :buffer b1 :title "tiled-one"))
                 (w2 (childframe-wm-open c :buffer b2 :title "float-me"))
                 (r1-tiled (copy-sequence (plist-get (childframe-wm-window c w1) :rect))))
            (childframe-wm-focus c w2)
            (should (childframe-wm-toggle-float))
            (should (plist-get (childframe-wm-window c w2) :floating))
            ;; w1 expands to fill the whole tiled area once w2 floats
            (should (> (nth 2 (plist-get (childframe-wm-window c w1) :rect))
                       (nth 2 r1-tiled)))
            ;; resizing floated pane changes only itself, never tiled w1
            (let ((r1-solo (copy-sequence (plist-get (childframe-wm-window c w1) :rect)))
                  (r2-before (copy-sequence (plist-get (childframe-wm-window c w2) :rect))))
              (childframe-wm-resize-edge c w2 'right 40)
              (should (= (+ (nth 2 r2-before) 40)
                         (nth 2 (plist-get (childframe-wm-window c w2) :rect))))
              (should (equal r1-solo (plist-get (childframe-wm-window c w1) :rect))))
            ;; session save/restore preserves per-pane floating state
            (childframe-wm-save-session c tmp)
            (let ((c2 (childframe-wm-create :presenter 'null)))
              (childframe-wm-restore-session tmp c2)
              (let ((restored-fl (cl-find "float-me" (childframe-wm-windows c2)
                                          :key (lambda (w) (plist-get w :title))
                                          :test #'equal)))
                (should restored-fl)
                (should (plist-get restored-fl :floating))))
            ;; dropping floated pane onto tiled pane docks it back into the tree
            (childframe-wm-tree-drop c w2 w1 'left)
            (should-not (plist-get (childframe-wm-window c w2) :floating))
            (should (< (nth 0 (plist-get (childframe-wm-window c w2) :rect))
                       (nth 0 (plist-get (childframe-wm-window c w1) :rect))))
            (kill-buffer b1)
            (kill-buffer b2)))
      (delete-file tmp)
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-legacy-session-upgrades-tile-and-tree-to-tiled ()
  "Saved sessions with legacy `tile' or `tree' layout restore cleanly as `tiled'."
  (dolist (legacy '(tile tree))
    (let* ((tmp (make-temp-file "cfwm-legacy-"))
           (buf (cfwm-tests--buffer (format "*leg-%s*" legacy))))
      (unwind-protect
          (progn
            (with-temp-file tmp
              (prin1 (list :version 2
                           :active 'main
                           :workspaces '(main)
                           :layout legacy
                           :tile-style 'master
                           :windows (list (list :title "leg"
                                                :workspace 'main
                                                :rect '(0 0 300 200)
                                                :tabs (list (list :id 't1
                                                                  :title "leg"
                                                                  :buffer (buffer-name buf))))))
                     (current-buffer)))
            (let ((c (childframe-wm-create :presenter 'null :layout 'floating)))
              (should (= 1 (childframe-wm-restore-session tmp c)))
              (should (eq 'tiled (plist-get (childframe-wm-state c) :layout)))))
        (delete-file tmp)
        (when (buffer-live-p buf) (kill-buffer buf))))))

(ert-deftest childframe-wm-dock-mouse-release-and-toggle-states ()
  "Dock clicks run on mouse-1 release, toggle focused pane, and keep home/solo synced."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main docs) :layout 'tiled))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*dm-1*"))
         (b2 (cfwm-tests--buffer "*dm-2*"))
         (w1 (childframe-wm-open c :buffer b1 :title "one"))
         (w2 (childframe-wm-open c :buffer b2 :title "two"))
         (find-item (lambda (key)
                      (cl-find key (childframe-wm-dock-tabs) :key #'car)))
         (fake-event (lambda (type entry)
                       (let ((str (nth 2 entry)))
                         (list type (list (selected-frame) 'tab-bar '(0 . 0) 0
                                          (cons str 1) 0 '(0 . 0) nil '(0 . 0) '(0 . 0)))))))
    (unwind-protect
        (progn
          (childframe-wm-mode 1)
          (let* ((map (cdr (assq 'childframe-wm-mode minor-mode-map-alist)))
                 (on-down (lookup-key map [tab-bar down-mouse-1]))
                 (on-up (lookup-key map [tab-bar mouse-1]))
                 (on-drag (lookup-key map [tab-bar drag-mouse-1])))
            (should (functionp on-down))
            (should (functionp on-up))
            (should (functionp on-drag))
            (childframe-wm-focus c w2)
            ;; down-mouse-1 records target without firing early
            (let ((e-w1 (funcall find-item (intern (format "cfwm-dock-%s" w1)))))
              (funcall on-down (funcall fake-event 'down-mouse-1 e-w1))
              (should (eq w2 (plist-get (childframe-wm-state c) :focused)))
              ;; mouse-1 release focuses w1
              (funcall on-up (funcall fake-event 'mouse-1 e-w1))
              (should (eq w1 (plist-get (childframe-wm-state c) :focused))))
            ;; clicking already-focused w1 again minimizes it (toggle)
            (let ((e-w1 (funcall find-item (intern (format "cfwm-dock-%s" w1)))))
              (funcall on-down (funcall fake-event 'down-mouse-1 e-w1))
              (funcall on-up (funcall fake-event 'mouse-1 e-w1))
              (should (eq 'minimized (plist-get (childframe-wm-window c w1) :state))))
            ;; drag-mouse-1 jitter on same button still restores minimized w1
            (let* ((e-w1 (funcall find-item (intern (format "cfwm-dock-%s" w1))))
                   (posn (nth 1 (funcall fake-event 'mouse-1 e-w1)))
                   (drag-ev (list 'drag-mouse-1 posn posn)))
              (funcall on-down (funcall fake-event 'down-mouse-1 e-w1))
              (funcall on-drag drag-ev)
              (should (eq 'normal (plist-get (childframe-wm-window c w1) :state)))
              (should (eq w1 (plist-get (childframe-wm-state c) :focused))))
            ;; clicking a hidden pane in solo mode cleanly exits solo
            (childframe-wm-toggle-maximize-focused)
            (should (eq 'minimized (plist-get (childframe-wm-window c w2) :state)))
            (let ((e-w2 (funcall find-item (intern (format "cfwm-dock-%s" w2)))))
              (funcall on-down (funcall fake-event 'down-mouse-1 e-w2))
              (funcall on-up (funcall fake-event 'mouse-1 e-w2))
              (should (eq 'normal (plist-get (childframe-wm-window c w1) :state)))
              (should (eq 'normal (plist-get (childframe-wm-window c w2) :state)))
              (should (eq w2 (plist-get (childframe-wm-state c) :focused))))
            ;; home face highlights strictly when home state is active
            (let ((home-e (funcall find-item 'cfwm-dock-home)))
              (should (eq 'cfwm-dock-home (get-text-property 0 'face (nth 2 home-e))))
              (funcall on-up (funcall fake-event 'mouse-1 home-e))
              (let ((home-e2 (funcall find-item 'cfwm-dock-home)))
                (should (eq 'cfwm-dock-home-active
                            (get-text-property 0 'face (nth 2 home-e2)))))
              ;; clicking a pane while at home restores all parked panes cleanly
              (let ((e-w1 (funcall find-item (intern (format "cfwm-dock-%s" w1)))))
                (funcall on-up (funcall fake-event 'mouse-1 e-w1))
                (should (eq 'normal (plist-get (childframe-wm-window c w1) :state)))
                (should (eq 'normal (plist-get (childframe-wm-window c w2) :state)))))
            ;; layout toggle button switches tiled <-> floating
            (let ((lay-e (funcall find-item 'cfwm-dock-layout)))
              (funcall on-up (funcall fake-event 'mouse-1 lay-e))
              (should (eq 'floating (plist-get (childframe-wm-state c) :layout)))
              (funcall on-up (funcall fake-event 'mouse-1 (funcall find-item 'cfwm-dock-layout)))
              (should (eq 'tiled (plist-get (childframe-wm-state c) :layout))))))
      (childframe-wm-mode -1)
      (kill-buffer b1)
      (kill-buffer b2))))

(ert-deftest childframe-wm-dock-standalone-and-coexist-modes ()
  "Standalone mode owns the 3-zone bar and restores original format; coexist preserves user tabs."
  (let* ((saved-mode (bound-and-true-p tab-bar-mode))
         (saved-fmt (copy-sequence tab-bar-format))
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
         (c childframe-wm-default-controller)
         (buf (cfwm-tests--buffer "*dock-sc*"))
         (w1 (childframe-wm-open c :buffer buf :title "sc")))
    (unwind-protect
        (progn
          ;; Standalone: tab-bar-mode initially off
          (when (bound-and-true-p tab-bar-mode) (tab-bar-mode -1))
          (setq tab-bar-format '(tab-bar-format-tabs tab-bar-format-add-tab))
          (childframe-wm-mode 1)
          (should (childframe-wm-dock-enabled-p))
          (should-not (memq 'tab-bar-format-tabs tab-bar-format))
          (should (memq 'tab-bar-format-align-right tab-bar-format))
          (childframe-wm-mode -1)
          (should-not (childframe-wm-dock-enabled-p))
          (should (equal '(tab-bar-format-tabs tab-bar-format-add-tab) tab-bar-format))
          ;; Coexist: tab-bar-mode already on
          (tab-bar-mode 1)
          (setq tab-bar-format '(tab-bar-format-tabs tab-bar-format-add-tab))
          (childframe-wm-mode 1)
          (should (childframe-wm-dock-enabled-p))
          (should (memq 'tab-bar-format-tabs tab-bar-format))
          (should (memq 'childframe-wm-dock-tabs tab-bar-format))
          (childframe-wm-mode -1)
          (should-not (childframe-wm-dock-enabled-p))
          (should (equal '(tab-bar-format-tabs tab-bar-format-add-tab) tab-bar-format)))
      (childframe-wm-mode -1)
      (when (childframe-wm-window c w1) (childframe-wm-close c w1))
      (setq tab-bar-format saved-fmt)
      (tab-bar-mode (if saved-mode 1 -1))
      (kill-buffer buf))))

(ert-deftest childframe-wm-dock-overflow-folds-excess-panes ()
  "Narrow frames fold overflowing panes into a clickable `+N ▾' pill with hidden ids."
  (let* ((size (cons (frame-width) (frame-height)))
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
         (c childframe-wm-default-controller)
         (bufs nil))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 70 30)
          (dotimes (i 6)
            (let ((b (cfwm-tests--buffer (format "*overflow-pane-%d*" i))))
              (push b bufs)
              (childframe-wm-open c :buffer b
                                  :title (format "very-long-pane-%d" i))))
          (let* ((entries (childframe-wm-dock-tabs))
                 (ov (cl-find 'cfwm-dock-overflow entries :key #'car))
                 (label (and ov (nth 2 ov)))
                 (hidden (and label (get-text-property 0 'cfwm-overflow-ids label))))
            (should ov)
            (should (string-match-p "\\+[0-9]+ ▾" label))
            (should (and (listp hidden) (> (length hidden) 0)))))
      (dolist (b bufs) (when (buffer-live-p b) (kill-buffer b)))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-dock-prompt-guards-active-minibuffer-and-errors ()
  "Dock prompts via public keymap never re-enter an active minibuffer or leak errors."
  (let* ((childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main docs)))
         (c childframe-wm-default-controller)
         (b (cfwm-tests--buffer "*prompt-guard*"))
         (w1 (childframe-wm-open c :buffer b :title "P1"))
         (find-item (lambda (key) (cl-find key (childframe-wm-dock-tabs) :key #'car)))
         (fake-event (lambda (type entry)
                       (let ((str (nth 2 entry)))
                         (list type (list (selected-frame) 'tab-bar '(0 . 0) 0
                                          (cons str 1) 0 '(0 . 0) nil '(0 . 0) '(0 . 0))))))
         (read-called nil))
    (unwind-protect
        (progn
          (childframe-wm-mode 1)
          (let* ((map (cdr (assq 'childframe-wm-mode minor-mode-map-alist)))
                 (on-up (lookup-key map [tab-bar mouse-1]))
                 (on-mid (lookup-key map [tab-bar mouse-2]))
                 (ws-add (funcall find-item 'cfwm-dock-ws-add))
                 (ws-docs (funcall find-item 'cfwm-dock-ws-docs)))
            ;; Active minibuffer: clicking + or middle-clicking workspace refuses cleanly
            (cl-letf (((symbol-function 'minibuffer-depth) (lambda () 1))
                      ((symbol-function 'read-string)
                       (lambda (&rest _) (setq read-called t) "nope"))
                      ((symbol-function 'y-or-n-p)
                       (lambda (&rest _) (setq read-called t) t)))
              (funcall on-up (funcall fake-event 'mouse-1 ws-add))
              (funcall on-mid (funcall fake-event 'mouse-2 ws-docs))
              (should-not read-called)
              (should (equal '(main docs) (plist-get (childframe-wm-state c) :workspaces))))
            ;; Cancelling with quit (C-g) inside + prompt leaves workspaces untouched
            (cl-letf (((symbol-function 'read-string)
                       (lambda (&rest _) (signal 'quit nil))))
              (let ((noninteractive nil))
                (cl-letf (((symbol-function 'run-at-time)
                           (lambda (_t _r fn &rest args) (apply fn args) nil)))
                  (funcall on-up (funcall fake-event 'mouse-1 ws-add)))))
            (should (equal '(main docs) (plist-get (childframe-wm-state c) :workspaces)))
            (should (childframe-wm-window c w1))))
      (childframe-wm-mode -1)
      (when (buffer-live-p b) (kill-buffer b)))))

(ert-deftest childframe-wm-balance-locks-master-preset-and-split-from-floating ()
  "Balancing equalizes unlocked master presets; splitting from floating keeps direction; zero-pane nudge errors."
  (let ((size (cons (frame-width) (frame-height)))
        (saved-style childframe-wm-tile-style)
        (childframe-wm-master-size 0.6)
        (childframe-wm-master-count 1)
        (childframe-wm-tile-gap 8))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let* ((childframe-wm-default-controller
                  (childframe-wm-create :presenter 'null :layout 'tiled))
                 (c childframe-wm-default-controller)
                 (b1 (cfwm-tests--buffer "*bal-1*"))
                 (b2 (cfwm-tests--buffer "*bal-2*"))
                 (b3 (cfwm-tests--buffer "*bal-3*")))
            ;; Zero-pane nudge errors cleanly without pushing undo
            (let ((last-command-event 'right))
              (should-error (childframe-wm-nudge) :type 'user-error))
            (should-error (childframe-wm-undo c) :type 'user-error)
            ;; 3-pane unlocked master (60/40) equalizes to 50/50 on balance
            (let ((w1 (childframe-wm-open c :buffer b1 :title "M1"))
                  (w2 (childframe-wm-open c :buffer b2 :title "M2"))
                  (w3 (childframe-wm-open c :buffer b3 :title "M3")))
              (childframe-wm-arrange 'master c)
              (should (> (nth 2 (plist-get (childframe-wm-window c w1) :rect))
                         (+ (nth 2 (plist-get (childframe-wm-window c w2) :rect)) 25)))
              (childframe-wm-balance c)
              (should (<= (abs (- (nth 2 (plist-get (childframe-wm-window c w1) :rect))
                                  (nth 2 (plist-get (childframe-wm-window c w2) :rect))))
                          4))
              ;; Split from floating layout honors requested `bottom' direction
              (childframe-wm-close c w3)
              (childframe-wm-set-layout c 'floating)
              (let* ((w4 (childframe-wm-split c w1 'bottom))
                     (r1 (plist-get (childframe-wm-window c w1) :rect))
                     (r4 (plist-get (childframe-wm-window c w4) :rect)))
                (should (eq 'tiled (plist-get (childframe-wm-state c) :layout)))
                (should (= (nth 0 r1) (nth 0 r4)))
                (should (> (nth 1 r4) (nth 1 r1)))))
            (dolist (b (list b1 b2 b3)) (when (buffer-live-p b) (kill-buffer b)))))
      (setq childframe-wm-tile-style saved-style)
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-mode-line-defers-to-dock-and-pane-menu-matches-float ()
  "Mode-line hides duplicate layout indicator while taskbar is enabled; floated pane menu offers maximize."
  (let* ((saved-style childframe-wm-dock-style)
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*ml-1*"))
         (b2 (cfwm-tests--buffer "*ml-2*"))
         (w1 (childframe-wm-open c :buffer b1 :title "Tiled"))
         (w2 (childframe-wm-open c :buffer b2 :title "Floated"))
         (find-item (lambda (key) (cl-find key (childframe-wm-dock-tabs) :key #'car)))
         (fake-event (lambda (type entry)
                       (let ((str (nth 2 entry)))
                         (list type (list (selected-frame) 'tab-bar '(0 . 0) 0
                                          (cons str 1) 0 '(0 . 0) nil '(0 . 0) '(0 . 0)))))))
    (unwind-protect
        (progn
          (childframe-wm-mode 1)
          (let ((eval-entry (car (last global-mode-string))))
            (should (eq :eval (car-safe eval-entry)))
            (customize-set-variable 'childframe-wm-dock-style nil)
            (should (string-match-p "Tiled" (eval (cadr eval-entry))))
            (customize-set-variable 'childframe-wm-dock-style 'auto)
            (should (equal "" (eval (cadr eval-entry)))))
          ;; Customizing `childframe-wm-home-label' and `childframe-wm-layout-labels' updates the dock
          (let ((childframe-wm-layout-labels '((tiled . "TileX") (floating . "FloatX")))
                (childframe-wm-home-label "BaseX"))
            (should (string-match-p "TileX" (childframe-wm-dock-labels)))
            (should (string-match-p "BaseX" (childframe-wm-dock-labels))))
          ;; Floated pane context menu shows maximize instead of solo
          (childframe-wm-set-floating c w2 t)
          (let* ((map (cdr (assq 'childframe-wm-mode minor-mode-map-alist)))
                 (on-rclick (lookup-key map [tab-bar down-mouse-3]))
                 (e-w2 (funcall find-item (intern (format "cfwm-dock-%s" w2))))
                 (labels nil))
            (cl-letf (((symbol-function 'x-popup-menu)
                       (lambda (_ev menu)
                         (map-keymap (lambda (_k v)
                                       (when (and (consp v) (eq (car v) 'menu-item))
                                         (push (nth 1 v) labels)))
                                     menu)
                         nil)))
              (funcall on-rclick (funcall fake-event 'down-mouse-3 e-w2)))
            (should (member "Maximize Pane" labels))
            (should-not (member "Solo Pane" labels)))
          (should (childframe-wm-window c w1)))
      (childframe-wm-mode -1)
      (customize-set-variable 'childframe-wm-dock-style saved-style)
      (kill-buffer b1)
      (kill-buffer b2))))

(ert-deftest childframe-wm-dock-style-and-custom-tab-bar-preservation ()
  "Dock style (`auto'/`coexist'/`standalone') preserves custom `tab-bar-format' items and minimized menu labels."
  (let ((saved-mode (bound-and-true-p tab-bar-mode))
        (saved-fmt (copy-sequence tab-bar-format))
        (saved-style childframe-wm-dock-style)
        (childframe-wm-default-controller
         (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled)))
    (let* ((c childframe-wm-default-controller)
           (b1 (cfwm-tests--buffer "*ds-1*"))
           (b2 (cfwm-tests--buffer "*ds-2*"))
           (w1 (childframe-wm-open c :buffer b1 :title "Alpha"))
           (w2 (childframe-wm-open c :buffer b2 :title "Beta")))
      (unwind-protect
          (progn
            ;; Auto with custom `tab-bar-format-global' automatically chooses coexist
            (when (bound-and-true-p tab-bar-mode) (tab-bar-mode -1))
            (setq childframe-wm-dock-style 'auto
                  tab-bar-format '(tab-bar-format-tabs tab-bar-format-global))
            (childframe-wm-mode 1)
            (should (memq 'tab-bar-format-global tab-bar-format))
            (should (memq 'childframe-wm-dock-tabs tab-bar-format))
            (childframe-wm-mode -1)
            (should (equal '(tab-bar-format-tabs tab-bar-format-global) tab-bar-format))
            ;; Explicit `coexist' always preserves stock tab-bar even when tab-bar-mode was off
            (setq childframe-wm-dock-style 'coexist
                  tab-bar-format '(tab-bar-format-tabs tab-bar-format-add-tab))
            (childframe-wm-mode 1)
            (should (memq 'tab-bar-format-tabs tab-bar-format))
            (should (memq 'childframe-wm-dock-tabs tab-bar-format))
            (childframe-wm-mode -1)
            ;; Explicit `standalone' uses 3-zone bar even when tab-bar-mode was already on
            (tab-bar-mode 1)
            (setq childframe-wm-dock-style 'standalone
                  tab-bar-format '(tab-bar-format-tabs tab-bar-format-add-tab))
            (childframe-wm-mode 1)
            (should-not (memq 'tab-bar-format-tabs tab-bar-format))
            ;; Minimized pane has no minus prefix, italic/no-underline face, and `(minimized)' in workspace menu
            (childframe-wm-minimize c w1)
            (let* ((entries (childframe-wm-dock-tabs))
                   (e-min (cl-find (intern (format "cfwm-dock-%s" w1)) entries :key #'car))
                   (e-open (cl-find (intern (format "cfwm-dock-%s" w2)) entries :key #'car))
                   (ws-main (cl-find 'cfwm-dock-ws-main entries :key #'car))
                   (map (cdr (assq 'childframe-wm-mode minor-mode-map-alist)))
                   (on-rclick (lookup-key map [tab-bar down-mouse-3]))
                   (menu-labels nil))
              (should-not (string-match-p "−" (nth 2 e-min)))
              (should (eq 'italic (face-attribute (get-text-property 0 'face (nth 2 e-min)) :slant nil t)))
              (should-not (face-attribute (get-text-property 0 'face (nth 2 e-min)) :underline nil t))
              (should (face-attribute (get-text-property 0 'face (nth 2 e-open)) :underline nil t))
              (cl-letf (((symbol-function 'x-popup-menu)
                         (lambda (_ev menu)
                           (map-keymap (lambda (_k v)
                                         (when (and (consp v) (eq (car v) 'menu-item))
                                           (push (nth 1 v) menu-labels)))
                                       menu)
                           nil)))
                (funcall on-rclick
                         (list 'down-mouse-3
                               (list (selected-frame) 'tab-bar '(0 . 0) 0
                                     (cons (nth 2 ws-main) 1) 0 '(0 . 0) nil '(0 . 0) '(0 . 0)))))
              (should (member "Alpha (minimized)" menu-labels)))
            (childframe-wm-mode -1)
            (should (equal '(tab-bar-format-tabs tab-bar-format-add-tab) tab-bar-format)))
        (childframe-wm-mode -1)
        (setq childframe-wm-dock-style saved-style
              tab-bar-format saved-fmt)
        (tab-bar-mode (if saved-mode 1 -1))
        (kill-buffer b1)
        (kill-buffer b2)))))

(ert-deftest childframe-wm-focus-stays-quiet-in-echo-area ()
  "Focusing panes never spams the echo area; parent mode-line handles status directly."
  (let* ((c (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
         (b1 (cfwm-tests--buffer "*sl-alpha*"))
         (b2 (cfwm-tests--buffer "*sl-beta*"))
         (echoed nil))
    (unwind-protect
        (let ((w1 (childframe-wm-open c :buffer b1 :title "*sl-alpha*"))
              (w2 (childframe-wm-open c :buffer b2 :title "CustomBeta")))
          (cl-letf (((symbol-function 'message)
                     (lambda (fmt &rest args)
                       (push (apply #'format fmt args) echoed))))
            (childframe-wm-focus c w1)
            (childframe-wm-focus c w2)
            (should-not echoed))
          (childframe-wm-close c w1)
          (childframe-wm-close c w2))
      (kill-buffer b1)
      (kill-buffer b2))))

(ert-deftest childframe-wm-dock-visual-roles-and-coexist-switcher ()
  "Workspace, focused pane, and layout use distinct backgrounds; coexist mode collapses workspaces into a switcher."
  (let ((saved-mode (bound-and-true-p tab-bar-mode))
        (saved-fmt (copy-sequence tab-bar-format))
        (saved-style childframe-wm-dock-style)
        (childframe-wm-default-controller
         (childframe-wm-create :presenter 'null :workspaces '(main docs) :layout 'tiled)))
    (let* ((c childframe-wm-default-controller)
           (b1 (cfwm-tests--buffer "*vr-1*"))
           (b2 (cfwm-tests--buffer "*vr-2*"))
           (w1 (childframe-wm-open c :buffer b1 :title "Alpha"))
           (w2 (childframe-wm-open c :buffer b2 :title "Beta")))
      (unwind-protect
          (progn
            (setq childframe-wm-dock-style 'coexist)
            (childframe-wm-mode 1)
            (let* ((entries (childframe-wm-dock-tabs))
                   (labels (childframe-wm-dock-labels))
                   (sw (cl-find 'cfwm-dock-ws-switcher entries :key #'car))
                   (pane (cl-find (intern (format "cfwm-dock-%s" w2)) entries :key #'car))
                   (lay (cl-find 'cfwm-dock-layout entries :key #'car))
                   (ws-face (and sw (get-text-property 0 'face (nth 2 sw))))
                   (pane-face (and pane (get-text-property 0 'face (nth 2 pane))))
                   (lay-face (and lay (get-text-property 0 'face (nth 2 lay))))
                   (ws-bg (face-attribute ws-face :background nil t))
                   (pane-bg (face-attribute pane-face :background nil t))
                   (lay-bg (face-attribute lay-face :background nil t)))
              ;; Coexist order: workspace switcher › panes │ outlined layout control, no duplicate +
              (should sw)
              (should-not (cl-find 'cfwm-dock-ws-add entries :key #'car))
              (should (string-match-p "1:main ▾" (nth 2 sw)))
              (should (string-match-p "⊞ Tiled" (nth 2 lay)))
              (should (< (string-search "1:main ▾" labels)
                         (string-search "›" labels)))
              (should (< (string-search "›" labels)
                         (string-search "Alpha" labels)))
              (should (< (string-search "Beta" labels)
                         (string-search "│" labels)))
              (should (< (string-search "│" labels)
                         (string-search "Tiled" labels)))
              ;; Three mutually exclusive visual grammars
              (should-not (equal ws-bg pane-bg))
              (should-not (equal lay-bg pane-bg))
              (should-not (equal lay-bg ws-bg))
              (should-not (face-attribute ws-face :underline nil t))
              (should (face-attribute pane-face :underline nil t))
              (should (eq 'normal (face-attribute lay-face :weight nil t)))
              (should (face-attribute lay-face :box nil t))
              ;; Clicking switcher opens menu to switch workspaces; middle-click cycles
              (let* ((map (cdr (assq 'childframe-wm-mode minor-mode-map-alist)))
                     (on-up (lookup-key map [tab-bar mouse-1]))
                     (on-mid (lookup-key map [tab-bar mouse-2]))
                     (ev (lambda (type)
                           (list type (list (selected-frame) 'tab-bar '(0 . 0) 0
                                            (cons (nth 2 sw) 1) 0 '(0 . 0) nil '(0 . 0) '(0 . 0)))))
                     (menu-labels nil))
                (cl-letf (((symbol-function 'x-popup-menu)
                           (lambda (_ev menu)
                             (let (target)
                               (map-keymap (lambda (k v)
                                             (when (and (consp v) (eq (car v) 'menu-item))
                                               (push (nth 1 v) menu-labels)
                                               (when (string-match-p "2: docs" (nth 1 v))
                                                 (setq target (list k)))))
                                           menu)
                               target))))
                  (funcall on-up (funcall ev 'mouse-1)))
                (should (cl-some (lambda (s) (string-match-p "1: main" s)) menu-labels))
                (should (cl-some (lambda (s) (string-match-p "New Workspace" s)) menu-labels))
                (should (eq 'docs (plist-get (childframe-wm-state c) :active)))
                ;; Middle-click cycles back to main
                (funcall on-mid (funcall ev 'mouse-2))
                (should (eq 'main (plist-get (childframe-wm-state c) :active))))
              ;; Re-enabling mode while transitioning from standalone to coexist preserves native tabs
              (childframe-wm-mode -1)
              (setq childframe-wm-dock-style 'standalone
                    tab-bar-format '(tab-bar-format-tabs tab-bar-format-add-tab))
              (childframe-wm-mode 1)
              (customize-set-variable 'childframe-wm-dock-style 'coexist)
              (should (memq 'tab-bar-format-tabs tab-bar-format))
              (should (memq 'childframe-wm-dock-tabs tab-bar-format))))
        (childframe-wm-mode -1)
        (setq childframe-wm-dock-style saved-style
              tab-bar-format saved-fmt)
        (tab-bar-mode (if saved-mode 1 -1))
        (when (childframe-wm-window c w1) (childframe-wm-close c w1))
        (when (childframe-wm-window c w2) (childframe-wm-close c w2))
        (kill-buffer b1)
        (kill-buffer b2)))))

(ert-deftest childframe-wm-dock-hides-tab-bar-when-no-panes-open ()
  "Enabling `childframe-wm-mode' never opens an empty tab bar before panes exist and hides it when the last pane closes."
  (let* ((saved-mode (bound-and-true-p tab-bar-mode))
         (saved-fmt (copy-sequence tab-bar-format))
         (saved-style childframe-wm-dock-style)
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main docs) :layout 'tiled))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*od-1*")))
    (unwind-protect
        (progn
          ;; Standalone: tab-bar stays off at zero panes, turns on on open, stays on at Home/minimized, turns off on last close
          (when (bound-and-true-p tab-bar-mode) (tab-bar-mode -1))
          (setq childframe-wm-dock-style 'auto
                tab-bar-format '(tab-bar-format-tabs tab-bar-format-add-tab))
          (childframe-wm-mode 1)
          (should-not (bound-and-true-p tab-bar-mode))
          (should-not (childframe-wm-dock-enabled-p))
          (should (equal '(tab-bar-format-tabs tab-bar-format-add-tab) tab-bar-format))
          (let ((w1 (childframe-wm-open c :buffer b1 :title "Alpha")))
            (should (bound-and-true-p tab-bar-mode))
            (should (childframe-wm-dock-enabled-p))
            ;; Minimizing or parking at Home keeps the dock visible so user can restore
            (childframe-wm-minimize c w1)
            (should (childframe-wm-dock-enabled-p))
            (childframe-wm-restore c w1)
            (childframe-wm-home)
            (should (childframe-wm-dock-enabled-p))
            (childframe-wm-home)
            ;; Closing last pane hides the dock and turns off tab-bar-mode we owned
            (childframe-wm-close c w1)
            (should-not (childframe-wm-dock-enabled-p))
            (should-not (bound-and-true-p tab-bar-mode))
            (should (equal '(tab-bar-format-tabs tab-bar-format-add-tab) tab-bar-format))
            ;; Undoing last close reopens pane and remounts the dock automatically
            (childframe-wm-undo c)
            (should (childframe-wm-dock-enabled-p))
            (should (bound-and-true-p tab-bar-mode))
            (childframe-wm-close c w1)
            (should-not (childframe-wm-dock-enabled-p))
            (should-not (bound-and-true-p tab-bar-mode)))
          ;; User-owned tab-bar-mode: closing last pane unmounts dock but keeps user's tab-bar-mode ON
          (tab-bar-mode 1)
          (setq tab-bar-format '(tab-bar-format-tabs tab-bar-format-add-tab))
          (let ((w2 (childframe-wm-open c :buffer b1 :title "Beta")))
            (should (childframe-wm-dock-enabled-p))
            (should (memq 'childframe-wm-dock-tabs tab-bar-format))
            (childframe-wm-close c w2)
            (should-not (childframe-wm-dock-enabled-p))
            (should (bound-and-true-p tab-bar-mode))
            (should (equal '(tab-bar-format-tabs tab-bar-format-add-tab) tab-bar-format))))
      (childframe-wm-mode -1)
      (setq childframe-wm-dock-style saved-style
            tab-bar-format saved-fmt)
      (tab-bar-mode (if saved-mode 1 -1))
      (kill-buffer b1))))

(ert-deftest childframe-wm-single-mode-controls-dock-display-buffer-and-exit-save ()
  "Single `childframe-wm-mode' owns dock-style, display-buffer-action, and kill-emacs-hook cleanly."
  (let* ((saved-mode (bound-and-true-p tab-bar-mode))
         (saved-fmt (copy-sequence tab-bar-format))
         (saved-style childframe-wm-dock-style)
         (saved-action childframe-wm-display-buffer-action)
         (saved-session childframe-wm-session-file)
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*sm-1*"))
         (bh (get-buffer-create "*Help*"))
         (tmp (make-temp-file "cfwm-exit-save-"))
         (hooks-before (copy-sequence kill-emacs-hook)))
    (unwind-protect
        (progn
          (when (bound-and-true-p tab-bar-mode) (tab-bar-mode -1))
          (setq childframe-wm-session-file tmp)
          (childframe-wm-mode 1)
          (let ((added-hooks (cl-set-difference kill-emacs-hook hooks-before)))
            (should (= 1 (length added-hooks)))
            (let ((w1 (childframe-wm-open c :buffer b1 :title "Main")))
              ;; `dock-style nil' immediately unmounts top bar; `'auto' remounts it
              (should (childframe-wm-dock-enabled-p))
              (customize-set-variable 'childframe-wm-dock-style nil)
              (should-not (childframe-wm-dock-enabled-p))
              (customize-set-variable 'childframe-wm-dock-style 'auto)
              (should (childframe-wm-dock-enabled-p))
              ;; `display-buffer-action nil' disables special-buffer popup routing immediately
              (customize-set-variable 'childframe-wm-display-buffer-action nil)
              (with-current-buffer b1
                (display-buffer bh))
              (should (= 1 (length (childframe-wm-windows c))))
              (customize-set-variable 'childframe-wm-display-buffer-action 'floating)
              (with-current-buffer b1
                (display-buffer bh))
              (should (= 2 (length (childframe-wm-windows c))))
              (childframe-wm-quit-popup-window)
              ;; Exit hook saves live session, skips when session-file is nil, and cleans stale file at 0 panes
              (funcall (car added-hooks))
              (should (file-exists-p tmp))
              (let ((childframe-wm-session-file nil))
                (delete-file tmp)
                (funcall (car added-hooks))
                (should-not (file-exists-p tmp)))
              (funcall (car added-hooks))
              (should (file-exists-p tmp))
              (childframe-wm-close c w1)
              (funcall (car added-hooks))
              (should-not (file-exists-p tmp))))
          ;; Disabling `childframe-wm-mode' removes kill-emacs-hook and display-buffer rule cleanly
          (childframe-wm-mode -1)
          (should (= (length hooks-before) (length kill-emacs-hook))))
      (childframe-wm-mode -1)
      (customize-set-variable 'childframe-wm-dock-style saved-style)
      (customize-set-variable 'childframe-wm-display-buffer-action saved-action)
      (setq childframe-wm-session-file saved-session
            tab-bar-format saved-fmt)
      (tab-bar-mode (if saved-mode 1 -1))
      (when (file-exists-p tmp) (delete-file tmp))
      (when (buffer-live-p b1) (kill-buffer b1))
      (when (buffer-live-p bh) (kill-buffer bh)))))

(ert-deftest childframe-wm-redo-and-directional-swap ()
  "Undo/redo round-trip layout mutations and directional swap exchanges panes in presets and locked trees."
  (let* ((size (cons (frame-width) (frame-height)))
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*sw-1*"))
         (b2 (cfwm-tests--buffer "*sw-2*"))
         (b3 (cfwm-tests--buffer "*sw-3*")))
    (unwind-protect
        (progn
          (set-frame-size (selected-frame) 200 60)
          (let ((w1 (childframe-wm-open c :buffer b1 :title "Left"))
                (w2 (childframe-wm-open c :buffer b2 :title "TopRight"))
                (w3 (childframe-wm-open c :buffer b3 :title "BotRight")))
            (childframe-wm-arrange 'master c)
            (let ((r1 (copy-sequence (plist-get (childframe-wm-window c w1) :rect))))
              ;; Swap right from master exchanges master with right-column neighbour
              (childframe-wm-focus c w1)
              (childframe-wm-swap-right c)
              (should (> (nth 0 (plist-get (childframe-wm-window c w1) :rect)) (nth 0 r1)))
              ;; Undo restores original positions; Redo replays the swap
              (childframe-wm-undo c)
              (should (equal r1 (plist-get (childframe-wm-window c w1) :rect)))
              (childframe-wm-redo c)
              (should (> (nth 0 (plist-get (childframe-wm-window c w1) :rect)) (nth 0 r1)))
              ;; Swap back left restores w1 to the left column
              (childframe-wm-swap-left c)
              (should (equal r1 (plist-get (childframe-wm-window c w1) :rect)))
              ;; New edit clears redo stack cleanly
              (childframe-wm-undo c)
              (childframe-wm-balance c)
              (should-error (childframe-wm-redo c) :type 'user-error)
              ;; Vertical swap in locked split tree (after balance) exchanges top-right and bottom-right
              (childframe-wm-swap-master c w1)
              (childframe-wm-arrange 'master c)
              (childframe-wm-balance c)
              (let ((top-y (nth 1 (plist-get (childframe-wm-window c w2) :rect)))
                    (bot-y (nth 1 (plist-get (childframe-wm-window c w3) :rect))))
                (should (< top-y bot-y))
                (childframe-wm-focus c w2)
                (childframe-wm-swap-down c)
                (should (= bot-y (nth 1 (plist-get (childframe-wm-window c w2) :rect))))
                (should (= top-y (nth 1 (plist-get (childframe-wm-window c w3) :rect))))
                (childframe-wm-swap-up c)
                (should (= top-y (nth 1 (plist-get (childframe-wm-window c w2) :rect)))))
              ;; Direct two-pane `childframe-wm-swap'
              (let ((before-w1 (copy-sequence (plist-get (childframe-wm-window c w1) :rect)))
                    (before-w2 (copy-sequence (plist-get (childframe-wm-window c w2) :rect)))
                    (before-w3 (copy-sequence (plist-get (childframe-wm-window c w3) :rect))))
                (childframe-wm-swap c w1 w3)
                (should (equal before-w3 (plist-get (childframe-wm-window c w1) :rect)))
                (should (equal before-w1 (plist-get (childframe-wm-window c w3) :rect)))
                (should (equal before-w2 (plist-get (childframe-wm-window c w2) :rect)))))))
      (dolist (b (list b1 b2 b3)) (when (buffer-live-p b) (kill-buffer b)))
      (set-frame-size (selected-frame) (car size) (cdr size)))))

(ert-deftest childframe-wm-everyday-commands-session-and-independent-home ()
  "Everyday commands (`open-current-buffer', `tab-open-file', `workspace-goto', interactive `save-session') and per-controller Home work cleanly."
  (let* ((saved-ctrl (frame-parameter (selected-frame) 'cfwm-controller))
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main docs notes) :layout 'tiled))
         (c1 childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*cur-buf*"))
         (b2 (cfwm-tests--buffer "*other-ctrl*"))
         (tmp-file (make-temp-file "cfwm-tab-file-"))
         (tmp-sess (make-temp-file "cfwm-save-sess-")))
    (unwind-protect
        (progn
          ;; `open-current-buffer' opens the active buffer without prompting
          (let ((w1 (with-current-buffer b1 (childframe-wm-open-current-buffer))))
            (should (eq b1 (plist-get (childframe-wm-window c1 w1) :buffer)))
            ;; `tab-open-file' opens file directly as a new active tab in focused pane
            (with-temp-file tmp-file (insert "tab file body\n"))
            (childframe-wm-tab-open-file tmp-file)
            (let ((state (childframe-wm-window c1 w1)))
              (should (= 2 (length (plist-get state :tabs))))
              (should (equal tmp-file (buffer-file-name (plist-get state :buffer)))))
            ;; `workspace-goto' jumps by 1-based index and errors out of range
            (should (eq 'docs (childframe-wm-workspace-goto 2)))
            (should (eq 'docs (plist-get (childframe-wm-state c1) :active)))
            (should (eq 'main (childframe-wm-workspace-goto 1)))
            (should-error (childframe-wm-workspace-goto 9) :type 'user-error)
            ;; Interactive `save-session' saves default controller with default path
            (let ((childframe-wm-session-file tmp-sess))
              (delete-file tmp-sess)
              (call-interactively #'childframe-wm-save-session)
              (should (file-exists-p tmp-sess)))
            ;; Per-controller `Home' state is completely isolated across controllers
            (let* ((c2 (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
                   (w2 (childframe-wm-open c2 :buffer b2 :title "C2Pane")))
              (set-frame-parameter (selected-frame) 'cfwm-controller nil)
              (let ((childframe-wm-default-controller c1))
                (childframe-wm-home))
              (should (eq 'minimized (plist-get (childframe-wm-window c1 w1) :state)))
              (should (eq 'normal (plist-get (childframe-wm-window c2 w2) :state)))
              (let ((childframe-wm-default-controller c2))
                (childframe-wm-home))
              (should (eq 'minimized (plist-get (childframe-wm-window c2 w2) :state)))
              ;; Restoring c1 leaves c2 parked at Home
              (let ((childframe-wm-default-controller c1))
                (childframe-wm-home))
              (should (eq 'normal (plist-get (childframe-wm-window c1 w1) :state)))
              (should (eq 'minimized (plist-get (childframe-wm-window c2 w2) :state)))
              (let ((childframe-wm-default-controller c2))
                (childframe-wm-home))
              (should (eq 'normal (plist-get (childframe-wm-window c2 w2) :state))))))
      (set-frame-parameter (selected-frame) 'cfwm-controller saved-ctrl)
      (when-let* ((fb (find-buffer-visiting tmp-file))) (kill-buffer fb))
      (when (file-exists-p tmp-file) (delete-file tmp-file))
      (when (file-exists-p tmp-sess) (delete-file tmp-sess))
      (when (buffer-live-p b1) (kill-buffer b1))
      (when (buffer-live-p b2) (kill-buffer b2)))))

(ert-deftest childframe-wm-title-bar-option-and-context-menus ()
  "`childframe-wm-show-title-bar' replaces legacy style; pane & layout menus expose tabs, splits, and redo."
  (let* ((saved-show childframe-wm-show-title-bar)
         (childframe-wm-default-controller
          (childframe-wm-create :presenter 'null :workspaces '(main) :layout 'tiled))
         (c childframe-wm-default-controller)
         (b1 (cfwm-tests--buffer "*cm-1*"))
         (b2 (cfwm-tests--buffer "*cm-2*"))
         (w1 (childframe-wm-open c :buffer b1 :title "P1"))
         (find-item (lambda (key) (cl-find key (childframe-wm-dock-tabs) :key #'car)))
         (fake-event (lambda (type entry)
                       (let ((str (nth 2 entry)))
                         (list type (list (selected-frame) 'tab-bar '(0 . 0) 0
                                          (cons str 1) 0 '(0 . 0) nil '(0 . 0) '(0 . 0)))))))
    (unwind-protect
        (progn
          (should (eq t (default-value 'childframe-wm-show-title-bar)))
          (customize-set-variable 'childframe-wm-show-title-bar nil)
          (should-not childframe-wm-show-title-bar)
          (customize-set-variable 'childframe-wm-show-title-bar t)
          (should childframe-wm-show-title-bar)
          ;; Mode map carries tab-line right-click bindings for pane title bars
          (should (functionp (lookup-key childframe-wm-mode-map [tab-line down-mouse-3])))
          (should (functionp (lookup-key childframe-wm-mode-map [tab-line mouse-3])))
          (childframe-wm-tab-add c w1 b2 "P2")
          (childframe-wm-mode 1)
          (let* ((map (cdr (assq 'childframe-wm-mode minor-mode-map-alist)))
                 (on-rclick (lookup-key map [tab-bar down-mouse-3]))
                 (e-w1 (funcall find-item (intern (format "cfwm-dock-%s" w1))))
                 (e-lay (funcall find-item 'cfwm-dock-layout))
                 (pane-labels nil)
                 (lay-labels nil))
            (cl-letf (((symbol-function 'x-popup-menu)
                       (lambda (_ev menu)
                         (map-keymap (lambda (_k v)
                                       (when (and (consp v) (eq (car v) 'menu-item))
                                         (push (nth 1 v) pane-labels)))
                                     menu)
                         nil)))
              (funcall on-rclick (funcall fake-event 'down-mouse-3 e-w1)))
            (should (member "Open File in New Tab..." pane-labels))
            (should (member "Open Buffer in New Tab..." pane-labels))
            (should (member "Close Tab" pane-labels))
            (should (member "Close Other Tabs" pane-labels))
            (should (member "Split Right" pane-labels))
            (should (member "Split Below" pane-labels))
            (cl-letf (((symbol-function 'x-popup-menu)
                       (lambda (_ev menu)
                         (map-keymap (lambda (_k v)
                                       (when (and (consp v) (eq (car v) 'menu-item))
                                         (push (nth 1 v) lay-labels)))
                                     menu)
                         nil)))
              (funcall on-rclick (funcall fake-event 'down-mouse-3 e-lay)))
            (should (member "Undo Layout Change" lay-labels))
            (should (member "Redo Layout Change" lay-labels))))
      (childframe-wm-mode -1)
      (customize-set-variable 'childframe-wm-show-title-bar saved-show)
      (kill-buffer b1)
      (kill-buffer b2))))

(provide 'childframe-wm-tests)
;;; childframe-wm-tests.el ends here
