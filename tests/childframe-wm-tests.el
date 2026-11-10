;;; -*- lexical-binding: t; -*-
;;; Tests for childframe-wm.  Public behaviour only.

(require 'ert)
(require 'childframe-wm)

(defun cfw-tests--buffer (&optional name)
  (let ((buffer (generate-new-buffer (or name "*cfw-test*"))))
    (with-current-buffer buffer (insert "hello"))
    buffer))

(defun cfw-tests--controller ()
  (childframe-wm-create :presenter 'null :workspaces '(main work)))

(ert-deftest childframe-wm-create-describes-itself ()
  "A new controller starts on its first workspace with no windows."
  (let ((state (childframe-wm-state (cfw-tests--controller))))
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
  (let* ((controller (cfw-tests--controller))
         (buffer (cfw-tests--buffer)))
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
  (let* ((controller (cfw-tests--controller))
         (buffer (cfw-tests--buffer "*cfw-named*")))
    (let* ((id (childframe-wm-open controller :buffer buffer))
           (state (childframe-wm-window controller id)))
      (should (equal "*cfw-named*" (plist-get state :title)))
      (should (equal 4 (length (plist-get state :rect)))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-open-rejects-invalid-input ()
  "A dead buffer, an unknown policy, a bad dismiss or rect, or an unknown workspace signals."
  (let* ((controller (cfw-tests--controller))
         (buffer (cfw-tests--buffer))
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
  (let* ((controller (cfw-tests--controller))
         (buffer (cfw-tests--buffer)))
    (let ((id (childframe-wm-open controller :buffer buffer)))
      (should (childframe-wm-close controller id))
      (should (buffer-live-p buffer))
      (should (null (childframe-wm-close controller id)))
      (should (null (childframe-wm-windows controller))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-close-kills-when-asked ()
  "A kill close policy kills the buffer it was told to own."
  (let* ((controller (cfw-tests--controller))
         (buffer (cfw-tests--buffer)))
    (let ((id (childframe-wm-open controller :buffer buffer :close 'kill)))
      (should (childframe-wm-close controller id))
      (should-not (buffer-live-p buffer)))))

(ert-deftest childframe-wm-focus-orders-the-stack ()
  "Focusing an older window moves it to the top of the stack."
  (let* ((controller (cfw-tests--controller))
         (first (childframe-wm-open controller :buffer (cfw-tests--buffer)))
         (second (childframe-wm-open controller :buffer (cfw-tests--buffer))))
    (should (eq second (plist-get (childframe-wm-state controller) :focused)))
    (should (eq first (childframe-wm-focus controller first)))
    (let ((state (childframe-wm-state controller)))
      (should (eq first (plist-get state :focused)))
      (should (equal (list first second) (plist-get state :stack))))
    (should-error (childframe-wm-focus controller 'missing) :type 'childframe-wm-error)))

(ert-deftest childframe-wm-close-returns-focus-to-the-newest-live-window ()
  "Closing the focused window focuses the newest window that is still open."
  (let* ((controller (cfw-tests--controller))
         (first (childframe-wm-open controller :buffer (cfw-tests--buffer)))
         (second (childframe-wm-open controller :buffer (cfw-tests--buffer)))
         (third (childframe-wm-open controller :buffer (cfw-tests--buffer))))
    (childframe-wm-close controller third)
    (let ((state (childframe-wm-state controller)))
      (should (eq second (plist-get state :focused)))
      (should (equal (list second first) (plist-get state :stack))))))

(ert-deftest childframe-wm-open-switches-workspace ()
  "Opening into another workspace makes it the active one."
  (let* ((controller (cfw-tests--controller))
         (buffer (cfw-tests--buffer)))
    (let ((id (childframe-wm-open controller :buffer buffer :workspace 'work)))
      (should (eq 'work (plist-get (childframe-wm-state controller) :active)))
      (should (eq 'work (plist-get (childframe-wm-window controller id) :workspace))))
    (kill-buffer buffer)))

(ert-deftest childframe-wm-state-is-detached ()
  "Callers can retain the returned state without changing the controller."
  (let* ((controller (cfw-tests--controller))
         (buffer (cfw-tests--buffer)))
    (let* ((id (childframe-wm-open controller :buffer buffer :intent '(rect 1 2 30 40)))
           (state (childframe-wm-window controller id)))
      (setf (nth 1 (plist-get state :rect)) 999)
      (should (equal '(1 2 30 40)
                     (plist-get (childframe-wm-window controller id) :rect))))
    (kill-buffer buffer)))

(provide 'childframe-wm-tests)
;;; childframe-wm-tests.el ends here
