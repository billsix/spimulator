# Examples: pascals-triangle's row cap is integer overflow, not storage (likely no sbrk version)

**Status:** proposed — needs go-ahead

**Priority:** 8

**Difficulty:** 2

**Created:** 2026-12-10, by the agent in the overnight batch the maintainer (William
Emerison Six <billsix@gmail.com>) authorized that day, per decision 2 of
`tasks/archive/2026/12/10/examples-dynamic-size-with-sbrk.md`.

## BLUF

Decision 2 of the bubble-sort task asked for a task per fixed-capacity example.
`examples/src/algorithms/pascals-triangle/pascals-triangle.c` caps rows at
`MAX_ROWS 34`, but the 35-cell `row` array is not what limits it: row 35's middle entry,
C(34, 17) = 2,333,606,220, does not fit a 32-bit `int`. Growing the array with sbrk
would let the program print wrong numbers. The agent recommends closing this task
without a dynamic version, or turning it into a lesson on overflow.

## Open questions

1. Close it (recommended), or make a version about overflow instead (detect it with the
   carry, or use two words per entry)?
