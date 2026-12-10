# Examples: declarations at the top of each function, and simple conditions

**Done:** 2026-12-10, in the overnight batch the maintainer (William Emerison Six
<billsix@gmail.com>) authorized that day. Created 2026-12-04. Decision 1's part (the
computed comparison operands) moved to
`tasks/examples-split-computed-comparison-operands.md`.

## What was done

- **Every late declaration in the teaching C now sits in its function's top block**: the
  325 found by `scan.py` on 2026-12-04 (173 after the first statement, 84 in a nested
  block, 68 in a `for` initializer), across 61 files, by the idempotent codemod
  `hoist_declarations.py` (removed at archive; it ran twice, the second run changed
  nothing). `int x = e;` became `int x;` at the top and `x = e;` in place;
  `for (int i = 0; …)` became `for (i = 0; …)`; declarations with no value, `static`
  ones and arrays moved whole.
- **By hand**, the three the codemod left: `transforms/cut/cut.c` (`int lo, hi;`, two
  declarators) and `fileio/cksum/cksum.c`, whose two `i`s had different types: the loop
  index stays `long i`, and the length being folded into the CRC is now
  `unsigned int remaining`.
- **The one compound condition** left is `lib/libstr/libstr.c:54`, an exception already
  written down. After the work `scan.py` reports late declarations only in the
  musl-derived `lib/libstdlib/libstdlib.c` (three), which this task leaves as written
  (decision below).
- `tasks/reference/example-c-teaching-style.md` records where the rule now holds, and
  gains decision 1's sentence on computed operands.

## Decisions (the maintainer's, 2026-12-04)

1. A comparison whose operand is a computation is split too: the computation goes into a
   named variable first (`remainder = i % 15; if (remainder == 0)`,
   `next = numbers[j + 1]`). A plain array element or dereference stays as an operand
   (`*string >= '0'`, `numbers[j] > key`) (William Emerison Six <billsix@gmail.com>,
   2026-12-04). The rule in `tasks/reference/example-c-teaching-style.md` gets that
   sentence when the work starts.

Taken by the agent during the work (logged for review):

- **The musl-derived libraries are third-party code** (`lib/libstdlib/libstdlib.c`,
  `lib/libstr/libstr.c`, each beside a `LICENSE-musl`) and were not restructured, as
  `libstr`'s compound condition already was not. Their demos (`lib/*-demo/`) were.
- **Decision 1 became its own task**,
  `tasks/examples-split-computed-comparison-operands.md`: read by the decision (a plain
  element, a dereference and a negative constant stay), the scan's 147 expression
  operands are 66 sites in 41 files, and splitting them changes loop shapes (9
  assignments inside a condition) and the paired `.asm` files' symbol tables, which this
  task's moves did not touch.
- **The paired `.asm` files are unchanged**: moving a declaration changes no
  instruction, and the asm's frame slots never followed the C's declaration order.
- **`cksum.c`'s second `i` became `remaining`** rather than reusing a `long i` for an
  `unsigned int` value; the asm already does that fold on "a transient copy" of `len`.

## Verification

In the `spimulator` image via `make shell-exec`: `scan.py` before and after (the
remaining findings are listed above); a clean rebuild with the same single warning as
before the change (`libstdlib.c`'s fall-through); the full `meson test`, 407 cases,
including every examples golden and each port's demo tests; `entrypoint/format.sh`.
