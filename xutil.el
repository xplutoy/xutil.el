;;; xutil.el --- emacs utility functions  -*- lexical-binding: t; -*-

;; Author: yangxue <yangxue.cs@foxmail.com>
;; Version: 1.0.0

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:
;; The **xutil** Emacs package provides a collection of helper functions
;; and commands.

;;; Code:

;;; Group

(eval-when-compile
  (require 'subr-x))

(require 'cl-lib)
(require 'seq)

(declare-function hi-lock--regexps-at-point "hi-lock" ())
(declare-function browse-url-default-browser "browse-url" (url))
(declare-function org-narrow-to-block "org" ())
(declare-function org-narrow-to-subtree "org" ())

(defgroup xutil nil
  "xutil settings and configuration."
  :group 'convenience
  :prefix "xutil-")

;;; Customizations

(defcustom xutil-replace-ignore-narrowing nil
  "When non-nil, ignore any narrowing restrictions during replacements.
In other words, perform the substitution in the scope it would have
applied to if narrowing was not in effect. This allows users to execute
replacements across the entire file even if they are currently narrowed
to a specific block of code."
  :type 'boolean
  :group 'xutil)

(defcustom xutil-hl-todo-keywords
  '(("TODO"   . font-lock-warning-face)
    ("FIXME"  . font-lock-warning-face)
    ("BUG"    . font-lock-warning-face)
    ("DONE"   . font-lock-doc-face)
    ("HACK"   . font-lock-doc-face)
    ("NOTE"   . font-lock-doc-face))
  "Alist of keywords to highlight and their corresponding colors or faces.
Each element is a cons cell: (KEYWORD . COLOR-OR-FACE).
- KEYWORD is a string representing the tag (e.g., \"TODO\").
- COLOR-OR-FACE is either a string specifying a hex color (e.g., \"#FF0000\")
or a symbol representing an existing face (e.g., \\='font-lock-warning-face)."
  :type '(alist :key-type string
                :value-type
                (choice (color :tag "Hex Color (e.g., ##FF0000)")
                        (face :tag "Face Name (e.g., font-lock-doc-face)")))
  :group 'xutil)

(defcustom xutil-move-region-skip-invisible t
  "Non-nil means moving the region will skip invisible lines."
  :type 'boolean
  :group 'xutil)

;;; Search and replace (string)

(defun xutil--symbol-at-point-regexp ()
  "Return a regexp that matches the symbol at point."
  (when-let* ((symbol (thing-at-point 'symbol t)))
    (when symbol
      (concat "\\_<" (regexp-quote symbol) "\\_>"))))

;;;###autoload
(defun xutil-replace-regexp (from-regexp &optional to-string)
  "Replace occurrences of FROM-REGEXP with TO-STRING.
When TO-STRING is not specified, the user is prompted for input.
This function confirms each replacement."
  (when buffer-read-only
    (error "The buffer '%s' is read-only" (buffer-name)))
  (unless to-string
    (setq to-string (read-string (format "Replace '%s' with: " from-regexp))))
  (let* ((buf (current-buffer))
         (window (selected-window))
         (buffer-in-current-window (eq buf (window-buffer window)))
         (orig-window-start (when buffer-in-current-window
                              (window-start window)))
         (scroll-conservatively 10)
         (search-invisible t))
    (save-excursion
      (save-restriction
        (when xutil-replace-ignore-narrowing
          (widen))
        (let ((undo-handle (prepare-change-group))
              ;; Don't truncate any undo data in the middle of this, otherwise
              ;; Emacs might truncate part of the resulting undo step.
              (undo-outer-limit nil)
              (undo-limit most-positive-fixnum)
              (undo-strong-limit most-positive-fixnum)
              (start (point)))
          (unwind-protect
              (progn
                (activate-change-group undo-handle)
                ;; Replace from the current position
                (query-replace-regexp from-regexp to-string nil start (point-max))
                ;; Replace from the beginning
                (when (> start (point-min))
                  (query-replace-regexp
                   from-regexp to-string nil (point-min) (1- start))))
            (accept-change-group undo-handle)
            (undo-amalgamate-change-group undo-handle)
            ;; Sound restoration check: Is the window alive and still holding our
            ;; buffer?
            (when (and orig-window-start
                       (window-live-p window)
                       (eq (window-buffer window) buf))
              (set-window-start window orig-window-start t))))))))

;;;###autoload
(defun xutil-replace-symbol-at-point (&optional to-string fixed-case)
  "Replace occurrences of a symbol at point with a specified TO-STRING.
When TO-STRING is not specified, the user is prompted for input.
This function confirms each replacement.

If FIXED-CASE is non-nil (or if called with a prefix argument), `case-replace`
is bound to nil via a let block, ensuring the replacement string is
inserted exactly as typed without Emacs trying to guess the capitalization."
  (interactive (list nil current-prefix-arg))
  (when buffer-read-only
    (error "The buffer '%s' is read-only" (buffer-name)))
  (let ((region (use-region-p))
        from-string string-start string-regexp)
    (if region
        ;; Region
        (progn
          (setq from-string (buffer-substring-no-properties (region-beginning)
                                                            (region-end)))
          (setq string-start (region-beginning))
          (deactivate-mark)
          (setq string-regexp (regexp-quote from-string)))
      ;; Not a region. Use the symbol at point.
      (setq from-string (thing-at-point 'symbol t))
      (when from-string
        (setq string-start (car (bounds-of-thing-at-point 'symbol)))
        (setq string-regexp (xutil--symbol-at-point-regexp))))

    (when from-string
      ;; Only apply visual highlighting if we need to prompt the user
      (unless to-string
        (let ((highlighted-regexp string-regexp))
          (unwind-protect
              (progn
                (highlight-regexp highlighted-regexp 'lazy-highlight)
                (setq to-string
                      (read-string (format "Replace '%s' with: " from-string)
                                   from-string)))
            (unhighlight-regexp highlighted-regexp))))

      ;; Replace
      (goto-char string-start)
      (let (;; This fixes issues with packages such as aggressive-indent by
            ;; temporarily preventing automatic buffer modifications during the
            ;; replacement. Without this, asynchronous changes (like
            ;; auto-indentation) can shift point and markers, causing replacements
            ;; to affect the wrong text.
            (inhibit-modification-hooks t)
            (case-replace (if fixed-case nil case-replace)))
        (xutil-replace-regexp string-regexp to-string)))))

;;; Highlight symbols

(defun xutil--get-symbol-or-region-regexp ()
  "Return the regexp of the selected region or the default symbol at point."
  (if (use-region-p)
      (regexp-quote (buffer-substring-no-properties (region-beginning)
                                                    (region-end)))
    (find-tag-default-as-symbol-regexp)))

(defun xutil--highlight-p ()
  "Return non-nil if the symbol at point is currently highlighted."
  (require 'hi-lock)
  (when (fboundp 'hi-lock--regexps-at-point)
    (when-let* ((regexp (xutil--get-symbol-or-region-regexp)))
      (member regexp (hi-lock--regexps-at-point)))))

;; Fixes an issue that occurs because xutil.el enables lexical binding at the
;; top of the file (-*- lexical-binding: t; -*-), but hi-lock-auto-select-face
;; is a dynamically scoped variable defined in hi-lock.el.
(defvar hi-lock-auto-select-face)

;;;###autoload
(defun xutil-highlight-at-point ()
  "Highlight the symbol at point in the current buffer.

This function identifies the symbol at the current point, generates the
appropriate regular expression for it, and applies highlighting using the
built-in `hi-lock' package without prompting for a face."
  (interactive)
  (require 'hi-lock)
  (when (and (fboundp 'hi-lock-read-face-name)
             (fboundp 'hi-lock-mode)
             (fboundp 'hi-lock-set-pattern))
    ;; Similar to `hi-lock-face-symbol-at-point'
    (let* ((regexp (xutil--get-symbol-or-region-regexp))
           ;; Force the automatic selection of a face
           (hi-lock-auto-select-face t)
           ;; This is necessary to force the automatic selection of a face every
           ;; single time, regardless of how the user invokes the command.
           (current-prefix-arg nil)
           (face (hi-lock-read-face-name)))
      (when regexp
        (or (facep face) (setq face 'hi-yellow))
        (unless (bound-and-true-p hi-lock-mode)
          (hi-lock-mode 1))
        (hi-lock-set-pattern
         regexp face nil nil
         (if (and case-fold-search search-upper-case)
             (isearch-no-upper-case-p regexp t)
           case-fold-search))))))

;;;###autoload
(defun xutil-unhighlight-at-point ()
  "Remove highlighting for the symbol at point."
  (interactive)
  (require 'hi-lock)
  (when (fboundp 'hi-lock-unface-buffer)
    (when-let* ((regexp (xutil--get-symbol-or-region-regexp)))
      (hi-lock-unface-buffer regexp))))

;;;###autoload
(defun xutil-toggle-highlight-at-point ()
  "Toggle highlighting for the symbol at point.

This function checks if the symbol at point is currently highlighted.
If it is, it removes the highlight; otherwise, it applies the highlight."
  (interactive)
  (if (xutil--highlight-p)
      (xutil-unhighlight-at-point)
    (xutil-highlight-at-point)))

;;; Highlight code tags

(defvar xutil--compiled-hl-todo-keywords nil
  "Internal cache of compiled font-lock keywords for highlighting TODOs.")

(defun xutil--compile-hl-todo-keywords ()
  "Translate `xutil-hl-todo-keywords' into optimized `font-lock' regexps."
  (require 'seq)
  (if (fboundp 'seq-group-by)
      (let* (;; Group the alist by the cdr (the face/color)
             ;; Result:
             ;; '((font-lock-warning-face . (("TODO" . face)
             ;;                              ("FIXME" . face))) ...)
             (grouped-by-face (seq-group-by #'cdr xutil-hl-todo-keywords))
             compiled-rules)

        (dolist (group grouped-by-face)
          (let* ((color-or-face (car group))  ; This group's face/color
                 (entries (cdr group))        ; The list of matching cons cells
                 (keywords (mapcar #'car entries)) ; Extract string keywords

                 ;; regexp-opt safely escapes and builds the fastest possible
                 ;; OR-regexp
                 (regexp (concat "\\<\\(" (regexp-opt keywords) "\\)\\>"))

                 ;; Dynamically determine the face property
                 (face-prop (if (stringp color-or-face)
                                (list 'quote (list :foreground color-or-face
                                                   :weight 'bold))
                              (list 'quote color-or-face))))

            ;; Add the optimized rule for this face group to our final list
            (push (list regexp 1 face-prop 'prepend) compiled-rules)))

        compiled-rules)
    (error "Undefined: seq-group-by")))

;;;###autoload
(define-minor-mode xutil-hl-todo-local-mode
  "Minor mode to highlight keywords like TODO, FIXME, etc.
The keywords are highlighted using font-lock rules from
the key-value pairs defined in `xutil-hl-todo-keywords'."
  :global nil
  :lighter " xutil-todo"
  :group 'xutil
  (if xutil-hl-todo-local-mode
      (progn
        ;; Compile and store the keywords so we can reliably remove them later
        (setq xutil--compiled-hl-todo-keywords
              (xutil--compile-hl-todo-keywords))
        (font-lock-add-keywords nil xutil--compiled-hl-todo-keywords t))
    ;; Remove the exact keywords we previously added
    (font-lock-remove-keywords nil xutil--compiled-hl-todo-keywords))

  ;; Refresh font-lock to apply/remove changes immediately
  (when (bound-and-true-p font-lock-mode)
    (if (fboundp 'font-lock-flush)
        (font-lock-flush)
      (font-lock-ensure))))

;;;###autoload
(define-globalized-minor-mode xutil-hl-todo-mode
  xutil-hl-todo-local-mode
  (lambda () (xutil-hl-todo-local-mode 1))
  :group 'xutil)

;;; Move region

(defun xutil-move-region (n)
  "Move the current region up or down by N lines."
  (when (use-region-p)
    (let ((start (region-beginning))
          (end (region-end)))
      (when (and (bound-and-true-p evil-local-mode)
                 (fboundp 'evil-visual-state-p)
                 (evil-visual-state-p)
                 (fboundp 'evil-exit-visual-state))
        ;; For Evil users: Exit visual state explicitly before performing the
        ;; operation. If we do not do this, Evil will automatically restore the
        ;; original point and mark after the command finishes, overriding any
        ;; cursor movement or region updates made within the function.
        (evil-exit-visual-state))

      (let ((line-text (delete-and-extract-region start end)))
        (if xutil-move-region-skip-invisible
            (forward-visible-line n)
          (forward-line n))
        (let ((start (point)))
          (insert line-text)

          (setq end (point))
          (set-mark end)

          (goto-char start)

          ;; Ensure that the region remains active after the command finishes.
          ;; In Emacs, the variable `deactivate-mark' controls whether the
          ;; region is deactivated automatically at the end of a command. By
          ;; default, it is set to t by many interactive commands, which causes
          ;; the region to be cleared after execution. Setting `deactivate-mark'
          ;; to nil prevents this automatic deactivation. This is necessary even
          ;; when `activate-mark' is called explicitly, because without setting
          ;; `deactivate-mark' to nil, the region may appear briefly and then
          ;; vanish immediately after the function returns, giving the false
          ;; impression that the selection failed.
          (setq deactivate-mark nil)
          (activate-mark))))))

;;;###autoload
(defun xutil-move-region-up (&optional count)
  "Move the current region up by COUNT lines.
If COUNT is omitted, it defaults to 1."
  (interactive "p")
  (xutil-move-region (- (or count 1))))

;;;###autoload
(defun xutil-move-region-down (&optional count)
  "Move the current region down by COUNT lines.
If COUNT is omitted, it defaults to 1."
  (interactive "p")
  (xutil-move-region (or count 1)))

;;; Alternative to `grep'

;;;###autoload
(defun xutil-grep (command-args)
  "Run Grep with user-specified COMMAND-ARGS.
The output from the command goes to the \"*grep*\" buffer.

Unlike the built-in `grep' command, which pre-fills the minibuffer prompt with
the entire base grep command, this command presents a clean, empty prompt. The
user only types the search arguments. The base grep command is prepended
automatically. This reduces visual noise and prevents accidental modification of
required grep flags.

While Grep runs asynchronously, you can use \\[next-error] (M-x next-error), or
\\<grep-mode-map>\\[compile-goto-error] in the *grep* buffer, to go to the lines
where Grep found matches. To kill the Grep job before it finishes, type
\\[kill-compilation].

Non-interactively, COMMAND-ARGS should specify the Grep command-line arguments.

For doing a recursive `grep', see the `rgrep' command. For running Grep in a
specific directory, see `lgrep'.

This command uses a special history list for its COMMAND-ARGS, so you can easily
repeat a grep command.

A prefix argument says to default the COMMAND-ARGS based on the current tag the
cursor is over, substituting it into the last Grep command in the Grep command
history (or into `grep-command' if that history list is empty)."
  (interactive
   (progn
     (require 'grep)
     (when (fboundp 'grep-compute-defaults)
       (grep-compute-defaults))
     (list (read-shell-command
            "Grep: "
            ""
            'grep-history
            (if (fboundp 'grep-default-command)
                (if current-prefix-arg
                    nil
                  (grep-default-command))
              nil)))))

  (require 'grep)
  (require 'files-x) ; null-device
  (let* ((default (if (fboundp 'grep-default-command)
                      (grep-default-command)
                    ""))
         (base-command (if current-prefix-arg
                           default
                         (if (and (boundp 'grep-command-position)
                                  grep-command-position
                                  (boundp 'grep-command)
                                  (stringp grep-command)
                                  (>= (length grep-command)
                                      grep-command-position))
                             (substring grep-command 0 grep-command-position)
                           (if (boundp 'grep-command)
                               grep-command
                             ""))))
         (grep-arguments (concat base-command " " command-args)))
    ;; If called non-interactively, also compute the defaults if we haven't
    ;; already.
    (when (and (boundp 'grep-highlight-matches)
               (eq grep-highlight-matches 'auto-detect)
               (fboundp 'grep-compute-defaults))
      (grep-compute-defaults))
    (when (fboundp 'grep--save-buffers)
      (grep--save-buffers))
    ;; Setting process-setup-function makes exit-message-function work even
    ;; when async processes aren't supported.
    (when (fboundp 'grep-mode)
      (compilation-start
       (let ((null-device (when (fboundp 'null-device)
                            (null-device))))
         (if (and (bound-and-true-p grep-use-null-device)
                  null-device)
             (concat grep-arguments " " null-device)
           grep-arguments))
       #'grep-mode))))

;;; Personal utilities

;;;###autoload
(defun xutil-top-join-line ()
  "Join the current line with the line beneath it."
  (interactive)
  (delete-indentation 1))

;;;###autoload
(defun xutil-keyboard-quit ()
  "Do-What-I-Mean behaviour for a general `keyboard-quit'."
  (interactive)
  (cond ((region-active-p)
         (keyboard-quit))
        ((derived-mode-p 'completion-list-mode)
         (delete-completion-window))
        ((> (minibuffer-depth) 0)
         (abort-recursive-edit))
        (t
         (keyboard-quit))))

;;;###autoload
(defun xutil-comment-dwim (n)
  "Comment N lines, defaulting to the current one.
When the region is active, comment its lines instead."
  (interactive "p")
  (if (use-region-p)
      (comment-or-uncomment-region (region-beginning) (region-end))
    (comment-line n)))

;;;###autoload
(defun xutil-quick-window-jump ()
  "My DWIM window jumping.
If there is only one windows, splite it sensibly.
If there are only two windows, jump directly to the other window.
Otherwise jump to a window by typing its assigned character label."
  (interactive)
  (let* ((window-lst (window-list nil 'no-mini))
         (window-num (length window-lst)))
    (cond ((= window-num 1)
           (split-window-sensibly)
           (other-window 1)
           (switch-to-buffer (other-buffer (current-buffer))))
          ((= window-num 2)
           (select-window (other-window-for-scrolling)))
          (t
           (let* ((my-quick-window-overlays nil)
                  (sorted-windows (sort window-lst
                                        (lambda (w1 w2)
                                          (let ((edges1 (window-edges w1))
                                                (edges2 (window-edges w2)))
                                            (or (< (car edges1) (car edges2))
                                                (and (= (car edges1) (car edges2))
                                                     (< (cadr edges1)
                                                        (cadr edges2))))))))
                  (window-keys (seq-take '("j" "k" "l" ";" "a" "s" "d" "f")
                                         window-num))
                  (window-map (cl-pairlis window-keys sorted-windows)))
             (unwind-protect
                 (progn
                   (setq my-quick-window-overlays
                         (mapcar (lambda (entry)
                                   (let* ((key (car entry))
                                          (window (cdr entry))
                                          (start (window-start window))
                                          (overlay (make-overlay start start
                                                                 (window-buffer window))))
                                     (overlay-put overlay 'after-string
                                                  (propertize (format "[%s]" key)
                                                              'face '(:foreground "white"
                                                                   :background "blue"
                                                                   :weight bold)))
                                     (overlay-put overlay 'window window)
                                     overlay))
                                 window-map))
                   (let ((key (read-key (format "Select window [%s]: "
                                                (string-join window-keys ", ")))))
                     (when-let* ((selected-window
                                  (cdr (assoc (char-to-string key) window-map))))
                       (select-window selected-window))))
               (mapc #'delete-overlay my-quick-window-overlays)
               (setq my-quick-window-overlays nil)))))))

;;;###autoload
(defun xutil-narrow-or-widen-dwim ()
  "Widen if buffer is narrowed, narrow-dwim otherwise."
  (interactive)
  (cond ((buffer-narrowed-p)
         (widen)
         (recenter-top-bottom))
        ((region-active-p)
         (narrow-to-region (region-beginning)
                           (region-end)))
        ((derived-mode-p 'org-mode)
         (or (ignore-errors (org-narrow-to-block) t)
             (org-narrow-to-subtree)))
        (t
         (narrow-to-defun))))

;;;###autoload
(defun xutil-github-search ()
  "Search code from github.com via default browser."
  (interactive)
  (if-let* ((base-url "https://github.com/search?q=")
            (query (if (use-region-p)
                       (buffer-substring-no-properties (region-beginning)
                                                       (region-end))
                     (thing-at-point 'symbol t))))
      (browse-url-default-browser (concat base-url query))
    (browse-url-default-browser (concat base-url (read-string "Look up github: ")))))

;;;###autoload
(defun xutil-delete-this-file ()
  "Delete the current file, and kill the buffer."
  (interactive)
  (unless (buffer-file-name)
    (error "No file is currently being edited"))
  (when (yes-or-no-p (format "Really delete '%s'?"
                             (file-name-nondirectory buffer-file-name)))
    (delete-file (buffer-file-name))
    (kill-current-buffer)))


(provide 'xutil)
;;; xutil.el ends here
