# `.word a - b` assembled to an address, not the difference of two labels

**Done:** 2026-12-10, in the overnight batch the maintainer (William Emerison Six
<billsix@gmail.com>) authorized that day. Found 2026-11-21 while writing the Forth
ladder (`tasks/archive/2026/11/21/forth-incremental-versions.md`).

## What was wrong

Every engine (C, Python, Rust, Haskell) assembled `.word bb - aa` to `bb`'s address, and
`.word aa - bb` to `aa`'s. The parser builds an AST and gives labels addresses only when
`emit_ast` walks it, so at parse time each label of the file reads as 0; the
expression's first such label was remembered and patched in by adding its address, and
any second label was dropped. A subtracted or scaled label (`16 - aa`, `2 * aa`) was
patched in the same way, with a plus sign and no scaling.

## The upstream comparison

- **Upstream SPIM** (this repo's history, `parser.y` before `6bafa314`): one pass, so a
  label defined earlier in the source already had its address and `bb - aa` computed
  correctly; a forward label recorded a use that added its address, so a difference with
  a forward label went wrong there too.
- **GNU `as`** computes the difference of two labels in one section (from its
  documentation; not run here, no MIPS binutils in the image).

Both compute it. The fork's AST deferral made every same-file difference wrong.

## What was done

The parser now rejects what it cannot assemble right, in all four engines, with these
errors (exit 2, as for every assembly error), each on the operator's or label's own
line:

- `Only one label may appear in an expression` (a second label not yet placed);
- `A label may only be added in an expression, not subtracted`;
- `A label may not be multiplied or divided`.

Labels from a file loaded earlier already have addresses and stay plain numbers, so a
difference against one still computes. Regression case `label_expression`
(`tests/tt.label_expression.s`) pins the three errors and their lines in every engine.

## Decisions taken without the maintainer (logged for review)

- **Reject now, compute later.** The comparison favours computing, but computing means
  carrying several labels through the AST, its two printers and the fixup code in four
  engines. The silent wrong word was the harm, and the task's done-criterion allowed
  either. Computing is proposed as `tasks/compute-label-differences-in-data.md`.
- **The errors name the operator's line**, not the scanner's: after a term the scanner
  has often read the newline (the same effect
  `tasks/archive/2026/12/10/ast-column-tracking.md` fixed for AST nodes).
- **The Forth rungs were not changed**: they count their offsets by hand and still
  assemble.

## Verification

In the `spimulator` image via `make shell-exec`: all four engines print the same three
errors with the same lines and exit 2 (byte-identical output); the full `meson test` and
`entrypoint/format.sh` clean before the commit.
