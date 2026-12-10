# AST column tracking

**Done:** 2026-12-10, in the overnight batch the maintainer (William Emerison Six
<billsix@gmail.com>) authorized that day.

## What was done

Every AST node now carries the 1-based columns of its statement on its source line,
`column_begin` (the first character) and `column_end` (just past the last). `-print-ast`
prints `[line N, col B-E]` and `-print-ast-json` adds `"col_begin"` and `"col_end"`
after `"source_line"`, in the C engine and in the Python, Haskell and Rust ports alike.
How it works is in `tasks/reference/parser-ast-emit.md` ("Source-line annotations under
deferred emit").

- **Scanner.** Each scanned token records the columns it spans. `scanner_advance` keeps
  the column of the statement's first token and the end of the last token taken. A
  statement starts at a line and again after a label definition
  (`scanner_start_statement`, called where the label node is appended), so
  `done: jr $ra` gives the label `1-6` and `jr` `7-13`.
- **Nodes.** `new_node` takes the begin column; `ast_append` sets the end, since every
  operand has been read when a node is appended. The `FILE` node is `0-0`.
- **Pseudo-ops (§7 of the plan, answered 2026-12-10 by the maintainer, who took the
  agent's recommendation):** the instructions a pseudo-op expands into copy the
  pseudo-op's range; they have no source text of their own.
- **Tests.** `ast_lines` (`tests/tt.ast_lines.s`, which gained the line
  `done: jr $ra`) checks the columns of `syscall`, `addi`, the label and the instruction
  after it, in both printers; `show_expansion` checks that `li` and `la`'s children carry
  the pseudo-op's range. Both run against every port. The port harness's whole-tree
  `-print-ast`/`-print-ast-json` comparisons with C passed unchanged.

## Decisions taken without the maintainer (logged for review)

- **Statement granularity, not per operand.** The plan had each `parse_*` function
  extend `col_end` after its last operand; taking the end at `ast_append` gives the same
  range with one assignment, and covers data directives and labels. Per-operand spans
  (the plan's "pseudo-op visualization" reason) would need a column on each operand,
  which no node has; left for a later task if a teaching surface wants it.
- **The JSON field names are the plan's `col_begin`/`col_end`;** the C struct members
  are spelled out (`column_begin`/`column_end`), as the core's naming glossary asks.
- **Trailing comments are outside the range** (the scanner never returns them as
  tokens).

## Verification

In the existing `spimulator` image, via `make shell-exec`: the C engine and both
compiled ports rebuilt, `meson test` 393 of 393 (regression, port-python, port-haskell,
port-rust, examples; the four `ast_lines` cases failed once on a line shift from an added
comment line, fixed by rewording the comment), and `entrypoint/format.sh` clean.
`clang-tidy` (`lint.sh`, not a CI gate) was not run. The image build (`make ci-local`)
runs once at the end of the batch.
