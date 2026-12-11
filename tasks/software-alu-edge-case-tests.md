# Software ALU: edge-case unit tests that gate the image build

**Status:** proposed — needs go-ahead (open question below)

**Priority:** 3

**Difficulty:** 3

**Created:** 2026-12-11 (William Emerison Six <billsix@gmail.com>).

## BLUF

Add unit tests for the software ALU's edge cases (signed overflow and the rest below),
each with its expected result written out by hand, and run them against the software-ALU
build in the `Dockerfile`, so a failure fails the image build. Done = the tests exist,
run in the image build's software-ALU gate, and a deliberately broken ALU operation
makes `make image` fail (checked once, then reverted).

## Context

- **What exists already** (`tasks/archive/2026/12/10/software-alu.md`):
  `tests/alu-check.c`, meson suite `alu`, compares every `alu_*` operation with plain C
  arithmetic on 20 edge values pairwise (including `0x7fffffff`, `0x80000000`,
  `0xffffffff`) and 40,000 pseudo-random pairs. The image runs it through `meson test`
  in the default build (`Dockerfile`, "Execute the full test suite"). The software-ALU
  gate in the `Dockerfile` ("Software-ALU gate, always on") builds with
  `-Dsoftware_alu=true` and runs only the **regression** suite.
- **What is missing:** named cases with hand-written expected values (the existing test
  takes its expected values from the host's C arithmetic, so it shows the ALU agrees
  with C but not that either is right on a case), and running the unit tests against the
  software-ALU build.
- **Cases to cover:** add and sub overflow (`0x7fffffff + 1`, `0x80000000 - 1`, and
  their no-overflow neighbours, with carry out and overflow flags), `addu` wrapping
  without a flag, `slt` when the subtraction overflows, `sltu` across the sign bit,
  shifts by 0 and 31, `sra` of a negative value, multiply of `0x80000000 * -1` and the
  full 64-bit products at the extremes, divide of `INT_MIN / -1`, the remainder's sign,
  and divide by zero (what the ALU returns, as MIPS leaves it undefined).

## Plan

1. Write the cases per question 1.
2. In the `Dockerfile`'s software-ALU gate, run `meson test --suite alu` (and the new
   suite, if separate) after the regression suite.
3. Prove the gate: break one operation, watch `make image` fail, revert.
4. Gates: `meson test` in both builds, `entrypoint/format.sh`, `make ci-local`.

## Open questions

1. A new test file with a table of hand-written cases (operation, operands, expected
   result and flags), or new cases added to `tests/alu-check.c`? Recommend a new file,
   `tests/alu-edge-cases.c`: it reads as a list of facts a student can check against the
   book, and stays independent of the host-arithmetic comparison.
