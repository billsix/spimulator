# Disassembler: print zero-extended immediates as unsigned

**Status:** proposed — needs go-ahead

**Priority:** 5

**Difficulty:** 4

**Source:** `tasks/archive/2026/12/20/explain-levels-redesign.md` (plan step 12, not
done there); `tasks/reference/teaching-mode-learner-model.md`, "Not built".

## BLUF

The disassembler prints the 16-bit immediate of `andi`, `ori`, `xori` and `lui` as a
signed number, so `andi $t0, $t0, 0xff00` is listed as `andi $t0, $t0, -256`. The
machine zero-extends these immediates; the listing should print them unsigned. Done
means the C engine and the three ports print the same unsigned form, every golden is
regenerated and read, and `make ci-local` passes.

## Context

- Reproduce: a file holding `andi $t0, $t0, 0xff00`, then
  `printf 'load "FILE"\ndisasm\nexit\n' | spimulator` prints `andi $t0, $t0, -256`
  (checked 2026-12-20).
- Cause: `src/instruction.c`, the disassembler's immediate cases print
  `IMMEDIATE(instruction)` with `%d` for every I-type instruction.
- The teaching mode's narration is already right: `src/explain-views.c`
  (`describe_real`, `zero_extends_immediate`) rebuilds the instruction from its fields.
  The same four opcodes are the ones to change in the disassembler.
- **This changes output the ports must match.** The disassembly appears in `step`'s
  echo, `disasm`, `-listing`, `dump` and error messages; each port has its own
  disassembler (`port/python/`, `port/haskell/`, `port/rust/`), and the port suites
  compare them with C byte for byte (`port/README.md`, "Testing a port").
- Goldens that hold disassembly: find them with
  `git grep -lE 'andi|ori|xori|lui' -- tests examples/tests port/harness`.

## Open questions

1. Print the unsigned immediate in (a) decimal (`andi $t0, $t0, 65280`) or (b) hex
   (`andi $t0, $t0, 0xff00`)? The narration prints `lui`'s in hex and the others in
   decimal. Recommendation: (b) for all four, since these operands are bit masks.
