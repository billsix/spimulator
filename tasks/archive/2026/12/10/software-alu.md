# Software ALU: the integer ALU in C, bit-level, per Patterson & Hennessy

**Done:** 2026-12-10, in the overnight batch the maintainer (William Emerison Six
<billsix@gmail.com>) authorized that day. Scope: Tiers 1–3 (integer arithmetic and
logic, shifts, multiply and divide). Tier 4 (floating point) and the bit-level explain
narration were left out by decision; each would be its own task.

## What was done

- **`src/alu.c`**: an integer ALU built from one-bit gates, following Patterson &
  Hennessy, *Computer Organization and Design* (chapter 3 and appendix A): a full adder,
  a 32-slice ripple-carry adder (`carries[33]`, overflow = carry into bit 31 XOR carry
  out), subtraction as the adder with B inverted and carry in 1, AND/OR/XOR/NOR one gate
  per bit, `slt` as the difference's sign XOR overflow, `sltu` as the borrow, a
  five-stage barrel shifter of 2-to-1 multiplexers (fill 0, or the sign bit for `sra`),
  the refined shift-and-add multiplier (64-bit product register, 32 steps), signed
  multiply by magnitudes and a 64-bit negation, the restoring divider (one quotient bit
  per step, the remainder's 33rd bit kept), and signed divide by magnitudes (remainder
  takes the dividend's sign). Always compiled.
- **`include/alu.h`**: declares the ALU and defines `arithmetic_*`, the operations
  `run.c` executes: under `SPIM_SOFTWARE_ALU` each calls the ALU; otherwise each is the
  host operator, `static inline`, so the default build pays nothing.
- **`src/run.c`**: the 34 integer opcodes (add, addi, addiu, addu, and, andi, div, divu,
  lui, madd, maddu, msub, msubu, mul, mult, multu, nor, or, ori, sll, sllv, slt, slti,
  sltiu, sltu, sra, srav, srl, srlv, sub, subu, xor, xori) call `arithmetic_*` through
  three operand helpers (`register_bits`, `sign_extended_immediate`,
  `zero_extended_immediate`) and `set_multiply_divide`. The host multiply helpers
  (`signed_multiply`, `unsigned_multiply`) and the `ckd_add`/`ckd_sub` overflow checks
  went; `madd`/`msub` are now two 32-bit adds (or subtracts) with the carry between
  them. The rewrite was done by a one-shot codemod
  (`tasks/adhoc/software-alu/route_run_through_alu.py`, removed at archive; in git
  history) (idempotent: a second run changes nothing).
- **Build**: meson option `-Dsoftware_alu=true` (default `false`) adds
  `-DSPIM_SOFTWARE_ALU=1` to the core's flags (decision 1 below).
- **Tests**: `tests/alu-check.c` (meson suite `alu`, built in every build) compares
  every ALU operation, and the `arithmetic_*` of whichever build it is, with plain C
  arithmetic on 20 edge values pairwise and 40,000 xorshift pairs (half with small
  divisors and shift amounts).
- **Image gate**: the `Dockerfile` builds spim again in `/tmp/software-alu` with the
  option on and runs the regression suite against it, always (decision 2), next to the
  sanitizer gate.

## Decisions

Answered by the maintainer on 2026-12-10 ("I'll go with your recommendations"):

1. The define is set by a meson option, `-Dsoftware_alu=true` (default `false`).
2. The image's software-ALU gate always runs; it is not behind a build arg.
3. The bit-level explain narration stays out (every port would have to follow it).
4. Scope is Tiers 1–3; floating point is a separate decision.

Taken by the agent during the work (logged for review):

- **The default path goes through `alu.h` too**, as inline host operators, rather than
  each `run.c` case carrying an `#if SPIM_SOFTWARE_ALU` with both bodies. One body per
  case, and the host and gate versions of each operation sit next to each other in one
  header. The ALU itself is compiled in every build, so the dispatch and
  designated-initializer checks (which cannot see code an `#if` leaves out) read it.
- **The host multiply moved to 64-bit C arithmetic** (`uint64_t`/`int64_t`), replacing
  upstream SPIM's 16-bit-halves "high-school" multiply. Same results (checked by
  `alu-check`); simpler to read beside the gate version.
- **Shift by a `shamt` of 32 or more still leaves `rt` unchanged**, as before (the guard
  stays in `run.c`); the variable shifts use the low five bits of `rs`, as before.
- **Branch comparisons, `clo`/`clz` and the loads' address arithmetic stay on the
  host.** They are not in the task's tiers; a later task can move address arithmetic
  onto the adder if the teaching wants it.
- **Signed multiply and divide work on magnitudes** (P&H's first description), not
  Booth's algorithm; Booth would be a change inside `alu_multiply` only.

## Verification

In the existing `spimulator` image via `make shell-exec`: the default build and
`meson test` (every suite: regression, ports, examples, alu, dispatch and
designated-initializer checks), the software-ALU build's regression suite (56 of 56,
about 5 s), and `entrypoint/format.sh`. `make ci-local` (the image build, which runs the
new gate) ran at the end of the batch.
