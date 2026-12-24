# `.asciiz "\\n"` assembles as a backslash and a newline

**Status:** proposed — needs go-ahead

**Priority:** 5

**Difficulty:** 2

**Created:** 2026-12-22, by the agent in the overnight batch the maintainer (William
Emerison Six <billsix@gmail.com>) authorized that day, found while making the mini C
compiler compile itself (`tasks/archive/2026/12/24/mini-c-compiler.md`).

## BLUF

In a string directive, `\\` should be one backslash, so `.asciiz "a\\nb"` is the four
bytes `a \ n b`. spimulator makes it `a \ <newline> b`: `decode_string` in
`src/scanner.c` has no case for `\\`, so its `default` copies the backslash and the next
pass reads the second backslash and the `n` as `\n`. Done means `\\` decodes to one
backslash in the C engine and every port, with a regression case, or a recorded decision
to keep upstream SPIM's behaviour (check upstream first: it may be inherited, in which
case `tasks/reference/inherited-idiosyncrasies.md` gets the entry either way).

## Context

- Reproduce: a file with `s: .asciiz "a\\nb|"` printed with syscall 4 gives `a \ \n b |`
  (`od -c`), 2026-12-22.
- `examples/src/lang/spimcc/spimcc.c` works around it: a string literal holding a
  backslash is written as a `.byte` list, not `.asciiz`. That workaround can stay after
  the fix (it is correct for any assembler) or go.
- Every C behaviour change follows in every port (`CLAUDE.md`); the ports' scanners were
  not checked.
