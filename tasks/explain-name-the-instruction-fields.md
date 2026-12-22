# Teaching mode: say what rs, rt and the other instruction fields are

**Status:** proposed — needs go-ahead

**Priority:** 3

**Difficulty:** 3

**Created:** 2026-12-22 (William Emerison Six <billsix@gmail.com>)

## BLUF

The encoding view labels fields `rs`, `rt`, `rd` and so on, and never says what the
names mean. Explain each one the first time it appears, as the teaching mode does for
other terms. Done means every field name and abbreviation the teaching mode prints is
explained at or before its first use, in C and all three ports.

## Context

- Running `print1through10.asm` with `-explain=3` prints a bit layout whose columns are
  `opcode`, `rs`, `rt` and `immediate`, with only `= $sp` under `rs` and `rt`. Nothing
  above it defines them (seen 2026-12-22).
- The definitions come from the `glossary` table in `src/explain-views.c`, printed as
  `new here`. The boxes are drawn in `src/explain.c`, whose prose for
  pseudo-instructions also says `$rs` and `$rt`.
- `tests/explain-glossary.tsv` records the level that introduces each term, and a test
  checks the narration against it.
- `tasks/reference/teaching-mode-learner-model.md`: the fields belong to knowledge state
  K4, the encoding view, so they are explained there and not at level 1 or 2.

**Meanings to teach:** `rs`, the first source register; `rt`, the second source register
in an R-type instruction, but the *destination* of a load or an immediate instruction;
`rd`, the destination register of an R-type instruction; `shamt`, the shift amount;
`funct`, which operation an R-type instruction is; `opcode`; `immediate`; and the 26-bit
jump `target`. The change in `rt`'s role is what confuses people, so say it for the
instruction at hand ("here `rt` is the destination").

## Plan

- [ ] List every field name and abbreviation the teaching mode can print, including
  `$at`, `HI`/`LO`, `PC`, `COD` and the coprocessor fields, and which have no
  explanation.
- [ ] Add the missing ones to the glossary and to `tests/explain-glossary.tsv`.
- [ ] Under the box, say each register field's role in this instruction.
- [ ] Regenerate the goldens with `tests/gen-explain-goldens.sh`, read the diff, and
  make the same change in the Python, Haskell and Rust ports.
- [ ] Update the learner-model doc.

## Verification

The `explain_*` tests and each port's suite pass.

## Open questions

None.
