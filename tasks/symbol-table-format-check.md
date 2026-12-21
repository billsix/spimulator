# Check the SYMBOL TABLE comment blocks the teaching mode reads

**Status:** in progress (go-ahead 2026-12-21, William Emerison Six <billsix@gmail.com>,
in the `engine-ports-teaching-mode` batch)

**Priority:** 5

**Difficulty:** 3

**Created:** 2026-12-21 (William Emerison Six <billsix@gmail.com>)

**Source:** "Not done" in `tasks/archive/2026/12/20/explain-levels-redesign.md`;
decision 4 of `tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`.

## BLUF

The teaching mode names a load or store's memory by the C variable a demo's SYMBOL
TABLE comment block gives for it (`t0 = i;` for `lw $t0, -8($fp)`). The block is
therefore input the simulator parses, but nothing checks its format, so a malformed row
only shows up as a wrong or missing name in the narration. Done means a tool checks
every SYMBOL TABLE block in the repo against the format the narration parses, a meson
test runs it, and every block passes.

## Context

- The format: `tasks/reference/mips-asm-teaching-style.md`, "The SYMBOL TABLE (one per
  routine)". The parse: `src/explain-source.c` (`explain_source_register`: a comment
  line containing `SYMBOL TABLE (routine:` opens a block, each `|`-separated row gives
  the name in its first column and the location in its second, a blank line or a
  full-width rule closes it; `add_symbol_row` keeps a row whose location is storage).
- `tools/check_asm_canonical.py` checks the demos' `#CANONICAL` blocks against a real
  run; no gate runs it (it needs the examples built). The design asked that it check
  the SYMBOL TABLE too.

## Plan

1. Add the check to `tools/check_asm_canonical.py` as its own mode, `--symbol-tables`
   (no simulator run), over every tracked `.s`/`.asm` file: the routine named in the
   marker is a label the file defines; each row has six `|`-separated fields; the
   location is a dash (lives in a register), base + offset (`-8($fp)`, `4($sp)`), or a
   label the file defines, optionally plus a constant; no routine names one location
   twice.
2. Fix what it finds in the demos.
3. Register it as a meson test in the `regression` suite.
4. Update the reference docs ("Not built" in `tasks/reference/teaching-mode-learner-model.md`).
