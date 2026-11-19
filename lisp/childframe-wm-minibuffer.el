;;; childframe-wm-minibuffer.el --- A centred input frame -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Internal: where a pane asks for input.
;;
;; Emacs puts a frame's minibuffer inside that frame, at its bottom.  A pane is
;; a child frame, often at the bottom right of the screen, so a prompt opened
;; from one appears somewhere the user is not looking.  This module gives every
;; pane a shared frame, centred on the screen, and hands the pane's minibuffer
;; to it.
;;
;; Two facts shape the implementation:
;;
;; A frame's `minibuffer' parameter cannot be changed after the frame exists
;; (Emacs signals "Can't change the 'minibuffer' parameter of this frame"), so
;; the handover happens in the pane's `make-frame' call.  The main frame keeps
;; its own minibuffer, which is why this only touches panes.
;;
;; The parameter takes the *window* to use, not the frame: passing a frame is
;; silently read as `t' and the popup stays empty.
;;
;; The frame is made once and reused.  Creating and destroying a child frame per
;; prompt is the same mistake that once drove the window server hard enough to
;; stall the desktop.

;;; Code:

(require 'cl-lib)

(declare-function cfwm-surface--palette "childframe-wm-surface" (&optional frame))



(declare-function cfwm--top-frame "childframe-wm" (&optional frame))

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

(defvar cfwm-input--parked nil
  "Non-nil while the input frame is moved out of sight.")

(defvar cfwm-input--parent nil
  "The frame the input frame sits over, so a second parent makes a new one.")

(defun cfwm-input--geometry (parent)
  "Return (X Y WIDTH HEIGHT) for the input frame over PARENT."
  (let* ((width (max childframe-wm-input-min-width
                     (min childframe-wm-input-max-width
                          (round (* childframe-wm-input-width-share
                                    (frame-pixel-width parent))))))
         (line (frame-char-height parent))
         (height (* line (1+ (max 1 childframe-wm-input-lines))))
         (position (frame-position parent))
         (x (+ (car position) (max 0 (/ (- (frame-pixel-width parent) width) 2))))
         ;; a third of the way down: the eye lands there first
         (y (+ (cdr position) (max 0 (/ (frame-pixel-height parent) 3)))))
    (list x y width height)))

(defun cfwm-input-frame (&optional parent)
  "Return the shared input frame over PARENT, making it on first use.
The frame is reused across prompts on purpose: a child frame created and
destroyed for every prompt is what stalls the window server."
  (let ((parent (or parent (cfwm--top-frame (selected-frame)))))
    (unless (and (cfwm--live-frame-p cfwm-input--popup)
                 (eq cfwm-input--parent parent))
      (when (cfwm--live-frame-p cfwm-input--popup)
        (ignore-errors (delete-frame cfwm-input--popup t)))
      (setq cfwm-input--popup
            (make-frame (list (cons 'parent-frame parent)
                              (cons 'cfwm-role 'input)
                              ;; a frame that exists only to hold the prompt:
                              ;; without this its root window shows whatever
                              ;; buffer the selected window happens to have, and
                              ;; the prompt sits under that buffer's text
                              (cons 'minibuffer 'only)
                              (cons 'undecorated t)
                              (cons 'skip-taskbar t)
                              (cons 'no-focus-on-map t)
                              (cons 'tab-bar-lines 0)
                              (cons 'tab-line-lines 0)
                              (cons 'mode-line-format nil)
                              (cons 'internal-border-width 3)
                              (cons 'child-frame-border-width 3)
                              (cons 'cursor-type 'box))))
      (setq cfwm-input--parent parent)
      ;; the prompt reads as a layer above the panes: the palette's bar colour
      ;; for the body and its accent for the edge, so it belongs to the same
      ;; object in a light theme and in a dark one
      (let* ((palette (cfwm-surface--palette parent))
             (body (plist-get palette :surface))
             (edge (plist-get palette :accent)))
        (set-face-attribute 'default cfwm-input--popup
                            :background body :foreground (plist-get palette :ink))
        (set-face-attribute 'internal-border cfwm-input--popup
                            :background edge :foreground edge)
        (set-face-attribute 'child-frame-border cfwm-input--popup
                            :background edge :foreground edge)
        (set-frame-parameter cfwm-input--popup 'background-color body)
        ;; the prompt has to sit inside the frame, not against its edge: a bar
        ;; of the strip colour on top and one column of margin on each side is
        ;; what makes the popup read as a layer rather than a cropped buffer
        (set-face-attribute 'header-line cfwm-input--popup
                            :background (plist-get palette :bar)
                            :foreground (plist-get palette :ink-muted))
        (let ((root (frame-root-window cfwm-input--popup)))
          (set-window-parameter root 'header-line-format " ")
          (set-window-margins root 1 1)
          (set-window-fringes root 0 0)))
      (let ((geometry (cfwm-input--geometry parent)))
        (set-frame-position cfwm-input--popup (nth 0 geometry) (nth 1 geometry))
        (set-frame-size cfwm-input--popup (nth 2 geometry) (nth 3 geometry) t))
      ;; parked until a prompt asks for it
      (set-frame-position cfwm-input--popup 0 -4000)
      (setq cfwm-input--parked t))
    cfwm-input--popup))

(defun cfwm-input-window (parent)
  "Return the minibuffer window a pane over PARENT should use, or nil.
The frame parameter takes a window; a frame there is read as `t' and the prompt
stays inside the pane instead."
  (let ((frame (cfwm-input-frame parent)))
    (and (cfwm--live-frame-p frame) (minibuffer-window frame))))

(defun cfwm-input--reveal (&rest _)
  "Bring the input frame up while a prompt is open."
  (when (cfwm--live-frame-p cfwm-input--popup)
    (when cfwm-input--parked
      (let ((geometry (cfwm-input--geometry cfwm-input--parent)))
        (set-frame-position cfwm-input--popup (nth 0 geometry) (nth 1 geometry))
        (setq cfwm-input--parked nil)))
    (raise-frame cfwm-input--popup)))

(defun cfwm-input--conceal (&rest _)
  "Move the input frame out of sight once the prompt closes.
Lowering is not enough: a child frame that sits under the panes still shows its
bottom edge between them, which reads as a stray coloured line.  It stays alive
so the next prompt does not pay for a new window."
  (when (cfwm--live-frame-p cfwm-input--popup)
    (unless cfwm-input--parked
      (set-frame-position cfwm-input--popup 0 -4000)
      (setq cfwm-input--parked t))))

(defun childframe-wm-input-enable ()
  "Keep the input frame above the panes while a prompt is open."
  (interactive)
  (add-hook 'minibuffer-setup-hook #'cfwm-input--reveal)
  (add-hook 'minibuffer-exit-hook #'cfwm-input--conceal))

(defun childframe-wm-input-disable ()
  "Stop raising the input frame for prompts."
  (interactive)
  (remove-hook 'minibuffer-setup-hook #'cfwm-input--reveal)
  (remove-hook 'minibuffer-exit-hook #'cfwm-input--conceal))

(defun cfwm-input--close ()
  "Delete the shared input frame."
  (when (cfwm--live-frame-p cfwm-input--popup)
    (let ((frame cfwm-input--popup))
      (setq cfwm-input--popup nil
            cfwm-input--parent nil)
      (ignore-errors (delete-frame frame t)))))

(provide 'childframe-wm-minibuffer)
;;; childframe-wm-minibuffer.el ends here
