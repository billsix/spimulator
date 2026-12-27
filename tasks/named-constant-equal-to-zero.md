# A named constant may be 0

**Completed:** 2026-12-27, on branch `ten-task-batch-2026-12-27`.

**Asked for by:** William Emerison Six <billsix@gmail.com> (found 2026-12-24 while
translating `spimcc.c`, go-ahead 2026-12-27).

## What was wrong

`NAME = 3` defined a constant an instruction could use; `NAME = 0` did not. The program
loaded, and stopped at the first instruction that used the name with
`Instruction references undefined symbol`.

The cause was the one the task guessed: a symbol's `address` field holds a label's
address or a constant's value, and every test for "defined" was `address != 0`
(`SYMBOL_IS_DEFINED` in `include/symbol-table.h`, and the same comparison written out in
`src/parser.c`, `src/run.c` and `src/symbol-table.c`).

## What was done

- **A symbol is defined when its address is not 0 or it is a constant.**
  `SYMBOL_IS_DEFINED` says so, and the places that compared the address with 0 by hand
  use the macro.
- **`record_constant(name, value)`** (`src/symbol-table.c`) defines a constant. It sets
  the constant flag before the references are resolved, since resolving asks whether the
  symbol is defined; the parser used to set the flag after `record_label` returned.
  `record_label` and `record_constant` share `finish_definition`.
- **Not a separate "defined" flag, which the plan proposed.** The engine relies on
  `record_label("main", 0, false)` (`src/spim-utils.c`) leaving `main` undefined, so
  "recorded" and "defined" are not the same thing for a label; a flag set by
  `record_label` made 36 regression tests fail with "Label is defined for the second
  time". No label's address is 0, so the address remains the test for a label.
- **The ports:** `Label.is_defined` and `record_constant`
  (`port/python/spimulator_py/symbol_table.py`), `Label::is_defined` and
  `Machine::record_constant` (`port/rust/src/symbol_table.rs`), `symbolIsDefined` and
  `recordConstant` (`port/haskell/src/SymbolTable.hs`), each with an example in its doc
  comment, and every hand-written comparison of a label's address with 0 replaced by the
  predicate.
- **`tests/tt.zero_constant.s`:** self-checking; the constant as an immediate, in two
  branches, in arithmetic, as a load's offset and in a `.word`. Registered in
  `meson.build`, `tests/run-test.sh` and `port/harness/corpus.txt`.
- **`examples/src/lang/spimcc/spimcc.asm`:** `TOKEN_END`, `BASE_VOID` and `PLACE_VALUE`
  are defined with the other names, and the comment that said spimulator cannot define
  them is corrected.

## A call the maintainer may want changed

The plan said to write those three names "by name" in `spimcc.asm`. The 33 lines that
use them store from `$zero` (`sw $zero, place`) or branch with `beqz`/`bnez`, and each
has the name in its comment. Writing the name as an operand would turn each into two or
three instructions (`li $t0, PLACE_VALUE` then the store; `beq $t0, TOKEN_END, …`
assembles through `$at`). They were left as they are. Say so if the names should appear
as operands anyway.

## Checks

- The new case failed before the change (the message above, at `li $t0, ZERO`) and
  passes after it in C and in the Python, Rust and Haskell ports.
- `meson test`: 452 passed, the `spimcc` by-hand comparison among them.
