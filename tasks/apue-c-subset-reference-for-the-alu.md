# A reference doc for the intro C subset (from apue), and the software ALU written in it

**Status:** proposed — questions answered; ready to start

**Priority:** 4

**Difficulty:** 4

**Created:** 2026-12-11 (William Emerison Six <billsix@gmail.com>).

**Next:** `tasks/software-alu-closer-to-book-diagrams.md` (after this one is done).

## BLUF

Learn from github.com/billsix/apue the small, plain subset of C the maintainer prefers
for teaching code, write it up in this repo as `tasks/reference/teaching-c-subset.md`,
and rewrite the software ALU (`src/alu.c`, and the `arithmetic_*` functions) in that
style. Done = the reference doc exists, cites where each rule comes from in apue, and
the ALU follows it with both builds and the image gate green.

## Context

- **Where the subset is written down in apue:** its `CLAUDE.md` ("Modernize to modern C
  (C23)" and "Teaching style — flatten nested expressions") and
  `tasks/reference/teaching-flatten-expressions.md`: modern C per the shared
  `c-coding-standard.md` (fixed-width types where width matters, `const`, `bool`,
  `nullptr`, declare at first use, designated initializers), and no folded expressions:
  an assignment is never inside its test, and a deeply nested subexpression gets a named
  intermediate. Its `apue.3e/` example programs (`intro/` first) are the worked
  examples; read them to find rules the docs do not state, and record each with the file
  it came from.
- **This repo's own examples** went through similar sweeps
  (`tasks/archive/2026/12/10/examples-declarations-at-top-and-simple-conditions.md`,
  `examples-split-computed-comparison-operands.md`). Those put every local at the top of
  its function, which the ALU must **not** do (decision 1).

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-11)

1. **Locals are declared where they are first used**, as the shared C standard says
   ("Scope and initialization — declare late, initialize always"), not all at the top of
   the function.
2. **Heavily nested expressions are pulled out into named locals** (each declared at
   first use).
3. **Function pointers are fine and stay** (e.g. the bitwise operations). Whether the
   ALU should drop such helpers to match the books' diagrams is the follow-up task's
   question, not this one's.
4. **The reference doc covers the software ALU only** (and its `arithmetic_*` layer),
   not upstream SPIM's `src/` code.
5. **The doc lives in this repo** and cites apue's files by its GitHub URL,
   github.com/billsix/apue (read from that checkout's `github` remote).

## Plan

1. Read apue's `CLAUDE.md`, its reference doc, and a sample of `apue.3e/` (`intro/`,
   `fileio/`, `stdio/`); list the rules with a source for each.
2. Write `tasks/reference/teaching-c-subset.md`: the rules, decisions 1–5 above, and
   where it differs from apue or from this repo's examples, with a pointer from this
   repo's `CLAUDE.md`.
3. Rewrite `src/alu.c` and the `arithmetic_*` functions in it (after the three other ALU
   tasks, which reshape the same code).
4. Gates: `meson test` in both builds, `entrypoint/format.sh`, `make ci-local`.

## Open questions

None.
