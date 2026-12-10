# Examples: queens' board cap is running time, not storage (likely no sbrk version)

**Status:** proposed — needs go-ahead

**Priority:** 8

**Difficulty:** 2

**Created:** 2026-12-10, by the agent in the overnight batch the maintainer (William
Emerison Six <billsix@gmail.com>) authorized that day, per decision 2 of
`tasks/archive/2026/12/10/examples-dynamic-size-with-sbrk.md`.

## BLUF

Decision 2 of the bubble-sort task asked for a task per fixed-capacity example.
`examples/src/recursion/queens/queens.c` caps the board at `MAX_N 12` with a 12-int
`columns` array, but 48 bytes are not the limit: the backtracking search's running time
is (n = 13 and up take a long time under an interpreting simulator). An sbrk version
would lift a cap that is there to keep a run short. The agent recommends closing this
task; if the cap should rise, raise `MAX_N` instead.

## Open questions

1. Close it (recommended), or raise `MAX_N` (to what), or add the sbrk version anyway as a
   second brk example?
