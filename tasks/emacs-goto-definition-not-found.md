# Emacs: go-to-definition said "not found" for an existing function

**Created:** 2026-12-04 (William Emerison Six <billsix@gmail.com>). **Done:**
2026-12-04; no code changed.

## What happened

In `src/instruction.c` at line 375, on the call to `i_type_free`, the maintainer ran
`lsp-goto-implementation` and Emacs answered `LSP :: Not found for: i_type_free`. That
command is an alias of `lsp-find-implementation`, which asks clangd for the
implementations of a symbol: the overrides of a C++ virtual function. A C function has
none, so the empty answer was correct. `M-.` (`xref-find-definitions`, routed to lsp)
and `lsp-find-definition` are go-to-definition; the maintainer ran `lsp-find-definition`
on the same call and it jumped to the definition, `src/instruction.c:255`. A batch probe
reproduced the "not found" (`emacs --batch` under `make shell-exec`, loading
`/root/.emacs.d/init.el`, waiting for the workspace to initialize).

A cheat sheet of the lsp-mode commands beside their IDE names went into the maintainer's
notes (github.com/billsix/billsNotes `.randomnotes.org`, "Emacs LSP").

## Found on the way, not acted on

The probe also checked other kinds of file. None is broken in the way reported, and none
has a task:

| File, call | Result of `lsp-find-definition` |
| -- | -- |
| `src/run.c:1301` `do_syscall` | the declaration `include/syscall.h:13`; the definition is `src/syscall.c:24` |
| `examples/src/algorithms/bubble-sort/bubble-sort-1-fixed.c:88` `print_int` | the definition, `examples/src/print-int.c:15` |
| `pgu/src/c/add-year.c:30` `write_record` | the file's own `extern` (line 11); `pgu/` C is not in the compile database |
| `examples/src/algorithms/binary-search/binary-search.asm:87` `jal atoi` | "No definitions found": no language server for MIPS assembly and no `TAGS` file |
