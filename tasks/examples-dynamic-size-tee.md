# Examples: a tee that writes to any number of files, its descriptor array from sbrk

**Status:** proposed — needs go-ahead

**Priority:** 6

**Difficulty:** 4

**Created:** 2026-12-10, by the agent in the overnight batch the maintainer (William
Emerison Six <billsix@gmail.com>) authorized that day, per decision 2 of
`tasks/archive/2026/12/10/examples-dynamic-size-with-sbrk.md`.

## BLUF

`examples/src/arguments/tee/tee.c` refuses more than `MAX_OUT 8` files because its
`int fds[MAX_OUT]` is fixed. Add an extra version, `tee-dynamic.c` and `.asm`, that
allocates `argc - 1` ints with one brk (`os_brk` / syscall 9) before opening the files.
The existing version stays.

## Context

- The pattern: `algorithms/sieve` (one brk sized from argv) and
  `algorithms/bubble-sort/bubble-sort-dynamic`.
- The real limit after this is the host's open-file limit, which the demo's PURPOSE
  comment should say.
- Registration and style: as in `tasks/examples-dynamic-size-tail.md`.

## Open questions

None.
