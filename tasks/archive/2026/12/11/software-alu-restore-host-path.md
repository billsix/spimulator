# Software ALU: the default build runs the pre-ALU host code again

**Created and completed:** 2026-12-11 (William Emerison Six <billsix@gmail.com> asked
for it; the agent did it in the overnight batch on branch `software-alu-followups`).

**Related:** `tasks/archive/2026/12/11/alu-ifdef-inside-each-function.md`,
`tasks/archive/2026/12/11/software-alu-regular-functions.md` (both reshaped
`include/alu.h` afterwards), `tasks/archive/2026/12/10/software-alu.md` (the work this
revisited).

## What was done

The software-ALU commit (`bef86878`) had also rewritten the default build's integer
arithmetic (64-bit host multiply, no `ckd_add` / `ckd_sub`). The default
(`SPIM_SOFTWARE_ALU` off) now runs the code `bef86878^:src/run.c` had, placed in each
`arithmetic_*` function's `#else` branch in `include/alu.h` (the maintainer's option
(a), "inside": `run.c` keeps one call per opcode):

- `arithmetic_add` / `arithmetic_subtract` (add, addi, sub): the `ckd_add` / `ckd_sub`
  overflow checks.
- `arithmetic_add_with_carry` / `arithmetic_subtract_with_carry`: two `ckd_add` /
  `ckd_sub` steps; signed overflow is "exactly one step overflowed".
- `arithmetic_multiply_unsigned`: upstream SPIM's 16-bit-halves multiply.
- `arithmetic_multiply`: upstream's negate-the-magnitudes signed multiply, all negations
  unsigned.
- The bitwise, compare, shift and divide branches were already the host operators and
  stayed.

The software-ALU branch is unchanged.

## Decisions taken by the agent

- **`madd` / `msub` keep the two-adds-with-carry shape in `run.c`.** The old code added
  the low words inline and compared for the carry. Option (a) keeps `run.c` to one
  `arithmetic_*` call per step, and the host `arithmetic_add_with_carry` is now
  `ckd_add` code, so the bits are the same.
- `<stdckdint.h>` moved from `run.c`'s old includes to `include/alu.h`.

## Verification

- Both builds (default, and `-Dsoftware_alu=true`) compiled and passed
  `meson test --suite alu --suite regression`, 60 of 60 each, in the `spimulator` image
  (`make shell-exec`). `tests/alu-check.c` compares `arithmetic_*` against the bit-level
  ALU, so the default build's run checked the restored host code against the gates.
- `entrypoint/format.sh` passed. `make ci-local` runs once at the end of the batch.
