# A reference doc for the intro C subset (from apue), and the software ALU written in it

**Created and completed:** 2026-12-11 (William Emerison Six <billsix@gmail.com> asked
for it and answered its questions; the agent did it in the overnight batch on branch
`software-alu-followups`). **Next:** `tasks/software-alu-closer-to-book-diagrams.md`.

## What was done

- **`tasks/reference/teaching-c-subset.md`** states the subset, nine rules each with its
  source in github.com/billsix/apue: its `CLAUDE.md` ("Modernize to modern C (C23)",
  "Teaching style — flatten nested expressions", commented includes), its
  `tasks/reference/teaching-flatten-expressions.md`, and the example programs
  `apue.3e/intro/mycat.c`, `intro/shell1.c`, `fileio/seek.c` and `proc/pracct.c`. Three
  rules came from reading the programs rather than the docs: every `if` and loop body is
  braced (none unbraced in `intro/`, `fileio/`, `stdio/`), a non-`bool` test is an
  explicit comparison, and `?:` appears only as a whole argument choosing between two
  plain values. The doc also records where the ALU differs from apue (two-space Google
  formatting, the `#ifdef` inside each `arithmetic_*` body) and from this repo's
  `examples/` (locals at first use, not at the top).
- **`src/alu.c` rewritten in that subset**, behaviour unchanged: the full adder,
  multiplexer, adder's overflow, barrel shifter, multiplier, divider and signed
  operations name each intermediate (`a_xor_b`, `carry_into_sign`, `divisor_fits`,
  `multiplicand_magnitude`, …); nested `?:` became named magnitudes and an `if` before
  the return; every body is braced; each `#include` in `src/alu.c` and `include/alu.h`
  says what it is for. The `bitwise` helper still takes a gate as a function pointer
  (decision 3).
- `CLAUDE.md`'s ALU entry points at the reference doc.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-11)

1. Locals are declared where they are first used, not at the top of the function.
2. Heavily nested expressions are pulled out into named locals.
3. Function pointers are fine and stay.
4. The reference doc covers the software ALU only.
5. The doc lives in this repo and cites apue by its GitHub URL.

## Verification

Both builds (default, and `-Dsoftware_alu=true`) passed
`meson test --suite alu --suite regression` in the `spimulator` image, with the
hand-written edge cases of `tasks/archive/2026/12/11/software-alu-edge-case-tests.md` in
`alu-check`; `entrypoint/format.sh` passed (clang-format rewrapped a few lines).
`make ci-local` runs once at the end of the batch.
