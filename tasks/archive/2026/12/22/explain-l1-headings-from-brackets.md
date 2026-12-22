# Teaching mode L1: use a bracket's C statement as a heading

**Completed:** 2026-12-22, on branch `asm-c-agreement-and-l1-headings` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-22, away batch).

**Source:** `tasks/archive/2026/12/21/asm-procedure-symbol-tables-and-brackets.md`,
decision 6.

The example asm marks each multi-instruction C statement with a bracket (`# -.  i = 0` …
`# -'`), but the teaching mode's L1 view took its group headings only from full-line
comments.

## Decision (William Emerison Six <billsix@gmail.com>, 2026-12-22)

In addition: the bracket's C statement became a heading for its instructions, and
full-line comments stayed as the larger-step headings.

## What was done

- `src/explain-source.c` reads the brackets while it scans a file: for each instruction
  line, the `#` comment after the code (a `#` in a quoted character or string is not
  one), then its mark. `-.` opens a bracket and keeps the trimmed text after it as the
  statement; `|` and `-'` keep the line in the open bracket, and `-'` closes it. While
  the statement has an unclosed parenthesis (counted outside quotes), the text after
  each later mark is appended with one space, so `fd = (int)os_open(argv[1],` and
  `OS_O_RDONLY, 0);` read as one statement. A blank line, a full-line comment, a label,
  a directive, or an instruction with no mark ends a bracket. Each line records the `-.`
  line of its bracket; that line's record holds the text. `explain_source_statement` (in
  `include/explain-source.h`) returns both.
- `src/explain-views.c` (`say_c_view`) prints the statement, indented two spaces, above
  the first instruction of the bracket that runs, after the label and the full-line
  heading. It is skipped when it says the same as the heading (the test programs and
  some demos write both), and shown again whenever the heading is (a new group, a loop
  pass, another routine, after an interruption). The L1 preamble gained "A C statement
  that takes several instructions is shown, indented, above them."
- The three ports do the same: `port/python/spimulator_py/explain_source.py`
  (`statement`) and `explain_views.py`; `port/rust/src/explain_source.rs`
  (`SourceFiles::statement`) and `explain_views.rs`; `port/haskell/src/ExplainSource.hs`
  (`sourceStatement`, the texts kept in `sourceFileStatements`), `ExplainTypes.hs` and
  `ExplainViews.hs`. Each has a doctest or doc example for the reader.
- Tests: `tests/tt.explain_brackets.s` covers a bracket under a different heading, one
  equal to its heading, a statement continued while a parenthesis is open (with a `(`
  inside quotes), an unmarked instruction after a bracket, a `#` in a quoted character,
  and a loop pass; its golden is `tests/tt.explain_views.brackets.expected`
  (`tests/explain-views.list`), and `port/harness/corpus.txt` runs it through every port
  (`explain_brackets`). `tests/gen-explain-goldens.sh` regenerated the goldens; the
  three existing L1 goldens changed only in the preamble.
- Docs: `tasks/reference/teaching-mode-learner-model.md` ("L1, the C view" and the
  testing contract), `tasks/reference/mips-asm-teaching-style.md` (the brackets are read
  by the narration), `Documentation/spimulator.1`, the pgu examples appendix
  (`pgu/docs/source/examplesap.rst`) and `CLAUDE.md`.

## Verification

- All meson suites passed in the container (433 tests: regression, examples, alu, and
  port-python, port-haskell and port-rust, each with the harness's case, whole-tree and
  REPL comparisons against the C engine), after one round of fixes found by them (a ruff
  format change and a Haskell doctest's expected value).
- The new L1 output was read on `examples/src/transforms/rev/rev.asm` and on
  `tests/tt.explain_brackets.s`.
- `make ci-local` passed at the end of the branch (both jobs).

## Found, not changed

- An instruction with a plain one-line comment right after a bracket (`rev.asm`'s
  `bne $a0, $t0, read_setup  # if (argc == 2)`) is printed under the bracket's indented
  statement with nothing of its own, so it can read as part of it. Only brackets were in
  scope; a one-line statement comment is not shown.
- `tasks/reference/teaching-mode-learner-model.md` ("Not built") says a row written
  `buf (.data)` is read as `buf(.data)` and matches no operand; the C engine and the
  ports now drop the `(.data)` suffix (`add_symbol_row`), so the note looks stale. It
  was left for a separate check.
