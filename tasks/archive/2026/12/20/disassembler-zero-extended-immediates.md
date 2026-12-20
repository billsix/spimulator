# Disassembler: zero-extended immediates printed in hex

**Completed:** 2026-12-20, on branch `explain-teach-focus-and-c-anchor`.

**Source:** `tasks/archive/2026/12/20/explain-levels-redesign.md` (plan step 12, not
done there).

The disassembler printed every 16-bit immediate as a signed decimal number, so
`andi $t0, $t0, 0xff00` was listed as `andi $t0, $t0, -256`. The machine zero-extends
the immediate of `lui`, `andi`, `ori` and `xori`: it is a bit pattern, not a count.

## Decision

Hex for all four opcodes (William Emerison Six <billsix@gmail.com>, 2026-12-20), chosen
over unsigned decimal because these immediates are masks and address halves.

## What changed

- The four opcodes print `0x%x` of the low 16 bits: `andi $t0, $t0, 0xff00`,
  `lui $at, 0x1001`, and also `ori $v0, $r0, 0x4` where `li $v0, 4` assembles to `ori`.
  Every other immediate (`addi`, `addiu`, `slti`, `sltiu`, the traps) stays signed
  decimal.
- This shows wherever an instruction is disassembled: `step`'s echo, `disasm`,
  `-listing`, `-dump` and error messages. The teaching mode's narration was already
  right and is unchanged (its goldens did not change).
- C: `src/instruction.c`. Ports: `port/python/spimulator_py/instruction.py`,
  `port/haskell/src/InstFormat.hs`, `port/rust/src/instruction.rs`.
- `tests/golden.ast_parity.txt` and `tests/golden.ast_parity_all.txt` were regenerated
  (`tests/gen-parity-golden.sh`): 5,333 lines changed. A script checked every changed
  line: only one of the four mnemonics, the address and encoding columns untouched, and
  the new hex operand equal both to the encoding's low 16 bits and to the old decimal
  operand. So the goldens still record the bytes the removed parser produced.
- Quoted listings were updated in `examples/TEACHING-ASSEMBLER-INTERNALS.md`, the Python
  port's doctests and `tasks/listing-text-event-splits-across-two-lines.md`.

## Verification

All 414 meson tests pass (the C suites and the three port suites, which compare each
port's disassembly with C's), and `make ci-local`.
