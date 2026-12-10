# Examples: a tail that keeps any number of lines, its ring grown with sbrk

**Status:** proposed — needs go-ahead

**Priority:** 5

**Difficulty:** 5

**Created:** 2026-12-10, by the agent in the overnight batch the maintainer (William
Emerison Six <billsix@gmail.com>) authorized that day, per decision 2 of
`tasks/archive/2026/12/10/examples-dynamic-size-with-sbrk.md`.

## BLUF

`examples/src/transforms/tail/tail.c` keeps the last N lines in
`static char ring[MAX_N][LINEMAX]` with `MAX_N 64`, so `tail -n 100` is refused. Add an
extra version, `tail-dynamic.c` and `.asm` beside it, that takes the ring's size from
`-n` and allocates it with the break (`os_brk` / syscall 9) once N is known, as
`bubble-sort-dynamic` does for its array. The existing version stays.

## Context

- The pattern: `examples/src/algorithms/bubble-sort/bubble-sort-dynamic.{c,asm}` (grows
  one int per number) and `algorithms/sieve` (one brk for the whole array, which is the
  closer fit here: N is known before any line is read).
- Registration: `examples/src/meson.build` (the demo list and `lib_demo_tests`),
  `examples/tests/run-demo.sh`, `examples/READING-ORDER.md`; style:
  `tasks/reference/example-c-teaching-style.md`,
  `tasks/reference/mips-asm-teaching-style.md`.
- `LINEMAX` (the line length) stays fixed: lines of any length would be a second lesson.

## Open questions

None: the shape follows decisions 1 and 3 of the bubble-sort task, with one brk of
`N * LINEMAX` bytes (plus `N` ints of lengths) in place of growing per item.
