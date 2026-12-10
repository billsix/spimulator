# Examples: a tail that keeps any number of lines, its ring grown with sbrk

**Status:** done (2026-12-10)

**Created and done:** 2026-12-10, by the agent in the overnight batch the maintainer
(William Emerison Six <billsix@gmail.com>) authorized that day, per decision 2 of
`tasks/archive/2026/12/10/examples-dynamic-size-with-sbrk.md`.

## What was done

- New extra version `examples/src/transforms/tail/tail-dynamic.{c,asm}`, with
  `tail-dynamic.input` (1..100) and `tail-dynamic.expected` (31..100, for `-n 70`, more
  than tail's 64). `tail.c` and `tail.asm` stay as they are.
- The ring is allocated once N is known: one break move of `N * (4 + LINEMAX)` bytes,
  the N int lengths first (aligned at the page-aligned break), then N line slots. The C
  names a slot `line = ring + slot * LINEMAX`; the asm does one `sbrk(n * 1028)` and
  keeps `ring_len` and `ring` in two new stack slots (`-40`, `-44($fp)`; the frame grew
  from 40 to 48 bytes). `N must be 1..64` became `N must be at least 1`.
- Registered in `examples/src/meson.build` (demo list and `lib_demo_tests`),
  `examples/tests/run-demo.sh` and `examples/READING-ORDER.md` (an "Extra version" note
  under tail). `examples/src/Makefile` finds demos with `find`, so it needed nothing.
- `run-demo.sh` gained an `args` variable (empty by default) passed to both the C binary
  and spim, since no golden demo took arguments before.
- The SYMBOL TABLE rows added by the computed-operands task (a9b98a3f) were realigned to
  each table's widths with `align_symbol_rows.py`; fizzbuzz's main table and queens'
  `safe` table got a wider first column for `remainder_15` and `column_offset`.

## Found on the way

- **A spim wart, filed as `tasks/spim-warns-on-program-flags-after-dash-f.md`:** after
  `-f FILE`, a program flag such as `-n` prints `Unknown argument: -n (ignored)` and the
  usage text on stderr, although the program still receives it. The documented commands
  of tail, head and cut do this today; the tests compare stdout only, so they pass.
  `run-demo.sh` merges stderr, so `tail-dynamic`'s case names the asm bare
  (`spimulator tail-dynamic.asm -n 70`), with a comment pointing at the task.
- **spim's data limit:** around N = 2500 the ring passes the default data segment, and
  spim says `Use -ldata # with # > …`. Both headers say so and give `-ldata 8000000` for
  `-n 5000`. With `seq 1 5000` and `-n 3000`, the C binary prints 2001..5000.

## Decisions (logged for review)

1. (The agent's.) One brk for the whole ring, not one per line: N is known before any
   line is read, as in `sieve`.
2. (The agent's.) `LINEMAX` stays 1024: lines of any length would be a second lesson.
3. (The agent's.) Worked around the spim wart in the test rather than fixing the engine
   tonight: the fix touches the C engine and all three ports, and has a design question.

## Verification

Full suite: 411 OK, 0 fail (the new `tail-dynamic` test included).
`tools/check_asm_canonical.py`: tail-dynamic.asm and tail.asm PASS. Format gate clean.
