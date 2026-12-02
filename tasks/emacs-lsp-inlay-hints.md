# Show parameter names in Emacs with LSP inlay hints

**Status:** ready — no open questions
**Priority:** 3
**Difficulty:** 2
**Created:** 2026-12-02 (William Emerison Six <billsix@gmail.com>)

## BLUF

Turn on `lsp-inlay-hints-enable` in the vendored Emacs configuration so a call site shows each
argument's parameter name (clangd for C, rust-analyzer, pyright/basedpyright, haskell-language-server
where they support it). Done means `entrypoint/dotfiles/.emacs.d/` enables inlay hints and a C call
in the container's Emacs shows the parameter names.

## Context

- Request (William Emerison Six <billsix@gmail.com>, 2026-12-02): "For Emacs, enable the
  lsp-inlay-hints, so that we can see the parameter names."
- The cross-project default is recorded in runClaudeInContainer `tasks/reference/emacs-container-contract.md`
  (task `tasks/emacs-lsp-inlay-hints-default.md` there); this repo applies it.
- Config: `entrypoint/dotfiles/.emacs.d/init.el` and the files it loads.

## Plan

1. Find where `lsp-mode` is configured; set `lsp-inlay-hint-enable` to `t` (the lsp-mode variable
   name; check the vendored lsp-mode's spelling), plus the clangd and rust-analyzer parameter-hint
   settings if they are off by default.
2. Byte-compile check: start Emacs in batch on the config, no errors.
3. Check in the container that a C call shows hints (batch or a headless check of the overlay).
