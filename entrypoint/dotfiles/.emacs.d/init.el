;; -*- lexical-binding: t; -*-
(package-initialize)
;; Byte-compile each vendored package that has no .elc yet, through package.el's own
;; compile (package-recompile), the same path package-install uses. The .elc land in
;; the bind-mounted elpa/ and persist, so later starts find them and compile nothing;
;; a package whose files cannot all compile (compat's compat-2x.el backports on a
;; newer Emacs) still gets its other .elc and is not retried on every start.
(dolist (entry package-alist)
  (let ((desc (cadr entry)))
    (unless (directory-files-recursively (package-desc-dir desc) "\\.elc\\'")
      (with-demoted-errors "Error while compiling: %S"
        (package-recompile desc)))))

(load-file "~/.emacs.d/helm.el")
(load-file "~/.emacs.d/preferences.el")

;; Tree-sitter MIPS-spim mode.  Loads if the grammar shared library
;; is present (built via spimulator's Dockerfile when --build-arg
;; BUILD_TREE_SITTER=1 is set).  Degrades silently if not.
(add-to-list 'treesit-extra-load-path "~/.emacs.d/tree-sitter/")
(load-file "~/.emacs.d/mips-spim-ts-mode.el")

;; theme
(load-theme 'modus-vivendi t)
;(load-theme 'material t)
;(load-theme 'dracula t)
;(load-theme 'monokai t)
;(load-theme 'zenburn t)

(global-auto-revert-mode)
(setq auto-revert-avoid-polling t)

;; Disable eglot hooks for python-mode
(remove-hook 'python-mode-hook 'eglot-ensure)

(require 'lsp-mode)

(setq lsp-auto-guess-root nil)

(defun my-lsp-root (&rest _)
  "/spimulator/")

(advice-add 'lsp--calculate-root :override #'my-lsp-root)

(add-hook 'prog-mode-hook #'lsp-deferred)

;; Show parameter names (and other inlay hints) at call sites.
(setq lsp-inlay-hint-enable t)
;; rust-analyzer: lsp-mode sends parameterHints false unless this is set.
(setq lsp-rust-analyzer-display-parameter-hints t)


;; LSP setup
(use-package lsp-mode
  :hook ((c-mode c++-mode) . lsp)
  :commands lsp
  :init
  (setq lsp-clients-clangd-executable "clangd"
        lsp-enable-snippet nil
        lsp-prefer-capf t))

(use-package lsp-ui :commands lsp-ui-mode)

(use-package company
  :hook (after-init . global-company-mode)
  :config
  (setq company-minimum-prefix-length 1
        company-idle-delay 0.0))

(use-package clang-format
  :after cc-mode               ; c-mode-base-map is defined by cc-mode; wait for it
  :bind (:map c-mode-base-map
              ("C-c f" . clang-format-buffer)))

;; Enable hideshow (hs-minor-mode) in all programming modes so code regions
;; (functions, blocks) can be folded/collapsed.  Toggle a block with
;; `C-c @ C-c`; hide-all / show-all with `C-c @ C-M-h` / `C-c @ C-M-s`.
(add-hook 'prog-mode-hook #'hs-minor-mode)
