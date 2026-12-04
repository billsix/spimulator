# Examples: a version of bubble sort (and its kind) that grows its storage with sbrk

**Status:** proposed — needs go-ahead (open questions)

**Priority:** 4

**Difficulty:** 5

**Created:** 2026-12-04 (William Emerison Six <billsix@gmail.com>)

## BLUF

Bubble sort reads at most 256 numbers into a fixed `static int data[MAX_N]`. Add an
extra version (C and its hand-written `.asm`, with a golden `.expected` like every demo)
that takes any number of inputs by growing its array with the break (`brk`/`sbrk`, spim
syscall 9), and do the same for the other examples with a fixed capacity where the
lesson fits. The existing versions stay as they are.

## Context

- Fixed capacities in `examples/src`
  (`git grep -n -E "#define (MAX|BUF|CAP)[A-Z_]* [0-9]+"`):
  `algorithms/bubble-sort/bubble-sort.c` `MAX_N 256` (stdin numbers),
  `algorithms/pascals-triangle/pascals-triangle.c` `MAX_ROWS 34`,
  `recursion/queens/queens.c` `MAX_N 12`, `transforms/tail/tail.c` `MAX_N 64` lines,
  `arguments/tee/tee.c` `MAX_OUT 8` files. The `BUFSIZE` read buffers of `cat`, `cp`,
  `cksum`, `rev`, `nologin` are I/O chunk sizes, not capacity limits.
- The pattern to follow: `algorithms/sieve/sieve.c` already allocates with `os_brk(0)` /
  `os_brk(sieve + limit + 1)` and its `.asm` uses syscall 9 (sbrk), with the explanation
  in its PURPOSE comment; `transforms/tac` and the `calc-tree` and `forth` ladders use
  sbrk too. spim implements it in `src/syscall.c` (`SBRK_SYSCALL`).
- How a demo is laid out, named and tested:
  `tasks/reference/incremental-example-decomposition.md`,
  `tasks/reference/example-c-teaching-style.md` (declarations at the top, simple
  conditions, the constructs the course compiler parses) and
  `tasks/reference/mips-asm-teaching-style.md`; `examples/READING-ORDER.md` places each
  demo in the sequence.

## Open questions

1. Grow as you go (sbrk a word per number read, the array staying contiguous because
   nothing else moves the break), or read a count first and sbrk once? Recommendation:
   grow per element, since reading until EOF is how bubble sort takes input now, and it
   shows that the break only moves up.
2. Which of the others get a version: pascals-triangle, queens, tail and tee, or bubble
   sort only for now? Recommendation: bubble sort first, then decide from how it reads.
3. Name: `bubble-sort-dynamic.{c,asm}` beside `bubble-sort.{c,asm}`?
