;;; childframe-wm-minibuffer.el --- A centred input frame -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kinneyzhang
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: where a pane asks for input.
;;
;; Every pane attaches its `minibuffer' parameter to the parent frame's native
;; minibuffer window so ordinary echo messages (`message', ElDoc, `Wrote ...',
;; `Quit', focus status) always appear in the parent frame's bottom echo area
;; and never wake a hidden popup frame.
;;
;; When an interactive prompt (`M-x', `counsel-M-x', `swiper', `C-x b',
;; `completing-read', etc.) opens from inside a pane — and
;; `childframe-wm-input-style' is `popup' with
;; `minibuffer-follows-selected-frame' set to `t' — Emacs moves the active
;; minibuffer into a single reused, centred `minibuffer-only' child frame while
;; preserving `minibuffer-selected-window' on the originating pane.  The popup
;; is created genuinely invisible (`visibility . nil') and returns immediately
;; to `make-frame-invisible' when the prompt finishes or is cancelled.
;;
;; Lifecycle guarantees:
;; 1. `cfwm-input--ensure-focus' re-asserts popup focus once after
;;    `minibuffer-setup-hook' completes so asynchronous macOS AppKit window
;;    mapping and completion UI setup (`ivy', `vertico') never drop focus.
;; 2. `cfwm-input--sync-focus' (on `after-focus-change-function') only hides
;;    when `minibuffer-depth' is 0 — never mid-transition while opening.
;; 3. `cfwm-input--sync' (on `post-command-hook') hides the popup whenever
;;    `minibuffer-depth' is 0 or a real command executes outside the minibuffer.
;; 4. `cfwm-input--quit-advice' and `cfwm-input--mb-quit-advice' (around
;;    `keyboard-quit' and `minibuffer-keyboard-quit') guarantee that `C-g'
;;    always aborts an active pane prompt or dismisses any stray popup frame.

;;; Code:

(require 'cl-lib)

(declare-function cfwm--live-frame-p "childframe-wm-record" (frame))
(declare-function cfwm--top-frame "childframe-wm" (&optional frame))
(declare-function childframe-wm-palette "childframe-wm-theme" (&optional frame))

(defcustom childframe-wm-input-style 'popup
  "Where a minibuffer prompt opened from a pane appears.
`popup' (the default) shows a centred child frame while the prompt is active
and hides it immediately when the prompt finishes or is aborted.  `parent'
always uses the parent frame's bottom minibuffer."
  :type '(choice (const :tag "Centred popup frame" popup)
                 (const :tag "Parent frame minibuffer" parent))
  :group 'childframe-wm)

(defcustom childframe-wm-input-width-share 0.5
  "Fraction of the parent frame's width the input frame takes."
  :type 'number
  :group 'childframe-wm)

(defcustom childframe-wm-input-min-width 400
  "Smallest pixel width of the input frame."
  :type 'integer
  :group 'childframe-wm)

(defcustom childframe-wm-input-max-width 900
  "Largest pixel width of the input frame."
  :type 'integer
  :group 'childframe-wm)

(defcustom childframe-wm-input-lines 10
  "Rows of candidates the input frame shows below the prompt."
  :type 'integer
  :group 'childframe-wm)

(defvar cfwm-input--popup nil
  "The shared input frame, or nil when none was made yet.")

(defvar cfwm-input--parked t
  "Non-nil while the input frame is hidden.")

(defvar cfwm-input--parent nil
  "The parent frame the input frame sits over.")

(defvar cfwm-input--origin-frame nil
  "The pane frame that started the current popup prompt, to refocus on exit.")

(defvar cfwm-input--session-active nil
  "Non-nil while a minibuffer prompt started from a pane is active.")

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
  "Return (X Y WIDTH HEIGHT) for the input frame over PARENT.
The input frame is a child frame of PARENT, so X and Y are pixels relative to
PARENT's own inner origin, not screen coordinates."
  (let* ((parent-w (frame-pixel-width parent))
         (parent-h (frame-pixel-height parent))
         (width (min (max 1 (- parent-w 16))
                     (max childframe-wm-input-min-width
                          (min childframe-wm-input-max-width
                               (round (* childframe-wm-input-width-share parent-w))))))
         (line (frame-char-height parent))
         (rows (cfwm-input--candidate-rows))
         ;; prompt row + candidate rows + breathing room so the last candidate
         ;; is never clipped by the bottom border
         (height (min (max (* line 4) (- parent-h 48))
                      (+ (* line (1+ rows)) 10)))
         (x (max 0 (/ (- parent-w width) 2)))
         (y (max 0 (min (/ parent-h 3)
                        (max 16 (/ (- parent-h height) 3))))))
    (list x y width height)))

(defun cfwm-input--apply-geometry (frame parent)
  "Place and size the input child FRAME over PARENT."
  (when (and (cfwm--live-frame-p frame) (cfwm--live-frame-p parent))
    (let* ((frame-resize-pixelwise t)
           (geometry (cfwm-input--geometry parent))
           (x (nth 0 geometry))
           (y (nth 1 geometry))
           (w (nth 2 geometry))
           (h (nth 3 geometry))
           (extra-w (max 0 (- (frame-pixel-width frame) (frame-text-width frame))))
           (extra-h (max 0 (- (frame-pixel-height frame) (frame-text-height frame)))))
      (modify-frame-parameters
       frame
       (list (cons 'left x)
             (cons 'top y)
             (cons 'width (cons 'text-pixels (max 1 (- w extra-w))))
             (cons 'height (cons 'text-pixels (max 1 (- h extra-h)))))))))

(defun cfwm-input--restyle (&optional frame)
  "Paint the input frame from its parent frame's current palette."
  (let ((frame (or frame cfwm-input--popup)))
    (when (cfwm--live-frame-p frame)
      (let* ((frame-resize-pixelwise t)
             (parent (or (frame-parent frame) cfwm-input--parent (selected-frame)))
             (palette (childframe-wm-palette parent))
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
  "Return the shared input frame over PARENT, creating it invisible on first use.
The frame is reused across prompts so opening a prompt never stalls the window
server, and any orphan input frame from a previous load is removed."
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
                                ;; Fringe provides crisp horizontal padding that
                                ;; ivy/swiper/vertico cannot reset via margins.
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
  "Return the minibuffer window a pane over PARENT should attach to.
Panes attach to PARENT's native minibuffer window so echo-area messages always
display in PARENT's bottom echo area and never wake a hidden popup frame.
Active prompts opened from a pane move into `cfwm-input--popup' on demand."
  (and (cfwm--live-frame-p parent)
       (minibuffer-window parent)))

(defun cfwm-input--hide ()
  "Truly hide the input popup frame."
  (setq cfwm-input--parked t)
  (when (and (cfwm--live-frame-p cfwm-input--popup)
             (frame-visible-p cfwm-input--popup))
    (make-frame-invisible cfwm-input--popup)))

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
      (when (window-live-p mbw)
        (select-window mbw)))))

(defun cfwm-input--reveal (&rest _)
  "Show the centred input frame when a prompt opens from a pane.
Prompts opened from the parent frame stay in the parent frame's own minibuffer."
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
            ;; Re-assert focus once after completion setup hooks (e.g. ivy /
            ;; swiper) and macOS async window mapping settle.
            (run-at-time 0 nil #'cfwm-input--focus-popup)))))))

(defun cfwm-input--conceal (&rest _)
  "Hide the input frame once its outermost prompt finishes or is cancelled."
  (if (<= (minibuffer-depth) 1)
      (let ((origin cfwm-input--origin-frame))
        (setq cfwm-input--session-active nil
              cfwm-input--origin-frame nil)
        (cfwm-input--hide)
        (when (and (cfwm--live-frame-p origin)
                   (frame-visible-p origin))
          (select-frame-set-input-focus origin)))
    (when cfwm-input--session-active
      (run-at-time 0 nil #'cfwm-input--focus-popup))))

(defun cfwm-input--sync-focus (&rest _)
  "Hide the popup on focus change only when no minibuffer prompt is active.
Never hides mid-prompt, because macOS AppKit emits asynchronous sibling focus
events while mapping the popup itself."
  (when (<= (minibuffer-depth) 0)
    (when (or cfwm-input--session-active
              (and (cfwm--live-frame-p cfwm-input--popup)
                   (frame-visible-p cfwm-input--popup)))
      (setq cfwm-input--session-active nil
            cfwm-input--origin-frame nil)
      (cfwm-input--hide))))

(defun cfwm-input--sync (&rest _)
  "Enforce clean popup visibility after every command.
If no minibuffer is active, hide any visible popup.  If a real command ran
outside the minibuffer (e.g. clicking onto a pane while a prompt is open), hide
the popup so no blank box lingers while keeping `C-g' able to abort the prompt;
if focus later returns to that active minibuffer, reveal the popup again."
  (cond
   ((<= (minibuffer-depth) 0)
    (when (or cfwm-input--session-active
              (and (cfwm--live-frame-p cfwm-input--popup)
                   (frame-visible-p cfwm-input--popup)))
      (setq cfwm-input--session-active nil
            cfwm-input--origin-frame nil)
      (cfwm-input--hide)))
   ((and cfwm-input--session-active
         (minibufferp)
         (cfwm--live-frame-p cfwm-input--popup)
         (not (frame-visible-p cfwm-input--popup)))
    (cfwm-input--focus-popup))
   ((and cfwm-input--session-active
         (not (minibufferp))
         (not (eq (selected-frame) cfwm-input--popup))
         (cfwm--live-frame-p cfwm-input--popup)
         (frame-visible-p cfwm-input--popup))
    (cfwm-input--hide))))

(defun cfwm-input--abort-active ()
  "Abort the innermost active minibuffer cleanly, even from another frame."
  (let ((mbw (active-minibuffer-window)))
    (if (window-live-p mbw)
        (progn
          (unless (eq (selected-window) mbw)
            (select-window mbw))
          (abort-recursive-edit))
      (setq cfwm-input--session-active nil
            cfwm-input--origin-frame nil)
      (cfwm-input--hide)
      nil)))

(defun cfwm-input--quit-advice (orig &rest args)
  "Make `C-g' reliably abort an active pane minibuffer or dismiss a stale popup.
When focus drifted out of the popup onto a pane or parent frame, ordinary
`keyboard-quit' would not close the recursive minibuffer; aborting it here
matches standard single-frame Emacs expectations."
  (cond
   ((and (> (minibuffer-depth) 0)
         (or cfwm-input--session-active
             (and (cfwm--live-frame-p cfwm-input--popup)
                  (frame-visible-p cfwm-input--popup))))
    (cfwm-input--abort-active))
   ((and (<= (minibuffer-depth) 0)
         (cfwm--live-frame-p cfwm-input--popup)
         (frame-visible-p cfwm-input--popup))
    (setq cfwm-input--session-active nil
          cfwm-input--origin-frame nil)
    (cfwm-input--hide)
    (apply orig args))
   (t
    (apply orig args))))

(defun cfwm-input--mb-quit-advice (orig &rest args)
  "Ensure `minibuffer-keyboard-quit' (used by Ivy/Swiper/Counsel) exits cleanly."
  (cond
   ((and (<= (minibuffer-depth) 0)
         (cfwm--live-frame-p cfwm-input--popup)
         (frame-visible-p cfwm-input--popup))
    (setq cfwm-input--session-active nil
          cfwm-input--origin-frame nil)
    (cfwm-input--hide))
   ((and (> (minibuffer-depth) 0)
         cfwm-input--session-active
         (not (minibuffer-window-active-p (selected-window))))
    (cfwm-input--abort-active))
   (t
    (apply orig args))))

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
  (setq cfwm-input--session-active nil
        cfwm-input--origin-frame nil)
  (cfwm-input--hide))

(defun cfwm-input--close ()
  "Delete the shared input frame when idle."
  (setq cfwm-input--session-active nil
        cfwm-input--origin-frame nil
        cfwm-input--parked t)
  (when (cfwm--live-frame-p cfwm-input--popup)
    (let ((frame cfwm-input--popup))
      (setq cfwm-input--popup nil
            cfwm-input--parent nil)
      (ignore-errors (delete-frame frame t)))))

(defun cfwm-input--cleanup ()
  "Tear down the input popup once all panes are closed and no prompt is active."
  (when (<= (minibuffer-depth) 0)
    (childframe-wm-input-disable)
    (cfwm-input--close)))

(provide 'childframe-wm-minibuffer)
;;; childframe-wm-minibuffer.el ends here
