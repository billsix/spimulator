# Examples: a version of bubble sort that grows its storage with sbrk

**Done:** 2026-12-10, in the overnight batch the maintainer (William Emerison Six
<billsix@gmail.com>) authorized that day. Created 2026-12-04.

## What was done

- **`examples/src/algorithms/bubble-sort/bubble-sort-dynamic.{c,asm}`**, with
  `bubble-sort-dynamic.input` (300 numbers, more than `bubble-sort`'s 256) and its
  golden `.expected`. The array starts at the break (`os_brk(0)` in C, `sbrk(0)` in the
  asm) and grows by one int per number read (`os_brk(data + n + 1)` / `sbrk(4)`). The C
  keeps every local at the top and every condition to one comparison (`last = n - 1 - i`
  is its own step); the asm follows the stack-visible style, with a SYMBOL TABLE, a
  SNAPSHOT of the frame and the array after the third number, and a `#CANONICAL` block
  on `bubble-sort.input`.
- Registered in `examples/src/meson.build` (demo list and `lib_demo_tests`, which also
  gives the three port demo tests) and `examples/tests/run-demo.sh`; placed in
  `examples/READING-ORDER.md` as the extra version of `bubble-sort`.
- **Decision 2's follow-up tasks:** `tasks/examples-dynamic-size-tail.md` and
  `tasks/examples-dynamic-size-tee.md` (both storage caps, a good fit), and
  `tasks/examples-dynamic-size-pascals-triangle.md` and
  `tasks/examples-dynamic-size-queens.md`, which record that those caps are not storage
  (row 35 overflows a 32-bit `int`: C(34, 17) = 2,333,606,220; queens' cap bounds the
  running time) and recommend closing them.

## Decisions (the maintainer's, 2026-12-04)

1. The array grows as numbers are read: one sbrk of a word per number, until EOF, so the
   array stays contiguous and the break only moves up (William Emerison Six
   <billsix@gmail.com>, 2026-12-04).
2. Bubble sort first. If it goes well, the last step of this task writes one new task
   each for pascals-triangle, queens, tail and tee (William Emerison Six
   <billsix@gmail.com>, 2026-12-04).
3. The new files are `bubble-sort-dynamic.c` and `bubble-sort-dynamic.asm`, beside
   `bubble-sort.*` (William Emerison Six <billsix@gmail.com>, 2026-12-04).

Taken by the agent during the work (logged for review):

- **The sort is inline in `my_main`**, not a `bubble_sort` helper as in `bubble-sort.c`:
  the asm inlines it in both versions, and the teaching style keeps control flow flat.
- **The outer loop runs `i < n`** (one extra empty pass) so its condition is one
  comparison, with the inner bound `last` computed on its own line.
- **`value` has a stack slot** in the asm because the `sbrk` after each read reuses
  `$v0`.
- **The test input has 300 numbers** to show the cap is gone; the `#CANONICAL` run uses
  `bubble-sort.input` (4 numbers) so the header's stdout stays short.

## Verification

In the `spimulator` image via `make shell-exec`: the build with no warnings; the demo
test in the examples suite and in each port's suite; `tools/check_asm_canonical.py` and
`tools/check_example_commands.py` (all four engines) on the new files; the full
`meson test` and `entrypoint/format.sh` before the commit.
