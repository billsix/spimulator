# Give instruction fields their encoding's width (`_BitInt(N)` or bit-fields): dropped

**Created:** 2026-12-18, by the agent, at the request of William Emerison Six
<billsix@gmail.com>; committed in `b253485b`.

**Dropped:** 2026-12-18, by William Emerison Six <billsix@gmail.com>, before any work,
on the agent's recommendation.

## What it proposed

The Haskell port's `data NodeKind` holds instruction operands as `Int`
(`InstructionR Int Int Int Int`, `InstructionRShift Int Int Int Int`), as do the Rust
port's `i32` fields, the Python port's `int` fields and the C AST constructors' `int`
parameters, though a register number is 5 bits and an immediate 16. The task was to
investigate C23 `_BitInt(N)` or struct bit-fields for those fields in the C engine, then
carry the widths into each port (Haskell newtype or `Word8`, Rust newtype, Python
`NewType` plus a range check).

## Why it was dropped

The values are already checked at the boundary, so narrower types would catch nothing
new. The findings are in `tasks/reference/simulator-integer-types.md`, "Instruction
field widths: checked at the boundary, not in the type". In short: the scanner rejects
register numbers outside 0–31, the assembler rejects or expands out-of-range immediates,
and the encoder masks every field to its width, in C and in every port. The one
unchecked field, the shift amount (`sll $t0, $t1, 40` assembles as a shift by 8), would
wrap the same way in an `unsigned _BitInt(5)`; catching it needs a parser check, not a
type. Against that, `_BitInt` is not promoted to `int`, so each use in arithmetic,
indexing and `printf` would need attention under the core's `-Wconversion -Werror` gate,
and each port would need the same change.

A possible follow-on, not created: decide whether an out-of-range shift amount should be
a parse error (in C and the three ports) or be recorded as an inherited behavior of
upstream SPIM.
