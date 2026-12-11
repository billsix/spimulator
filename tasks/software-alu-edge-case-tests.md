# Software ALU: edge-case unit tests that gate the image build

**Created and completed:** 2026-12-11 (William Emerison Six <billsix@gmail.com> asked
for it and answered its question; the agent did it in the overnight batch on branch
`software-alu-followups`).

## What was done

- **`tests/alu-check.c` gained named cases with hand-written expected results**
  (`check_named_cases`, run before the comparison with C arithmetic), each checked on
  the bit-level `alu_*` function and on the `arithmetic_*` function `run.c` calls:
  - add: `0x7fffffff + 1` and `0x80000000 + 0x80000000` overflow, their neighbours do
    not, `-1 + 1` carries without overflow, and `addu`'s wrap; with a carry in,
    `-1 + INT_MIN + 1` is in range though `-1 + INT_MIN` alone overflows;
  - sub: `0x80000000 - 1` and `0x7fffffff - (-1)` overflow, with the carry out read as
    "no borrow";
  - `slt` when `a - b` overflows, `sltu` across the sign bit;
  - shifts by 0, 31 and 32 (the low five bits), `sra` of negative values;
  - 64-bit products at the extremes (`INT_MIN * -1`, `2^62`, `(2^31 - 1)^2`,
    `INT_MAX * INT_MIN`, unsigned `0xffffffff^2`);
  - divides truncating toward zero with the remainder taking the dividend's sign;
  - the divides MIPS leaves undefined (`INT_MIN / -1`, and zero divisors), pinned to
    what the restoring divider returns (quotient all ones, remainder the dividend, with
    the signed sign fix-ups). The host has no defined result for these, so their
    `arithmetic_*` versions are checked only in the software-ALU build.
- **The `Dockerfile`'s software-ALU gate** now builds `alu-check` as well as
  `spimulator` with `-Dsoftware_alu=true` and runs the `alu` suite after the regression
  suite, so a wrong software-ALU result fails `make image`. `CLAUDE.md`'s gate
  description says so.

## Decision (William Emerison Six <billsix@gmail.com>, 2026-12-11)

The hand-written cases go in `tests/alu-check.c`, next to the comparison with host
arithmetic, not in a new file.

## Verification

- Both builds passed the `alu` and `regression` suites with the new cases.
- **The gate was proved once:** with `arithmetic_nor`'s software-ALU branch changed to
  call `alu_or`, `make image MINIMAL_IMAGE=1` passed the default build's full suite and
  then failed at the software-ALU step: `alu_check` reported 40,400 mismatches (and five
  regression cases failed too). The break was reverted and both builds passed again.
- `entrypoint/format.sh` passed. `make ci-local` runs once at the end of the batch.
