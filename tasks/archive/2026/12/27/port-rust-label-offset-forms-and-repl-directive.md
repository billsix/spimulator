# Three inputs seen to fail in the Rust port: all four engines agree

**Completed:** 2026-12-27, on branch `ten-task-batch-2026-12-27`.

**Asked for by:** William Emerison Six <billsix@gmail.com> (go-ahead 2026-12-27; the
reports came from writing the Rust port's doc-comment examples).

## The question

Three inputs failed in the Rust port. None had been run through the C engine or the
other ports, so each might have been a Rust-only difference.

## The answer: none is

Run on 2026-12-27 in the project's image, each engine with
`-exception_file src/exceptions.s`:

| Input | C | Python | Haskell | Rust |
| -- | -- | -- | -- | -- |
| `addiu $t0, $t1, size-4` | "Extra tokens after instruction", exit 2 | same | same | same |
| `lw $t0, 4+table` | "Expected integer after '+'", exit 2 | same | same | same |
| `.word 1` at the prompt | "Unknown spim command" | same | same | same |

The Rust port mirrors the C engine in all three, so no engine was changed.

## What was done

- **A case for each in the harness**, so a port that starts to differ is caught:
  `label_minus_no_space` and `value_plus_label` in `port/harness/corpus.txt`
  (`tests/tt.label_minus_no_space.s`, `tests/tt.value_plus_label.s`), and the prompt
  session `port/harness/repl_corpus/directive_line.in` (a directive, `.text`, and two
  `. instruction` lines that do assemble).
- **The unreachable branch is marked, not deleted.** `parse_address`'s `ABS_ADDR '+' ID`
  branch is never taken in C either, because `parse_absolute_address` takes the `+`
  first. A comment says so in `src/parser.c` and in each port's copy
  (`port/python/spimulator_py/parser.py`, `port/haskell/src/Parser.hs`,
  `port/rust/src/parser.rs`). The Haskell doc comment listed `n+label` among the
  accepted forms; that is corrected.
- **Whether the C grammar should accept these** is a separate decision, written up as
  `tasks/label-offset-forms-and-repl-directives-in-the-grammar.md` with a recommendation
  for each.

## Checks

- `meson test`: all passed, the three ports' `compare` and prompt-session comparisons
  with the new cases among them.
