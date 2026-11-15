;;; demo.el --- Open a set of panes to try dragging -*- lexical-binding: t; -*-

;;; Commentary:

;; A pane of this package is a child frame of the Emacs window that owns it,
;; so a demonstration is just: create the manager, open a few panes, and hand
;; the manager a layout.  Load this file and run `M-x cfwm-demo-open' on the
;; frame you want to fill; run `M-x cfwm-demo-close' to take it apart again.
;;
;;   (load "/path/to/childframe-wm/examples/demo.el")
;;   M-x cfwm-demo-open
;;
;; The panes open in the selected frame.  Drag a pane by its title to split
;; another pane, and drag the first or last column of a pane to move the split
;; between it and its neighbour.

;;; Code:

(require 'childframe-wm)

(defvar cfwm-demo--controller nil
  "The manager the demonstration panes belong to.")

(defconst cfwm-demo--texts
  '(("notes.md" . "# Cell borders

Rules drawn on the edge of a cell
cost no row of content.

- panes share one rule
- titles sit on the rule
- drag a title to split")
    ("app.log" . "09:41:14 WARN  slow query 41ms
09:41:15 INFO  pane 2 moved
09:41:16 ERROR attach failed
09:41:17 INFO  retrying
09:41:22 INFO  attached
09:41:30 WARN  queue depth 118")
    ("todo.md" . "# Todo

- [x] draw the rule
- [x] share it between panes
- [ ] drag a title
- [ ] drag a split
- [ ] close a pane")
    ("top" . "PID   NAME          CPU%  MEM
412   ghostty       12.4  312M
977   cargo         41.0  905M
1203  rust-analyzer 18.7  1650M
1290  Emacs          4.2  620M"))
  "Sample content, one entry per pane.")

(defun cfwm-demo--buffer (title text)
  "Return a buffer named after TITLE showing TEXT."
  (let ((buffer (get-buffer-create (format " *%s*" title))))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert text)
        (goto-char (point-min))))
    buffer))

(defun cfwm-demo-close ()
  "Close the panes `cfwm-demo-open' made."
  (interactive)
  (when cfwm-demo--controller
    (dolist (pane (ignore-errors (childframe-wm-windows cfwm-demo--controller)))
      (ignore-errors
        (childframe-wm-close cfwm-demo--controller (plist-get pane :id)))))
  (setq cfwm-demo--controller nil))

;;;###autoload
(defun cfwm-demo-open ()
  "Open four panes in the selected frame to try dragging."
  (interactive)
  (cfwm-demo-close)
  (setq cfwm-demo--controller
        (childframe-wm-create :name "*cfwm-demo*" :presenter 'frames))
  (dolist (entry cfwm-demo--texts)
    (childframe-wm-open cfwm-demo--controller
                        :title (car entry)
                        :buffer (cfwm-demo--buffer (car entry) (cdr entry))))
  (childframe-wm-set-layout cfwm-demo--controller 'tree)
  (message "Drag a title onto another pane to split it"))

(provide 'cfwm-demo)
;;; demo.el ends here
