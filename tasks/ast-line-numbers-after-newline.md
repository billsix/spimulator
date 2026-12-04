# AST nodes get the next line's number when their last operand ends the line

**Created:** 2026-11-11 (William Emerison Six <billsix@gmail.com>). **Done:**
2026-12-04, overnight batch, branch `overnight-2026-12-04` (go-ahead: William Emerison
Six <billsix@gmail.com>, 2026-12-04).

**Source:** conversation, 2026-11-11 (found during the session-end sweep, while
refreshing `examples/TEACHING-ASSEMBLER-INTERNALS.md`)

## What was wrong

An instruction with no operands, or one whose last operand is an expression, is recorded
in the AST with the line number of the line after it, because the parser reads `line_no`
after the scanner has consumed the newline.

## Context

- Repro (`-print-ast`, any engine):

  ```
  	.text
  main:
  	syscall            # line 3, reported [line 4]
  	addi $a0, $0, 0    # line 4, reported [line 5]
  	jr $ra             # line 5, reported [line 5] (right)
  ```

- The same slip was fixed for error messages in the 2026-11-11 batch: the parser
  captures `line_no` before parsing the operands (`check_immediate_range`'s `line`
  parameter, and `parse_error_on_line` in `src/parser.c`;
  `tasks/archive/2026/11/11/c-undefined-behavior-fixes-then-ports.md`). The AST node
  constructors (`new_node` in `src/ast.c`, called from the parser's `emit_*` helpers)
  still read the live `line_no`.

- A pseudo-op's children already take the pseudo-op's line
  (`tasks/archive/2026/11/11/explain-mode-correctness-bugs.md`), which is why `li`/`la`
  print the right number while a following `syscall` doesn't.

- What the line feeds: the `[line N]` of `-print-ast`/`-show-expansion`, `source_line`
  in `-print-ast-json`, `-listing` events, the `; N:` source annotation in listings and
  the teaching mode, and emit-time error messages. The goldens
  (`tests/golden.ast_parity*.txt`, `tests/tt.explain.expected`) will change.

- Every port copies the C behavior today, so each needs the same change (`CLAUDE.md`).

## What was done

- **C:** `scanner_start_line()` (called by `parse_file` before each statement) records
  `statement_line_no = line_no` (`src/scanner.c`, declared in `include/scanner.h`), and
  `new_node` (`src/ast.c`) stamps nodes with it instead of the live `line_no`. The
  source text needed no change: its snapshot is taken at the statement's first token, so
  it was already right.
- **Ports:** the same in Python (`scanner.statement_line_no`, read by `ast_nodes.make`),
  Rust (`Scanner::statement_line_no`, read by `Parser::node`) and Haskell
  (`scanStateStatementLineNo`, `statementLineNo`, read by `makeNode`).
- **Regression case `ast_lines`** (`tests/tt.ast_lines.s`, `meson.build`,
  `tests/run-test.sh`): `syscall` and `addi $a0, $0, 0` must be lines 6 and 7 in both
  `-print-ast` and `-print-ast-json`; two `port/harness/corpus.txt` rows compare the
  ports' output with C's. Before the fix C printed 7 and 8.
- **No golden changed.** `tests/golden.ast_parity*.txt` strip the `; N:` annotations,
  and the listings' `; N:` and `tests/tt.explain.expected` take the source text's own
  number, which was already right. All 56 regression cases passed with the C fix.
- **`examples/TEACHING-ASSEMBLER-INTERNALS.md`:** the `-print-ast`, `-show-expansion`
  and `-listing` samples are real runs again and the note about this bug is gone. The
  `-listing` command gained `-assemble`: without it spim went on to run the program
  under `-noexception` and crashed after the listing. The prose saying the `.data`
  string is emitted first is corrected (events come in source order, and `la`'s two
  words are patched by `fres` events once `msg` is defined).
- Found while refreshing that sample: each `text` event of `-listing` spills its hex
  word onto a second line; filed as
  `tasks/listing-text-event-splits-across-two-lines.md`.
- **Gate:** `make image` (2026-12-04, this branch, with the paired-single removal before
  it): 393 tests passed across every meson suite, the three ports included, and the 56
  regression cases passed again under UBSan and under ASan.
- `tasks/reference/parser-ast-emit.md` records the per-node line; `tasks/README.md`
  drops this task and the paired-single one from its ordering notes.
