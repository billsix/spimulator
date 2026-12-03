# Show parameter names in Emacs with LSP inlay hints

**Created:** 2026-12-02 (William Emerison Six <billsix@gmail.com>). **Done:**
2026-12-02.

## Outcome

The maintainer asked for lsp-mode's inlay hints in this repo's Emacs so call sites show
parameter names (2026-12-02). `entrypoint/dotfiles/.emacs.d/init.el` now sets
`lsp-inlay-hint-enable` and `lsp-rust-analyzer-display-parameter-hints`, the two lines
the cross-project rule requires (github.com/billsix/runClaudeInContainer
`tasks/reference/emacs-container-contract.md`, the language block). The vendored
`lsp-mode-20260606` supports the switch; clangd sends parameter-name hints by default.

Verified 2026-12-02 in the spimulator image with runClaudeInContainer's
`tools/check_lsp_inlay_hints.sh` (written for this rule): loading this config and
opening `src/run.c`, clangd attached at the pinned root `/spimulator` and returned 32
hints, the first `which: `. The `init.el` change reaches `make shell` after the next
`make image` (the config is baked; only `elpa/` is mounted).
