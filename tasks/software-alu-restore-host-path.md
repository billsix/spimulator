# Software ALU: the default build runs the pre-ALU host code again

**Status:** proposed — needs go-ahead (open question below)

**Priority:** 3

**Difficulty:** 4

**Created:** 2026-12-11 (William Emerison Six <billsix@gmail.com>).

**Related:** `tasks/alu-ifdef-inside-each-function.md`,
`tasks/software-alu-regular-functions.md` (both reshape `include/alu.h`; suggested order
below), `tasks/archive/2026/12/10/software-alu.md` (the work this revisits).

## BLUF

The software-ALU commit (`bef86878`, "Bit-level software ALU, off by default, tested in
the image build") also rewrote the default build's integer instructions. Put the default
(`SPIM_SOFTWARE_ALU` off) back to the code it had before that commit: the `ckd_add` /
`ckd_sub` overflow checks and upstream SPIM's `signed_multiply` / `unsigned_multiply`.
The software-ALU build stays as it is. Done = with the option off, the integer opcodes
compute the way `bef86878^:src/run.c` did; both builds pass `meson test` and the image's
software-ALU gate.

## Context

- **What `bef86878` changed in the default path** (its done-record, "Decisions taken by
  the agent"): every integer opcode in `src/run.c` calls an `arithmetic_*` function from
  `include/alu.h`, whose non-ALU branch is a `static inline` host operator; the host
  multiply moved to 64-bit C arithmetic, replacing upstream's 16-bit halves; `ckd_add` /
  `ckd_sub` went; `madd` / `msub` became two 32-bit adds with the carry between them.
  The maintainer wants the old default back (2026-12-11).
- **The old code:** `git show bef86878^:src/run.c` (`signed_multiply`,
  `unsigned_multiply`, and the `ckd_add` / `ckd_sub` calls in the add, addi, sub cases).
  `git show bef86878 -- src/run.c` is the 494-line diff to read first.
- **Conventions that apply:** `#ifdef` inside each function's body
  (github.com/billsix/runClaudeInContainer `tasks/c-ifdef-inside-each-function.md`,
  being added to its `c-coding-standard.md`).

## Plan

1. Read the `run.c` diff and list, per opcode, the old body and the new one.
2. Restore the old body as the default per question 1, keeping the ALU call under
   `#ifdef SPIM_SOFTWARE_ALU`.
3. Gates: `meson test` in both builds, `tests/alu-check.c`, `entrypoint/format.sh`, then
   `make ci-local` (it builds the image, which runs the software-ALU gate).

Suggested order with the related tasks: this one, then `alu-ifdef-inside-each-function`,
then `software-alu-regular-functions` (the last two may end up as one change).

## Open questions

1. Where does the old code go? (a) Inside each `arithmetic_*` function's `#else` branch,
   so `run.c` keeps one call per opcode and the overflow test reads `ckd_add` inside
   `arithmetic_add`; or (b) back in each `run.c` case verbatim, with an
   `#ifdef SPIM_SOFTWARE_ALU` around the ALU call in each case, and the `arithmetic_*`
   layer kept only for the ALU. Recommend (a): one body per opcode in `run.c`, and the
   two versions of each operation side by side, which is what the `#ifdef`-per-body rule
   asks for.
