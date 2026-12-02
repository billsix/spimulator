# Simplify the compound expressions in the C examples for beginners

**Created:** 2026-12-02 (William Emerison Six <billsix@gmail.com>). **Done:**
2026-12-02.

## Outcome

The maintainer asked for the dense conditions in the C examples, such as a `!` over a
parenthesised `&&`, to become "simple expressions of two variables assigned to a
variable" for a learner who does not know C yet (agreed shape, 2026-12-02:
`less = a < b; different = c != d; both = less && different; if (!both)`). The rule is
now in `tasks/reference/example-c-teaching-style.md` ("One operation per step in a
compound condition"), and its asm side in `tasks/reference/mips-asm-teaching-style.md`
("Named condition steps are transient temporaries too").

**What changed.**

- **RPN ladder** (`examples/src/algorithms/rpn/`, all six demos): the whitespace test
  became seven named steps in the function, and `is_operator`'s one-line `return` became
  the same shape. In each `.asm` the `li`/`beq` chain became four `seq`, three `or` and
  one `bnez`, each commented with its C line; symbol tables list the `$t1`..`$t7` steps
  where the demo has a table.
- **Calc ladder** (`examples/src/lang/calc/` calc-eval, calc-eval-test, calc-sdt,
  calc-tree): `skip_blanks` became a `while (1)` loop that computes five named steps,
  breaks when not blank and advances (the order its asm's `sb_loop` already ran in);
  `blank_line` and the number-start test in `parse_factor` got the same treatment, the
  latter with `sge`/`sle`/`and` in the asm.
- **`examples/src/read-int.c`** (no paired asm): the do-while's whitespace test.
- **fileio/transforms argv check** (cat, cksum, base64, cut, expand, nl, od, rev, tac,
  uniq, wc): `argc == 2 && !(argv[1][0] == '-' && argv[1][1] == 0)` became an
  `open_file` flag set by nested `if`s. `cut` also got its usage check (`usage_ok`) and
  range check (`range_ok`) split the same way.

**Decisions taken on the way (agent, 2026-12-02).**

- **Inline steps, not helper functions.** A first pass extracted
  `is_whitespace`/`is_blank`/ `starts_number` helpers; it was reverted because the
  teaching-C rule lists helper extraction as an idiom that hides the codegen. The steps
  sit in the function that already held the test.
- **Short-circuit guards stay nested.** `argv[1][1]` is read only after
  `argv[1][0] == '-'`, and `cut`'s `lo`/`hi` only after `parse_range` succeeded, so
  those steps are nested `if`s with a flag, not hoisted assignments.
- **Steps in `$t` registers, not frame slots**, under the existing "transient temporary"
  rule of the asm style guide; `open_file`/`usage_ok`/`range_ok` are the branches taken
  (each asm already tested in that order), noted in the symbol tables.
- **Left as written, with reasons:** the `report(...)` assertion lines in
  `lib/libstr-demo/str-demo.c` (byte-by-byte checks in a test harness whose asm is a
  branch-to-fail chain; splitting them adds about 25 locals and teaches nothing about
  conditions), and `lib/libstr/libstr.c`'s `while (n && *a && *a == *b)` (adapted from
  musl and kept close to it; the short-circuit guards the reads). A range test with one
  `&&` (`c >= '0' && c <= '9'`) also stays, as the rule says.

**Verification (2026-12-02, standalone meson build in the sandbox).**
`meson test --suite examples`: 44 of 44 pass (each demo's C and spim asm against its
golden, plus `documented-commands`) after each batch;
`tools/check_asm_canonical.py --all`: every block passes; native `cat` and `cut` checked
by hand for `-`, an empty argument, a bad flag, a reversed, zero or unparsable range,
and no arguments; `clang-format --dry-run` clean on the changed C. The full image gate
is run before merge (`make ci-local`).

The discovery command and its before/after hit lists, and the three codemods (each run
twice to show it is idempotent), were in `tasks/adhoc/simplify-c-example-expressions/`;
they were one-shot and removed in the archive commit.
