;;; childframe-wm-minibuffer.el --- Centred minibuffer popup frame -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: manages a single reused, centred `minibuffer-only' child frame for
;; interactive prompts invoked from panes.  Ordinary echo messages remain on the
;; parent frame; active prompts move into the popup on demand when
;; `childframe-wm-input-style' is `popup' and `minibuffer-follows-selected-frame'
;; is t.

;;; Code:

(require 'cl-lib)
(require 'childframe-wm-record)
(require 'childframe-wm-theme)

(defcustom childframe-wm-input-style 'popup
  "Where a minibuffer prompt opened from a pane appears: `popup' or `parent'."
  :type '(choice (const :tag "Centred popup frame" popup)
                 (const :tag "Parent frame minibuffer" parent))
  :group 'childframe-wm)

(defcustom childframe-wm-input-width-share 0.5
  "Fraction of the parent frame's width the input popup takes."
  :type 'number
  :group 'childframe-wm)

(defcustom childframe-wm-input-min-width 400
  "Smallest pixel width of the input popup frame."
  :type 'integer
  :group 'childframe-wm)

(defcustom childframe-wm-input-max-width 900
  "Largest pixel width of the input popup frame."
  :type 'integer
  :group 'childframe-wm)

(defcustom childframe-wm-input-lines 10
  "Minimum candidate rows shown below the prompt in the input popup."
  :type 'integer
  :group 'childframe-wm)

(defvar cfwm-input--popup nil
  "Reused input popup frame, or nil.")

(defvar cfwm-input--parked t
  "Non-nil while the input popup is hidden.")

(defvar cfwm-input--parent nil
  "Parent frame the input popup sits over.")

(defvar cfwm-input--origin-frame nil
  "Pane frame that started the current popup prompt, refocused on exit.")

(defvar cfwm-input--session-active nil
  "Non-nil while a minibuffer prompt started from a pane is active.")

(defun cfwm-input--popup-visible-p ()
  "Return non-nil when `cfwm-input--popup' is live and visible."
  (and (cfwm--live-frame-p cfwm-input--popup)
       (frame-visible-p cfwm-input--popup)))

(defun cfwm-input--hide ()
  "Hide the input popup frame."
  (setq cfwm-input--parked t)
  (when (cfwm-input--popup-visible-p)
    (make-frame-invisible cfwm-input--popup)))

(defun cfwm-input--reset-session ()
  "Clear active popup session tracking and hide the popup frame."
  (setq cfwm-input--session-active nil
        cfwm-input--origin-frame nil)
  (cfwm-input--hide))

(defun cfwm-input--candidate-rows ()
  "Return how many candidate rows the input frame should accommodate."
  (max 1
       childframe-wm-input-lines
       (if (and (bound-and-true-p ivy-mode)
                (boundp 'ivy-height)
                (integerp ivy-height))
           ivy-height
         0)))

(defun cfwm-input--geometry (parent)
  "Return inner pixel rectangle (X Y W H) for the input popup over PARENT."
  (let* ((parent-w (frame-pixel-width parent))
         (parent-h (frame-pixel-height parent))
         (width (min (max 1 (- parent-w 16))
                     (max childframe-wm-input-min-width
                          (min childframe-wm-input-max-width
                               (round (* childframe-wm-input-width-share parent-w))))))
         (line (frame-char-height parent))
         (rows (cfwm-input--candidate-rows))
         (height (min (max (* line 4) (- parent-h 48))
                      (+ (* line (1+ rows)) 10)))
         (x (max 0 (/ (- parent-w width) 2)))
         (y (max 0 (min (/ parent-h 3)
                        (max 16 (/ (- parent-h height) 3))))))
    (list x y width height)))

(defun cfwm-input--apply-geometry (frame parent)
  "Place and size the input popup FRAME over PARENT."
  (when (and (cfwm--live-frame-p frame) (cfwm--live-frame-p parent))
    (cfwm--apply-frame-rect frame (cfwm-input--geometry parent))))

(defun cfwm-input--restyle (&optional frame)
  "Paint the input popup FRAME from its parent frame's current palette."
  (let ((frame (or frame cfwm-input--popup)))
    (when (cfwm--live-frame-p frame)
      (let* ((frame-resize-pixelwise t)
             (parent (or (frame-parent frame) cfwm-input--parent (selected-frame)))
             (palette (cfwm-theme-cached-palette parent))
             (body (plist-get palette :surface))
             (ink (plist-get palette :ink))
             (edge (plist-get palette :accent))
             (family (face-attribute 'default :family parent t))
             (height (face-attribute 'default :height parent t)))
        (set-face-attribute 'default frame
                            :family (if (stringp family) family 'unspecified)
                            :height (if (integerp height) height 'unspecified)
                            :background body
                            :foreground ink)
        (set-face-attribute 'fringe frame :background body :foreground body)
        (set-face-attribute 'internal-border frame :background edge :foreground edge)
        (set-face-attribute 'child-frame-border frame :background edge :foreground edge)
        (set-frame-parameter frame 'background-color body)))))

(defun cfwm-input-frame (&optional parent)
  "Return the shared input popup over PARENT, creating it invisible on first use."
  (let ((parent (or parent (cfwm--top-frame (selected-frame)))))
    (unless (and (cfwm--live-frame-p cfwm-input--popup)
                 (eq cfwm-input--parent parent))
      (dolist (other (frame-list))
        (when (and (eq (frame-parameter other 'cfwm-role) 'input)
                   (not (eq other cfwm-input--popup)))
          (ignore-errors (delete-frame other t))))
      (when (cfwm--live-frame-p cfwm-input--popup)
        (ignore-errors (delete-frame cfwm-input--popup t)))
      (let ((frame-resize-pixelwise t))
        (setq cfwm-input--popup
              (make-frame (list (cons 'parent-frame parent)
                                (cons 'cfwm-role 'input)
                                (cons 'minibuffer 'only)
                                (cons 'undecorated t)
                                (cons 'visibility nil)
                                (cons 'skip-taskbar t)
                                (cons 'no-other-frame t)
                                (cons 'no-focus-on-map nil)
                                (cons 'tab-bar-lines 0)
                                (cons 'tab-line-lines 0)
                                (cons 'menu-bar-lines 0)
                                (cons 'tool-bar-lines 0)
                                (cons 'vertical-scroll-bars nil)
                                (cons 'horizontal-scroll-bars nil)
                                (cons 'drag-with-header-line nil)
                                (cons 'drag-with-tab-line nil)
                                (cons 'drag-internal-border nil)
                                (cons 'keep-ratio nil)
                                (cons 'left-fringe 10)
                                (cons 'right-fringe 10)
                                (cons 'mode-line-format nil)
                                (cons 'internal-border-width 2)
                                (cons 'child-frame-border-width 2)
                                (cons 'cursor-type 'box)))))
      (setq cfwm-input--parent parent
            cfwm-input--parked t)
      (cfwm-input--restyle cfwm-input--popup)
      (cfwm-input--apply-geometry cfwm-input--popup parent))
    cfwm-input--popup))

(defun cfwm-input-window (parent)
  "Return the minibuffer window a pane over PARENT should attach to."
  (and (cfwm--live-frame-p parent) (minibuffer-window parent)))

(defun cfwm-input--popup-supported-p ()
  "Return non-nil when the centred popup minibuffer can be used."
  (and (eq childframe-wm-input-style 'popup)
       (eq (default-toplevel-value 'minibuffer-follows-selected-frame) t)))

(defun cfwm-input--focus-popup ()
  "Raise and focus `cfwm-input--popup' and select its minibuffer window."
  (when (and (> (minibuffer-depth) 0)
             cfwm-input--session-active
             (cfwm--live-frame-p cfwm-input--popup))
    (unless (frame-visible-p cfwm-input--popup)
      (make-frame-visible cfwm-input--popup))
    (setq cfwm-input--parked nil)
    (raise-frame cfwm-input--popup)
    (select-frame-set-input-focus cfwm-input--popup)
    (let ((mbw (minibuffer-window cfwm-input--popup)))
      (when (window-live-p mbw) (select-window mbw)))))

(defun cfwm-input--reveal (&rest _)
  "Show the centred input popup when a prompt opens from a pane."
  (when (cfwm-input--popup-supported-p)
    (let* ((msw (minibuffer-selected-window))
           (src-frame (and (window-live-p msw) (window-frame msw)))
           (from-pane (and (cfwm--live-frame-p src-frame)
                           (frame-parameter src-frame 'cfwm-window-id)))
           (nested (and cfwm-input--session-active
                        (cfwm--live-frame-p cfwm-input--popup))))
      (when (or from-pane nested)
        (let* ((parent (cond
                        (from-pane (cfwm--top-frame src-frame))
                        ((cfwm--live-frame-p cfwm-input--parent) cfwm-input--parent)
                        (t (cfwm--top-frame (selected-frame)))))
               (popup (cfwm-input-frame parent)))
          (when (cfwm--live-frame-p popup)
            (when (and from-pane (<= (minibuffer-depth) 1))
              (setq cfwm-input--origin-frame src-frame))
            (setq cfwm-input--session-active t
                  cfwm-input--parked nil)
            (cfwm-input--apply-geometry popup parent)
            (cfwm-input--focus-popup)
            (run-at-time 0 nil #'cfwm-input--focus-popup)))))))

(defun cfwm-input--conceal (&rest _)
  "Hide the input popup once its outermost prompt finishes or aborts."
  (if (<= (minibuffer-depth) 1)
      (let ((origin cfwm-input--origin-frame))
        (cfwm-input--reset-session)
        (when (and (cfwm--live-frame-p origin) (frame-visible-p origin))
          (select-frame-set-input-focus origin)))
    (when cfwm-input--session-active
      (run-at-time 0 nil #'cfwm-input--focus-popup))))

(defun cfwm-input--sync-focus (&rest _)
  "Hide the popup on focus change when no minibuffer prompt is active."
  (when (and (<= (minibuffer-depth) 0)
             (or cfwm-input--session-active (cfwm-input--popup-visible-p)))
    (cfwm-input--reset-session)))

(defun cfwm-input--sync (&rest _)
  "Keep popup visibility consistent after every command."
  (cond
   ((<= (minibuffer-depth) 0)
    (when (or cfwm-input--session-active (cfwm-input--popup-visible-p))
      (cfwm-input--reset-session)))
   ((and cfwm-input--session-active
         (minibufferp)
         (cfwm--live-frame-p cfwm-input--popup)
         (not (frame-visible-p cfwm-input--popup)))
    (cfwm-input--focus-popup))
   ((and cfwm-input--session-active
         (not (minibufferp))
         (not (eq (selected-frame) cfwm-input--popup))
         (cfwm-input--popup-visible-p))
    (cfwm-input--hide))))

(defun cfwm-input--abort-active ()
  "Abort the innermost active minibuffer, even when focus drifted elsewhere."
  (let ((mbw (active-minibuffer-window)))
    (if (window-live-p mbw)
        (progn
          (unless (eq (selected-window) mbw) (select-window mbw))
          (abort-recursive-edit))
      (cfwm-input--reset-session)
      nil)))

(defun cfwm-input--quit-advice (orig &rest args)
  "Make `C-g' abort an active pane minibuffer or dismiss any stale popup."
  (cond
   ((and (> (minibuffer-depth) 0)
         (or cfwm-input--session-active (cfwm-input--popup-visible-p)))
    (cfwm-input--abort-active))
   ((and (<= (minibuffer-depth) 0) (cfwm-input--popup-visible-p))
    (cfwm-input--reset-session)
    (apply orig args))
   (t (apply orig args))))

(defun cfwm-input--mb-quit-advice (orig &rest args)
  "Ensure `minibuffer-keyboard-quit' exits a pane popup cleanly."
  (cond
   ((and (<= (minibuffer-depth) 0) (cfwm-input--popup-visible-p))
    (cfwm-input--reset-session))
   ((and (> (minibuffer-depth) 0)
         cfwm-input--session-active
         (not (minibuffer-window-active-p (selected-window))))
    (cfwm-input--abort-active))
   (t (apply orig args))))

(defun childframe-wm-input-enable ()
  "Enable the centred input popup lifecycle for pane minibuffer prompts."
  (interactive)
  (add-hook 'minibuffer-setup-hook #'cfwm-input--reveal -50)
  (add-hook 'minibuffer-exit-hook #'cfwm-input--conceal 90)
  (add-hook 'post-command-hook #'cfwm-input--sync)
  (add-function :after after-focus-change-function #'cfwm-input--sync-focus)
  (advice-add 'keyboard-quit :around #'cfwm-input--quit-advice)
  (advice-add 'minibuffer-keyboard-quit :around #'cfwm-input--mb-quit-advice))

(defun childframe-wm-input-disable ()
  "Disable the centred input popup lifecycle and hide any open popup."
  (interactive)
  (remove-hook 'minibuffer-setup-hook #'cfwm-input--reveal)
  (remove-hook 'minibuffer-exit-hook #'cfwm-input--conceal)
  (remove-hook 'post-command-hook #'cfwm-input--sync)
  (remove-function after-focus-change-function #'cfwm-input--sync-focus)
  (advice-remove 'keyboard-quit #'cfwm-input--quit-advice)
  (advice-remove 'minibuffer-keyboard-quit #'cfwm-input--mb-quit-advice)
  (cfwm-input--reset-session))

(defun cfwm-input--close ()
  "Delete the shared input popup frame when idle."
  (cfwm-input--reset-session)
  (when (cfwm--live-frame-p cfwm-input--popup)
    (let ((frame cfwm-input--popup))
      (setq cfwm-input--popup nil
            cfwm-input--parent nil)
      (ignore-errors (delete-frame frame t)))))

(defun cfwm-input--cleanup ()
  "Tear down the input popup once all panes close and no prompt is active."
  (when (<= (minibuffer-depth) 0)
    (childframe-wm-input-disable)
    (cfwm-input--close)))

(provide 'childframe-wm-minibuffer)
;;; childframe-wm-minibuffer.el ends here
