;;; childframe-wm.el --- Manage floating windows in child frames -*- lexical-binding: t; -*-

;; Copyright (C) 2026 childframe-wm contributors
;; SPDX-License-Identifier: GPL-3.0-or-later
;; Author: childframe-wm contributors
;; Version: 0.1.0
;; Package-Requires: ((emacs "30.1"))
;; Keywords: frames, convenience
;; URL: https://forgejo.vhkd.top/geekinney/childframe-wm

;;; Commentary:

;; Public API
;;
;; Put a window anywhere on top of your Emacs session: each window is a real
;; child frame that holds an ordinary buffer, so every major mode, key binding
;; and completion command keeps working inside it.  A controller owns the
;; records, the stacking order, the focus history and the geometry; the frames
;; are only its presentation.
;;
;; Load this package with (require 'childframe-wm).  Only the interfaces listed
;; below are supported for use by other packages; unlisted symbols are internal
;; even without a double hyphen.  This file is the only public API inventory.
;;
;; Function: childframe-wm-create (&key name (workspaces '(main)) (presenter 'frames))
;;;###autoload (autoload 'childframe-wm-create "childframe-wm" nil nil)
;; Create a controller and return it.  NAME defaults to "*childframe-wm*".
;; WORKSPACES is a nonempty list of workspace keys, default `(main)'.  PRESENTER
;; is `frames' (the default) to draw real child frames, or `null' to record
;; operations without creating a frame, which is what batch tests use.
;;
;; Function: childframe-wm-open (controller &key title buffer intent close dismiss dedicated workspace)
;;;###autoload (autoload 'childframe-wm-open "childframe-wm" nil nil)
;; Open BUFFER in a window and return its id, a symbol.  TITLE defaults to the
;; buffer name and is the text of the window's title bar.  INTENT is
;; `(rect X Y W H)' in pixels relative to the parent frame, or
;; `(:at ANCHOR :width COLS :height ROWS)' resolved against the parent frame's
;; work area.  CLOSE is `bury' (default, keep the buffer), `kill' or `stop`.
;; DISMISS is nil (default, keep the window until closed), `t' (hide it when the
;; session travels elsewhere) or a number of seconds.  DEDICATED non-nil stops
;; `display-buffer' from replacing the buffer.  WORKSPACE defaults to the
;; controller's active workspace.
;;
;; Function: childframe-wm-close (controller id)
;;;###autoload (autoload 'childframe-wm-close "childframe-wm" nil nil)
;; Close window ID: remove its record, release its frame, apply its CLOSE policy
;; to the content and move focus to the next window in the focus history.  Safe
;; to call twice; it returns nil when ID is already gone.
;;
;; Function: childframe-wm-focus (controller id)
;;;###autoload (autoload 'childframe-wm-focus "childframe-wm" nil nil)
;; Raise and select window ID, and make it the newest entry of the focus
;; history.  Its workspace becomes the active one.  Signals
;; `childframe-wm-error' for an unknown id.
;;
;; Function: childframe-wm-window (controller id)
;;;###autoload (autoload 'childframe-wm-window "childframe-wm" nil nil)
;; Return detached public state for window ID, or nil when it is unknown.  The
;; caller may retain the result.
;;
;; Function: childframe-wm-windows (controller)
;;;###autoload (autoload 'childframe-wm-windows "childframe-wm" nil nil)
;; Return detached public state plists for every window, newest first.  A caller
;; may retain the result.
;;
;; Function: childframe-wm-state (controller)
;;;###autoload (autoload 'childframe-wm-state "childframe-wm" nil nil)
;; Return a detached plist describing the controller: its workspaces, the
;; active one, the window ids in stacking order and the focused id.
;;
;; Variable: childframe-wm-default-controller
;; The controller the interactive commands use.  Nil means they create one on
;; first use, with a single `main' workspace and the `frames' presenter.
;;
;; Function: childframe-wm-open-buffer (buffer)
;;;###autoload (autoload 'childframe-wm-open-buffer "childframe-wm" t)
;; Interactive: show BUFFER in a new window of the default controller and focus
;; it.  Prompts for a buffer.  Returns the window id.
;;
;; Function: childframe-wm-open-file (file)
;;;###autoload (autoload 'childframe-wm-open-file "childframe-wm" t)
;; Interactive: visit FILE and show it in a new window.  Returns the window id.
;;
;; Function: childframe-wm-cycle (&optional n)
;;;###autoload (autoload 'childframe-wm-cycle "childframe-wm" t)
;; Interactive: focus the next window in the stack, N times.  With no window
;; open it does nothing.  Returns the focused id.
;;
;; Function: childframe-wm-close-focused ()
;;;###autoload (autoload 'childframe-wm-close-focused "childframe-wm" t)
;; Interactive: close the focused window of the default controller.  Returns
;; non-nil when it closed one.
;;
;; Function: childframe-wm-minimize (controller id)
;; Hide window ID in CONTROLLER and move the focus to the next live window.  The
;; window keeps its record, its content and its place in the stack, so it can be
;; restored.  Returns the id, or nil when ID is not open.
;;
;; Function: childframe-wm-restore (controller id)
;; Show a minimized window ID again and focus it.  `childframe-wm-focus' on a
;; minimized window restores it too.  Returns the id, or nil when ID is not open.
;;
;; Function: childframe-wm-minimize-focused ()
;;;###autoload (autoload 'childframe-wm-minimize-focused "childframe-wm" t)
;; Interactive: minimize the focused window of the default controller.
;;
;; Function: childframe-wm-restore-window ()
;;;###autoload (autoload 'childframe-wm-restore-window "childframe-wm" t)
;; Interactive: pick a minimized window of the default controller and show it
;; again.  Signals a `user-error' when none is minimized.
;;
;; Variable: childframe-wm-mode-map
;; Key map of `childframe-wm-mode', with the prefix `C-c w'.
;;
;; Function: childframe-wm-mode (&optional arg)
;;;###autoload (autoload 'childframe-wm-mode "childframe-wm" nil t)
;; Global minor mode that installs `childframe-wm-mode-map'.  Its prefix `C-c w'
;; carries `f' open a file, `b' open a buffer, `n' the next window, `c' close the
;; focused one, `m' minimize it and `r' restore a minimized window.
;;
;; Variable: childframe-wm-title-style
;; Which title-bar layout to draw: `auto' (default) derives it from the window
;; system, `ns' puts round controls on the left with a centred title, `w32' puts
;; caption buttons on the right with a left-aligned title.  Nil draws no title
;; bar.  A window without a title bar cannot be dragged.
;;
;; Error: childframe-wm-error
;; Signal data for an invalid controller operation: unknown window id, invalid
;; close or dismiss policy, a buffer that is not live, or a presenter that
;; refuses to run.
;;
;; Loading this package does not create a frame, a timer or a controller.  A
;; child frame needs a graphical display or Emacs 31's `tty-child-frames'; the
;; `frames' presenter signals `childframe-wm-error' where neither exists, and
;; the `null' presenter always works.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-title)
(require 'childframe-wm-surface)
(require 'childframe-wm-present)

;;;; Controller

(cl-defstruct (cfw--controller (:constructor cfw--controller-create))
  name workspaces active presenter windows stack history)

(cl-defun childframe-wm-create (&key name (workspaces '(main)) (presenter 'frames))
  "Create a controller for floating windows."
  (let ((spaces workspaces))
    (unless (and (listp spaces) spaces (cl-every #'symbolp spaces)
                 (= (length spaces) (length (delete-dups (copy-sequence spaces)))))
      (signal 'childframe-wm-error (list "workspaces must be a nonempty list of unique symbols" spaces)))
    (cfw--controller-create
     :name (or name "*childframe-wm*")
     :workspaces spaces
     :active (car spaces)
     :presenter (cfw-present-resolve presenter)
     :windows (make-hash-table :test #'eq)
     :stack nil
     :history nil)))

(defun childframe-wm-windows (controller)
  "Return detached public state for every window, newest first."
  (delq nil
        (mapcar (lambda (id)
                  (cfw--public-window (gethash id (cfw--controller-windows controller))))
                (cfw--controller-stack controller))))

(defun childframe-wm-state (controller)
  "Return a detached description of CONTROLLER."
  (list :name (cfw--controller-name controller)
        :workspaces (copy-sequence (cfw--controller-workspaces controller))
        :active (cfw--controller-active controller)
        :stack (copy-sequence (cfw--controller-stack controller))
        :focused (cfw--focused controller)))

;;;; Windows

(cl-defun childframe-wm-open (controller &key title buffer intent close dismiss dedicated workspace)
  "Open BUFFER as a floating window and return its id."
  (let* ((id (cfw--fresh-id controller))
         (window (cfw--make-window id
                                   (cfw--controller-workspaces controller)
                                   (cfw--controller-active controller)
                                   :title title :buffer buffer :intent intent
                                   :close close :dismiss dismiss :dedicated dedicated
                                   :workspace workspace)))
    (puthash id window (cfw--controller-windows controller))
    (setf (cfw--controller-stack controller)
          (cons id (cfw--controller-stack controller)))
    (setf (cfw--controller-history controller)
          (cons id (cfw--controller-history controller)))
    (setf (cfw--controller-active controller) (cfw--window-workspace window))
    (condition-case err
        (setf (cfw--window-frame window)
              (cfw-present-open (cfw--controller-presenter controller)
                                window controller))
      (error
       (remhash id (cfw--controller-windows controller))
       (setf (cfw--controller-stack controller)
             (delq id (cfw--controller-stack controller)))
       (setf (cfw--controller-history controller)
             (delq id (cfw--controller-history controller)))
       (signal (car err) (cdr err))))
    id))

(defun childframe-wm-window (controller id)
  "Return detached public state for window ID, or nil."
  (let ((window (cfw--window-record controller id)))
    (and window (cfw--public-window window))))

(defun cfw--window-record (controller id)
  "Return CONTROLLER's internal record for ID, or nil."
  (gethash id (cfw--controller-windows controller)))

(defun childframe-wm-close (controller id)
  "Close window ID in CONTROLLER.  Return non-nil when it existed."
  (let ((window (gethash id (cfw--controller-windows controller))))
    (when window
      (let ((presenter (cfw--controller-presenter controller))
            (frame (cfw--window-frame window)))
        (remhash id (cfw--controller-windows controller))
        (setf (cfw--controller-stack controller)
              (delq id (cfw--controller-stack controller)))
        (setf (cfw--controller-history controller)
              (delq id (cfw--controller-history controller)))
        (when frame (cfw-present-close presenter frame))
        (cfw--release-content window)
        (cfw--restore-focus controller)
        t))))

(defun childframe-wm-minimize (controller id)
  "Hide window ID in CONTROLLER and move the focus to the next live window.
Return non-nil when ID existed."
  (let ((window (cfw--window-record controller id)))
    (when window
      (unless (eq (cfw--window-state window) 'minimized)
        (setf (cfw--window-state window) 'minimized)
        (let ((frame (cfw--window-frame window)))
          (when frame
            (cfw-present-hide (cfw--controller-presenter controller) frame))))
      ;; A minimized window keeps its record and its place in the stack: only
      ;; closing removes it, so it can always be restored.
      (when (eq id (cfw--next-live-window controller))
        (let ((next (cfw--next-live-window controller)))
          (when next (childframe-wm-focus controller next))))
      id)))

(defun childframe-wm-restore (controller id)
  "Show a minimized window ID again and focus it.  Return non-nil when it existed."
  (let ((window (cfw--window-record controller id)))
    (when window
      (let ((was-minimized (eq (cfw--window-state window) 'minimized))
            (frame (cfw--window-frame window)))
        (setf (cfw--window-state window) 'normal)
        (when (and was-minimized frame)
          (cfw-present-show (cfw--controller-presenter controller) frame)))
      (childframe-wm-focus controller id)
      id)))

(defun cfw--focused (controller)
  "Return the newest window of CONTROLLER that is not minimized, or nil."
  (cfw--next-live-window controller))

(defun cfw--next-live-window (controller)
  "Return the newest window of CONTROLLER that is not minimized, or nil."
  (cl-find-if (lambda (id)
                (let ((window (gethash id (cfw--controller-windows controller))))
                  (and window (not (eq (cfw--window-state window) 'minimized)))))
              (cfw--controller-stack controller)))

(defun childframe-wm-focus (controller id)
  "Raise and select window ID in CONTROLLER."
  (let ((window (cfw--window-record controller id)))
    (unless window
      (signal 'childframe-wm-error (list "unknown window" id)))
    ;; Focusing a hidden window means bring it back; the user asked for it.
    (when (eq (cfw--window-state window) 'minimized)
      (setf (cfw--window-state window) 'normal)
      (let ((frame (cfw--window-frame window)))
        (when frame
          (cfw-present-show (cfw--controller-presenter controller) frame))))
    (setf (cfw--controller-stack controller)
          (cons id (delq id (cfw--controller-stack controller))))
    (setf (cfw--controller-history controller)
          (cons id (delq id (cfw--controller-history controller))))
    (setf (cfw--controller-active controller) (cfw--window-workspace window))
    (let ((frame (cfw--window-frame window)))
      (when frame
        (cfw-present-raise (cfw--controller-presenter controller) frame)))
    id))

;;;; Internals

(defun cfw--fresh-id (controller)
  "Return an unused window id for CONTROLLER."
  (let ((n 0) id)
    (while (progn (setq n (1+ n)
                        id (intern (format "w%d" n)))
                  (gethash id (cfw--controller-windows controller))))
    id))

(defun cfw--release-content (window)
  "Apply WINDOW's close policy to its content."
  (let ((buffer (plist-get (cfw--window-host window) :buffer)))
    (pcase (cfw--window-close window)
      ('kill (when (buffer-live-p buffer) (kill-buffer buffer)))
      (_ nil))))

(defun cfw--restore-focus (controller)
  "Focus the newest live window in CONTROLLER, if any."
  (let ((next (cl-find-if
               (lambda (id)
                 (let ((window (gethash id (cfw--controller-windows controller))))
                   (and window (not (eq (cfw--window-state window) 'minimized)))))
               (cfw--controller-history controller))))
    (when next (childframe-wm-focus controller next))))

;;;; Interactive entry

(defvar childframe-wm-default-controller nil
  "The controller the interactive commands use.
Nil means they create one on first use, with a single `main' workspace and the
`frames' presenter.")

(defconst childframe-wm--cascade-step 24
  "Offset in pixels between two windows opened by the interactive commands.")

(defun childframe-wm-controller ()
  "Return the default controller, creating it on first use."
  (or childframe-wm-default-controller
      (setq childframe-wm-default-controller (childframe-wm-create))))

(defun cfw--next-rect (controller)
  "Return a cascaded rectangle for the next window of CONTROLLER."
  (let* ((count (length (cfw--controller-stack controller)))
         (offset (* childframe-wm--cascade-step (mod count 8))))
    (list 'rect (+ 40 offset) (+ 60 offset) 640 360)))

(defun childframe-wm-open-buffer (buffer)
  "Show BUFFER in a new window of the default controller and focus it."
  (interactive "bBuffer: ")
  (let* ((controller (childframe-wm-controller))
         (id (childframe-wm-open controller
                                 :buffer buffer
                                 :title (buffer-name buffer)
                                 :intent (cfw--next-rect controller))))
    (childframe-wm-focus controller id)
    id))

(defun childframe-wm-open-file (file)
  "Visit FILE and show it in a new window of the default controller."
  (interactive "fFile: ")
  (childframe-wm-open-buffer (find-file-noselect file)))

(defun childframe-wm-cycle (&optional n)
  "Focus the next window in the stack, N times."
  (interactive "p")
  (let* ((controller (childframe-wm-controller))
         (stack (cfw--controller-stack controller)))
    (when stack
      (let* ((steps (or n 1))
             (id (nth (mod steps (length stack)) stack)))
        (childframe-wm-focus controller id)
        id))))

(defun childframe-wm-minimize-focused ()
  "Minimize the focused window of the default controller."
  (interactive)
  (let* ((controller (childframe-wm-controller))
         (id (cfw--focused controller)))
    (and id (childframe-wm-minimize controller id))))

(defun childframe-wm-restore-window ()
  "Pick a minimized window of the default controller and show it again."
  (interactive)
  (let* ((controller (childframe-wm-controller))
         (minimized (cl-remove-if-not
                     (lambda (id)
                       (let ((window (cfw--window-record controller id)))
                         (and window (eq (cfw--window-state window) 'minimized))))
                     (cfw--controller-stack controller))))
    (unless minimized
      (user-error "没有最小化的浮窗"))
    (let ((id (if (cdr minimized)
                  (intern (completing-read "Restore: "
                                           (mapcar (lambda (window)
                                                     (symbol-name (cfw--window-id window)))
                                                   (mapcar (lambda (w) (cfw--window-record controller w))
                                                           minimized))))
                (car minimized))))
      (childframe-wm-restore controller id))))

(defun childframe-wm-close-focused ()
  "Close the focused window of the default controller."
  (interactive)
  (let* ((controller (childframe-wm-controller))
         (id (cfw--focused controller)))
    (and id (childframe-wm-close controller id))))

(defvar-keymap childframe-wm-command-map
  :doc "Prefix map of `childframe-wm-mode'."
  "f" #'childframe-wm-open-file
  "b" #'childframe-wm-open-buffer
  "n" #'childframe-wm-cycle
  "c" #'childframe-wm-close-focused
  "r" #'childframe-wm-restore-window
  "m" #'childframe-wm-minimize-focused)

(defvar-keymap childframe-wm-mode-map
  :doc "Key map of `childframe-wm-mode'."
  "C-c w" childframe-wm-command-map)

(defgroup childframe-wm nil
  "Floating windows in child frames."
  :group 'frames
  :prefix "childframe-wm-")

(define-minor-mode childframe-wm-mode
  "Install the floating-window key map."
  :global t
  :group 'childframe-wm
  :keymap childframe-wm-mode-map)

(provide 'childframe-wm)
;;; childframe-wm.el ends here
