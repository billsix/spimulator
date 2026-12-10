# Examples: split each computed comparison operand into a named variable

**Status:** done (2026-12-10)

**Created and done:** 2026-12-10, by the agent in the overnight batch the maintainer
(William Emerison Six <billsix@gmail.com>) authorized that day, carrying decision 1 of
`tasks/archive/2026/12/10/examples-declarations-at-top-and-simple-conditions.md`. The
rule now lives in `tasks/reference/example-c-teaching-style.md`, "One operation per step
in a compound condition".

## What was done

The teaching C under `examples/src` tests a named variable wherever a comparison had a
computed operand. The AST scan (`computed_operands.py`) found 66 sites in 41 files; it
now reports 8, all left unchanged (below). 72 files changed (C and paired asm).

- **Read loops (19 files):** `split_read_loops.py` rewrote every
  `while (os_read(…) > 0)`, `while ((n = os_read(…)) > 0)` and
  `while ((c = read_char()) != -1)` to
  `while (GUARD) { x = read…; if (x <= 0) break; … }` (GUARD is `1`, or the loop's other
  test such as `line_count < n`). Ten demos gained a `long bytes_read;` local. It was
  run twice; the second run changed nothing. By hand: the `read_int_from_stdin` loops of
  `bubble-sort.c` and `bubble-sort-dynamic.c` read into a new `status`.
- **Loop tests with a per-iteration computation:** `sieve.c` (`square = i * i`) and
  `factor.c` (`square = d * d`, `remainder = n % d`) use `while (1)` with the break at
  the top, which is what their asm already did.
- **Other splits:** fizzbuzz (`remainder_15/3/5`; the asm computes all three before the
  cascade), the `bubble_sort` helper in three files (`passes`, `last`, `next`),
  `bubble-sort-dynamic.c` (`next`), nine `print_double`s (`doubled = value + value`),
  `nl.c` (`spaces`), `tac.c` (`last`, `before`; the backward scan is one loop now
  instead of a copy in each branch), `comm.c` (`room = capacity - 1`), `echo.c`
  (`next`), `tee.c` (`file_count`), `queens.c` (`column_offset`, `row_distance`).
- **Asm:** each paired `.asm` got SYMBOL TABLE rows for the new names (a `—` slot: they
  are transients in registers) and comments in the C's new terms. Only fizzbuzz's code
  changed; elsewhere the asm already computed the value first. bubble-sort's asm still
  recomputes `passes` and `last` at each test, which its table rows say.

## Left unchanged, by decision

- Constant bounds: `INPUT_MAX - 1` (`rpn-eval.c`), `LINE_MAX - 1` (`calc-eval.c`),
  `DATA_LEN` (`binary-search.c`) and the `N_CASES` casts of the three libstdlib demos. A
  constant expression is a constant to the reader, and the compiler folds it.
- `node->kind` in `calc-tree.c`: a member access reads like a plain array element.
- The musl-derived `lib/libstdlib` and `lib/libstr`, as in the parent task.

## Decisions (logged for review)

1. (The maintainer's, 2026-12-04.) A computation in a comparison goes into a named
   variable first; a name, a constant, a plain array element and a plain dereference
   stay.
2. (The agent's.) A loop whose condition reads input becomes `while (1)` with the read
   and an `if (…) break;` at the top of its body. The asm already reads at the top and
   branches out, and `while (1)` with `break` is in the course subset. Calling the read
   twice (before the loop and at the end of its body) was the alternative.
3. (The agent's.) Constant expressions and member accesses stay (above).
4. (The agent's.) The musl-derived libraries were left as written.

## Verification

Full suite (`meson test`, every suite including examples and the ports): 407 OK, 0 fail.
`tools/check_asm_canonical.py` on the 34 changed `.asm`: all PASS. Format gate
(`entrypoint/format.sh`): clean.
