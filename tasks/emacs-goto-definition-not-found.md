# Emacs: go-to-definition says "not found" for an existing function

**Status:** proposed — needs go-ahead (one open question)

**Priority:** 3

**Difficulty:** 4

**Created:** 2026-12-04 (William Emerison Six <billsix@gmail.com>)

## BLUF

In the container's Emacs, `M-.` (xref, "go to definition") on a call to an existing
function answered "not found" for the maintainer. Done means `M-.` lands on the
definition for every kind of source the maintainer reads here, or the kinds that cannot
are named in `CLAUDE.md` with the alternative.

## Context

- The Dec 3 fix (`tasks/archive/2026/12/03/clangd-compile-commands-path-mismatch.md`):
  the committed `.clangd` names `builddir`, and `entrypoint/shell.sh` configures
  `builddir` for `/spimulator`. `init.el` pins the LSP root to `/spimulator/` and turns
  on `lsp` in `c-mode`/`c++-mode` and `lsp-deferred` in every `prog-mode`.
- A batch probe (2026-12-04): `emacs --batch` in the full image (`make shell-exec`),
  loading `/root/.emacs.d/init.el`, opening a file, waiting for the workspace to
  initialize, then `lsp-find-definition` on a call. The probe was
  `builddir/lsp-probe/probe.el` (gitignored; recreate it from this description). By kind
  of file:

| File, call | Result |
| -- | -- |
| `src/run.c:1301` `do_syscall` | lsp-mode is the xref backend; lands on the **declaration** `include/syscall.h:13`, not the definition `src/syscall.c:24` |
| `examples/src/algorithms/bubble-sort/bubble-sort-1-fixed.c:88` `print_int` | lands on the definition, `examples/src/print-int.c:15` |
| `pgu/src/c/add-year.c:30` `write_record` | lands on the file's own `extern` declaration (line 11); `pgu/` is not in the compile database (29 of its C files) |
| `examples/src/algorithms/binary-search/binary-search.asm:87` `jal atoi` | no language server; xref falls back to etags with no `TAGS` file, so "No definitions found" |
| `port/python/spimulator_py/console.py:137` `read_byte` | no workspace in the batch run (`lsp-deferred` waits for a visible window, so this one is not conclusive); the image has `pylsp`, not basedpyright |

- `clangd --check=src/run.c` in the container finds the compile command and checks the
  file cleanly, so the C side is configured; clangd answers with the declaration until
  its background index has the definition.
- Leads per kind: MIPS assembly has no language server; `ctags`/`etags` are in the image
  and universal-ctags indexes asm labels, or the repo's tree-sitter grammar
  (`tree-sitter/`) could back an xref function. `pgu/` C needs compile-database entries
  (meson, or a `compile_flags.txt` in `pgu/src/c/`). The Python port needs a server
  lsp-mode starts (the fleet uses basedpyright; runClaudeInContainer
  `tasks/archive/2026/12/03/python-lsp-basedpyright-fleet-sweep.md`).

## Open questions

1. Which file (and which function) answered "not found"? The probe points at the `.asm`
   demos, which have no server at all, but the C header-versus-definition case and
   `pgu/` C also miss.
