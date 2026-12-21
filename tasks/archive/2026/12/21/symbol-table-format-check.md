# Check the SYMBOL TABLE comment blocks the teaching mode reads

**Completed:** 2026-12-21, on branch `engine-ports-teaching-mode` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21).

**Source:** "Not done" in `tasks/archive/2026/12/20/explain-levels-redesign.md`;
decision 4 of `tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`.

The teaching mode names a load or store's memory by the C variable a demo's SYMBOL TABLE
gives it, so the table is input the simulator parses. Nothing checked its format.

## What was done

- `tools/check_asm_canonical.py --symbol-tables` checks every SYMBOL TABLE block in the
  repository's `.s` and `.asm` files (found by walking the tree, since the image build
  has no `.git`), without running the simulator. The rules are in its docstring and in
  `tasks/reference/mips-asm-teaching-style.md` ("The SYMBOL TABLE"). It has a doctest.
- The meson test `symbol_tables` (suite `regression`) runs it, so `make image` gates it.
- The first run found 141 problems in 220 files. Most came from the checker reading too
  strictly, and were settled by widening what it accepts:
  - the `#CANONICAL` block's quoted output (`#  | a`), which sits inside an open table
    after a short blank comment, and continuation rows, both with an empty name;
  - a `|` inside the notes column (`O_WRONLY|O_CREAT`);
  - `LABEL (.data)`, the demos' usual way to write a data label;
  - groups of labels (`.data`, `line* (.data)`) and an array's slots (`-60..-32($fp)`),
    which the narration does not name.
- Twelve demo rows were wrong and were fixed: eight `open_file` rows put `(a branch)` in
  `memory addr` (moved to `register`); `factorial`'s `ptr` named `&digitsBuf[..]` as its
  address though it lives in `$t2` (now `—`); `base64`'s `b0,b1,b2` row with
  `-24/-28/-32` became three rows; `bsearch-demo`'s `data/keys` row now says `.data`.
  None of these changed what a demo prints.

## Found, not changed

- The narration reads `buf (.data)` as the location `buf(.data)`, which no operand
  matches, so a data label is shown by its own name, never by a different C name. This
  is recorded in `tasks/reference/teaching-mode-learner-model.md` ("Not built").
- Some routines (`linear_search`, `binary_search` in `binary-search.asm`) have a prose
  SYMBOL TABLE with no rows; the narration names nothing in them. The checker accepts
  prose.

## Verification

The checker reports 0 problems in 223 files; its doctest and ruff pass. The meson test
ran in the batch's final `make ci-local` (recorded in
`tasks/archive/2026/12/21/engine-ports-teaching-mode.md`).
