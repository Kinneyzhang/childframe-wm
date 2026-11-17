;;; -*- lexical-binding: t; -*-
;;; Tests for childframe-wm.  Public behaviour only.

(require 'ert)
(require 'childframe-wm)

(defun cfwm-tests--buffer (&optional name)
  (let ((buffer (generate-new-buffer (or name "*cfwm-test*"))))
    (with-current-buffer buffer (insert "hello"))
    buffer))

(defun cfwm-tests--controller ()
  (childframe-wm-create :presenter 'null :workspaces '(main work)))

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
column 176 pixels wide out of 1440."
  (let ((controller (cfwm-tests--controller)))
    (dotimes (i 4)
      (childframe-wm-open controller
                          :title (format "w%d" (1+ i))
                          :buffer (cfwm-tests--buffer)))
    (childframe-wm-set-layout controller 'tree)
    (dotimes (_ 6)
      (let* ((ids (mapcar (lambda (pane) (plist-get pane :id))
                          (childframe-wm-windows controller)))
             (dragged (car ids))
             (target (cadr ids)))
        (childframe-wm-tree-drop controller dragged target
                                 (if (zerop (random 2)) 'left 'top))))
    (let* ((panes (childframe-wm-windows controller))
           (widths (mapcar (lambda (pane) (nth 2 (plist-get pane :rect))) panes)))
      (should (= 4 (length panes)))
      (should (= 1 (length (delete-dups widths)))))))
