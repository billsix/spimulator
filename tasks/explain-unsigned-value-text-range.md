# Teaching mode: an unsigned comparison prints a large value in decimal

**Status:** proposed — needs go-ahead

**Priority:** 7

**Difficulty:** 2

**Created:** 2026-12-21 (William Emerison Six <billsix@gmail.com>)

**Source:** found by the agent porting the teaching mode to Haskell
(`tasks/archive/2026/12/21/engine-ports-teaching-mode.md`), confirmed in C.

## BLUF

`value_text` in `src/explain-c.c` picks hex or decimal by the value's signed range
(below -32768 or above 65535 is hex) before it looks at `is_unsigned`. So in an unsigned
branch (`bltu`, `bgeu`, ...) a register holding -1 prints as `4294967295`, while one
holding 70000 prints as `0x00011170`: the larger number comes out in decimal. Done means
an unsigned value is tested against the range as unsigned (a value above 65535 is hex),
in C and all three ports, with a regression check.

## Context

- `src/explain-c.c`, `value_text`; its callers in `branch_condition`.
- The ports mirror it: `port/python/spimulator_py/explain_c.py`,
  `port/haskell/src/ExplainC.hs`, `port/rust/src/explain_c.rs`. A C behavior change must
  be made in every port, or the port suites fail.
- No golden records an unsigned branch on a negative value today; check with
  `tests/gen-explain-goldens.sh` after the change (the diff should be empty or only the
  intended lines).

## Plan

1. In C, when `is_unsigned`, compare `(uint32_t)value > 65535` for the hex case.
2. Add a check to `explain_flags` or `explain_branch_targets` (a `bltu` with -1).
3. Make the same change in each port; run the port suites.

## Open questions

None.
