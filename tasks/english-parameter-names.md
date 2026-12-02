# Spell out parameter names in the OS functions and the rest of the code

**Status:** ready — no open questions
**Priority:** 5
**Difficulty:** 6
**Created:** 2026-12-02 (William Emerison Six <billsix@gmail.com>)

## BLUF

With Emacs inlay hints on (`tasks/emacs-lsp-inlay-hints.md`), every call shows its parameter names,
so those names should read as English: `file_descriptor`, not `fd`; `buffer`, not `buf`. Rename the
parameters of the OS functions first (the examples' `os.h`/`io.h` and their implementations), then
the parameters of the other functions in the examples and the engine. Done means no abbreviated
parameter name remains in the files swept, each example still matches its `.expected`, and the
engine's gates pass.

## Context

- Request (William Emerison Six <billsix@gmail.com>, 2026-12-02): "give the OS functions, and pretty
  much all functions, more English-like parameter names. For instance, instead of the letters FD,
  file descriptor would be better."
- The method for a rename sweep: runClaudeInContainer `tasks/reference/spelled-out-names-sweep.md`
  (repo checks first, per-language rename and proof mechanics).
- The engine's vocabulary of spelled-out names, and what stays short and why:
  `tasks/reference/spelled-out-names-glossary.md`. Reuse its spellings in the examples.
- The engine core already spells out names (`CLAUDE.md`, C rules). The examples (`examples/src/os.h`,
  `io.h`, `lib/`) are where the short names are.
- Parameter names are not externally bound in C (a prototype's names are not part of the ABI), so a
  rename does not break a caller. Do not rename the MIPS syscall numbers or anything a hand-written
  `.asm` refers to by label.
- The ports (`port/`) mirror the C engine; their parameter names follow their own language's naming.
  Scope here is the C examples and the C engine.

## Plan

1. List abbreviated parameter names with a discovery script under
   `tasks/adhoc/english-parameter-names/` (clang AST dump of `ParmVarDecl` names, or a grep of
   prototypes), saved to `data/`.
2. Rename in `examples/src/os.h`, `io.h` and their definitions first; update the `.asm` comments that
   name the parameters.
3. Then the rest of `examples/src/` and the engine's remaining abbreviations.
4. Gate: `make test`, examples suites, `make format`.
