# Software ALU: regular functions, not `static inline`

**Status:** proposed — needs go-ahead

**Priority:** 4

**Difficulty:** 2

**Created:** 2026-12-11 (William Emerison Six <billsix@gmail.com>).

**Related:** `tasks/software-alu-restore-host-path.md`,
`tasks/alu-ifdef-inside-each-function.md` (both reshape the same functions).

## BLUF

The `arithmetic_*` functions in `include/alu.h` are `static inline`. Make them ordinary
functions, declared in `include/alu.h` and defined in `src/alu.c`. The software ALU is
for learning, so its speed does not matter (the maintainer, 2026-12-11), and a function
a student can step into in a debugger, set a breakpoint on, and find in one `.c` file is
easier to learn from. Done = no `static inline` in `include/alu.h`, both builds pass
`meson test`, the image builds.

## Context

- The `alu_*` gate-level functions in `src/alu.c` are already ordinary functions; only
  the `arithmetic_*` layer is `static inline`.
- The default build's host versions get the same treatment, so the two versions of each
  operation stay in one function (with the `#ifdef` inside it). A call per integer
  instruction in the default build costs a little speed; say so if the regression
  suite's timing changes noticeably.

## Plan

1. Move the definitions to `src/alu.c`; keep declarations in `include/alu.h`.
2. Gates: `meson test` in both builds, the dispatch and designated-initializer checks
   (they now read these functions), `entrypoint/format.sh`, `make ci-local`.

## Open questions

None.
