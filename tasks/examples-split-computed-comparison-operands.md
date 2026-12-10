# Examples: split each computed comparison operand into a named variable

**Status:** in progress (overnight batch, 2026-12-10)

**Priority:** 3

**Difficulty:** 5

**Created:** 2026-12-10, by the agent in the overnight batch the maintainer (William
Emerison Six <billsix@gmail.com>) authorized that day, carrying decision 1 of
`tasks/archive/2026/12/10/examples-declarations-at-top-and-simple-conditions.md`.

## BLUF

In the teaching C under `examples/src`, a comparison whose operand is a computation
(`i % 15 == 0`, `numbers[j + 1]`, `os_read(fd, &c, 1) > 0`, `(n = …) > 0`) gets the
computation as its own step, stored in a named variable that the comparison then tests.
Done means `computed_operands.py` reports nothing outside the musl-derived libraries,
each changed demo's `.asm` still reads as the same lesson (its SYMBOL TABLE lists any new
local), and the examples suite passes.

## Context

- The rule: `tasks/reference/example-c-teaching-style.md`, "One operation per step in a
  compound condition" (its last sentence is decision 1).
- Worklist: `python3 tasks/adhoc/examples-split-computed-comparison-operands/computed_operands.py`
  (in the image, after `make shell` configured `builddir`); its 2026-12-10 output is
  `tasks/adhoc/examples-split-computed-comparison-operands/data/computed.txt`: 66 sites
  in 41 files (15 `-`, 12 calls, 10 `+`, 9 assignments, 8 subscripts with a computed
  index, 4 casts, 4 `%`, 2 member accesses, 2 `*`). `scan.py` beside it is the original
  scan (its `expression-operand` class is broader than the decision).
- Asm style: `tasks/reference/mips-asm-teaching-style.md`. A split-out value used once
  is a transient: it stays in a register, and the SYMBOL TABLE gets a row with `—` for
  its slot, as `t` has in `algorithms/bubble-sort/bubble-sort-dynamic.asm`.

## Decisions

1. (The maintainer's, 2026-12-04, from the parent task.) A computation in a comparison
   goes into a named variable first; a name, a constant, a plain array element and a
   plain dereference stay.
2. (The agent's, 2026-12-10, logged for review.) **A loop whose condition reads input**
   (`while (os_read(fd, &c, 1) > 0)`, `while ((n = os_read(…)) > 0)`,
   `while (read_int_from_stdin(&value) == 0)`) becomes
   `while (1) { got = os_read(fd, &c, 1); if (got <= 0) break; … }`. The asm already
   reads at the top of the loop and branches out, and `while (1)` with `break` is in the
   course subset (`lang/calc`, `transforms/base64`). Calling the read twice (before the
   loop and at the end of its body) was the alternative.
3. (The agent's.) The musl-derived `lib/libstdlib` and `lib/libstr` are left as
   written, as in the parent task.

## Open questions

None.
