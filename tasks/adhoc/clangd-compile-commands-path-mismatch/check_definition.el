;;; check_definition.el --- lsp-mode go-to-definition across files  -*- lexical-binding: t -*-
;;
;; Loads the vendored Emacs config, opens src/run.c, starts lsp-mode (clangd), and
;; asks for the definition of two symbols used there but defined elsewhere:
;; `memory_read_word' (src/memory.c) and `register_word' (include/registers.h).
;; Passes when both answers point at those files.  Run in the project container
;; via check_definition.sh, which sets HOME so ~/.emacs.d is the vendored config.

(load (expand-file-name "~/.emacs.d/init.el") nil t)
(require 'lsp-mode)

(setq lsp-session-file (make-temp-file "lsp-session-"))
(setq lsp-keep-workspace-alive nil)
(find-file "/spimulator/src/run.c")
(lsp)

(let ((deadline (+ (float-time) 120)))
  (while (and (not (and (bound-and-true-p lsp--buffer-workspaces)
                        (lsp-feature? "textDocument/definition")))
              (< (float-time) deadline))
    (accept-process-output nil 1)))
(unless (and (bound-and-true-p lsp--buffer-workspaces)
             (lsp-feature? "textDocument/definition"))
  (message "FAIL: clangd did not attach to src/run.c")
  (kill-emacs 1))

(defun definition-files (symbol)
  "Ask the server where SYMBOL (its first use in the buffer) is defined."
  (goto-char (point-min))
  (search-forward-regexp (concat "\\_<" symbol "\\_>"))
  (backward-char 1)
  (let* ((answer (lsp-request "textDocument/definition"
                              (lsp--text-document-position-params)))
         (locations (cond ((null answer) nil)
                          ((or (vectorp answer) (listp answer)) (append answer nil))
                          (t (list answer)))))
    (mapcar (lambda (location)
              (lsp--uri-to-path (or (lsp-get location :uri)
                                    (lsp-get location :targetUri))))
            locations)))

(defun check-definition (symbol expected-file)
  "Retry for up to 90 s (the background index) until SYMBOL resolves to EXPECTED-FILE."
  (let ((deadline (+ (float-time) 90))
        (files nil))
    (while (and (not (seq-some (lambda (file) (string-suffix-p expected-file file))
                               (setq files (definition-files symbol))))
                (< (float-time) deadline))
      (accept-process-output nil 2))
    (let ((found (seq-some (lambda (file) (string-suffix-p expected-file file)) files)))
      (message "%s %s -> %S" (if found "PASS" "FAIL") symbol files)
      found)))

(let ((results (list (check-definition "memory_read_word" "src/memory.c")
                     (check-definition "register_word" "include/registers.h"))))
  (kill-emacs (if (seq-every-p #'identity results) 0 1)))
