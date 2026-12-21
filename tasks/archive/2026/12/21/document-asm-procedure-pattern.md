# Write down the procedure, symbol-table and bracket pattern for all example asm

**Completed:** 2026-12-21 (William Emerison Six <billsix@gmail.com>, 2026-12-21: "Per
the previous task, make a reference doc or update claw.md to reflect the fact that all
of the assembly made in this project for the examples should follow this pattern".)

## What was done

- `tasks/reference/mips-asm-teaching-style.md`, section "One procedure per C function,
  mirroring the C", states the rule for every example `.asm` with a C original. That
  includes new demos and the exempt deliberate-lesson demos. Only the asm-only Forth
  ladder, which has no C to mirror, is outside it.
  - The section uses the converted bubble-sort-1-fixed.asm as its before/after example.
- `CLAUDE.md`'s Conventions paragraph on the asm style says the same in one sentence and
  points at that section.
- The rule is enforced by `tools/check_asm_canonical.py --symbol-tables` (meson
  `symbol_tables`); see
  `tasks/archive/2026/12/21/asm-procedure-symbol-tables-and-brackets.md`.

## Decisions (agent, 2026-12-21, away)

1. Both, not either. The reference doc holds the rule and the example, since it is
   already the style reference for example asm. `CLAUDE.md`, which every session reads,
   gets one line pointing at it. ("claw.md" was read as `CLAUDE.md`.)
