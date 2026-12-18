# Give instruction fields their encoding's width (`_BitInt(N)` or bit-fields), then follow in the ports

**Status:** proposed — investigate first, then a plan for the maintainer's go-ahead

**Priority:** 7

**Difficulty:** 5

**Created:** 2026-12-18, by the agent, at the request of William Emerison Six
<billsix@gmail.com>.

## BLUF

A MIPS instruction's fields have fixed widths (opcode 6, rs/rt/rd 5, shamt 5, funct 6,
immediate 16, jump target 26; the FPU's fs/ft/fd 5 and cc 3), but the AST and the ports
hold them as full integers: C's `ast_make_instruction_r(int opcode, int rd, …)`,
Haskell's `InstructionR Int Int Int Int`, Rust's `i32` fields, Python's `int`. Find out
whether C23 `_BitInt(N)` (or `unsigned _BitInt(N)`) or struct bit-fields can carry those
widths in the C engine without breaking its gates, pick one, and say how each port
(Haskell, Rust, Python) states the same widths in its own type system. Done for this
task = a written recommendation with a measured prototype, plus a follow-on
implementation task. The code change itself is the follow-on.

## Context

- **Where the fields are now.**
  - C AST: `include/ast.h` (`AST_INSTRUCTION_R` "op rd, rs, rt",
    `AST_INSTRUCTION_R_SHIFT`, `AST_INSTRUCTION_I`, the floating-point kinds) and the
    `ast_make_instruction_*` constructors, which take `int`.
  - C decoded instruction: `include/instruction.h`, `mips_instruction_struct`. It is
    already narrower than `int`: `int16_t opcode`, `uint8_t` register numbers and
    `shift_amount`, `int16_t immediate`, with `SET_*` macros that cast with `(uint8_t)`.
    So the C engine already has fixed-width types, just not the encoding's widths.
  - Haskell: `port/haskell/src/Ast.hs` (`data NodeKind`, every operand `Int`), built by
    `port/haskell/src/Parser.hs` (`emitRShift` and siblings).
  - Rust: `port/rust/src/ast.rs` (`op: i32`, `destination_register: i32`, …).
  - Python: `port/python/spimulator_py/ast_nodes.py` (`Node`, `int` fields).
- **Read first:** `tasks/reference/simulator-integer-types.md`. The core is built
  `-Wconversion -Wsign-conversion -Werror`, and the signed/unsigned casts in `run.c` are
  the ALU's semantics, not noise. Any new type has to pass that gate under clang (the
  image) and gcc (checked by hand).
- **The ports must match the C engine** byte for byte on stdout, stderr and exit status
  (`port/README.md`, `tasks/reference/engine-ports-design.md`). Whatever the parser
  prints when a field is out of range (a shift amount of 40, register `$32`) is
  behavior: a narrower type must not change it, and must not silently wrap a value the
  parser should have rejected.
- **The teaching angle.** `-explain=3` draws a bit-field box of the encoding
  (`src/explain.c`); field types whose widths match that box would let the code say what
  the box shows. This is a reason to prefer the encoding's widths over "the next byte
  up".
- The toolchain: clang 23 in the image (`_BitInt` supported); gcc supports `_BitInt` on
  x86-64 from gcc 14.

## What to find out (the investigation)

For the C engine:

1. **`_BitInt(N)`.** Integer promotion does not apply to `_BitInt`: `rd + 1` on an
   `unsigned _BitInt(5)` stays 5 bits wide and wraps. Find each place the fields are
   used in arithmetic, array indexing (`general_purpose_registers[RD]`), `printf` (`%d`
   needs a cast; there is no `_BitInt` length modifier before C2y's `%wN`), and
   `switch`. Count what has to change, and check how `-Wconversion` reports narrowing
   into a `_BitInt(5)` under both compilers.
2. **Struct bit-fields** (`unsigned rd : 5;`). These promote to `int` as usual, so less
   code changes, but the layout is implementation-defined, a bit-field has no address,
   and clang and gcc differ on which narrowing assignments they warn about. Check
   whether `mips_instruction_struct`'s union over registers and immediate survives.
3. **Where the type pays off.** Compare the two on: does an out-of-range value get
   caught (compiler warning, UBSan, or nothing), does `-explain` and the disassembler
   output stay byte-identical, and does the code read more like the encoding diagram.
4. **Scope.** The AST constructors, `mips_instruction_struct`, or both. The encoded
   32-bit word stays `uint32_t`.

For each port, name the mechanism that states the width and what checks it:

- **Haskell:** a `newtype RegisterNumber = RegisterNumber Word8` with a smart
  constructor that rejects 32 and up, or `Word8`/`Word16` alone, or a type-level width
  (`Data.Finite`/`Fin 32`, which needs a new dependency). `port/haskell` must stay
  `-Wall -Werror` and pass `port/haskell/tests/check-annotations.sh`.
- **Rust:** `u8`/`u16`/`i16` fields, a newtype with a checked constructor, or a
  bit-width crate (`arbitrary-int`'s `u5`; a new dependency). `cargo clippy` clean.
- **Python:** no fixed-width integers; `typing.NewType` plus a range check at
  construction, or a `__post_init__` check on `Node`. Says the width to the reader and
  to `ty`, but checks at run time only.

## Plan

1. Prototype `_BitInt` and bit-fields on one kind, `AST_INSTRUCTION_R_SHIFT` (rd, rt,
   shamt), in a scratch branch; build under the image's clang with `-Werror` and by hand
   under gcc; run the regression suite; record the diff size and the warnings.
2. Write the per-port mechanism for the same kind in Haskell, Rust and Python; run the
   port suites.
3. Write the findings into `tasks/reference/simulator-integer-types.md` (the C half) and
   `tasks/reference/engine-ports-design.md` (the ports' half), and scaffold the
   implementation task (all instruction kinds, C then each port) with the chosen
   mechanisms, `proposed — needs go-ahead`.

Save the prototype scripts, if any, under
`tasks/adhoc/fixed-width-instruction-field-types/`.

## Open questions

1. Should the C engine use the encoding's exact widths (`_BitInt(5)` for a register
   number) or keep byte-sized fixed-width types (`uint8_t`, as `instruction.h` has now)
   and spend the effort only on the ports? The agent recommends deciding after step 1:
   exact widths are worth it only if `-explain` and the gates stay clean without a cast
   at every use.
2. May a port take a new dependency for width types (Haskell `finite-typelits`, Rust
   `arbitrary-int`)? The agent recommends no: a newtype with a checked constructor needs
   none.
