# Example asm: one procedure per C function, a symbol table each, bracket comments

**Status:** in progress (William Emerison Six <billsix@gmail.com>, 2026-12-21; away
batch: questions answered by the agent, logged below.)

**Priority:** 3

**Difficulty:** 6

## BLUF

The maintainer's words: "The assembly to C mappings are not what I'm looking for
exactly. Take a look at bubble sort fixed. I see one giant symbol table. I don't see
equivalent procedures listed as the C procedures. Where is "bubble-sort"?? It's
important for the student to have as close of a one-to-one mapping as there could be.
There should be a symbol table for the bubble sort procedure. There should be a symbol
table for the main procedure. There should be a symbol table for the global context,
independent of procedures. Also, if multiple lines are used for one concept, like "n=1",
… make ascii art across the lines in comments to show how the multiple lines all do the
one thing. Currently, it looks like the comment just goes on the last line of a sequence
of instructions. Make it make sense to a novice."

Done means: every example `.asm` with a C original has one procedure per C function
(same name), a SYMBOL TABLE per procedure and one for the globals, and an ASCII bracket
joining the instructions of each multi-instruction C statement, with the outputs and the
teaching mode unchanged in behaviour.

## Context (found 2026-12-21)

- `examples/src/algorithms/bubble-sort/bubble-sort-1-fixed.asm`: the C has
  `bubble_sort(int* array, int count)` and `my_main`; the asm inlines the sort into
  `main` under one `SYMBOL TABLE (routine: main)` that mixes `n`, `i`, `j`, `passes`,
  `last`, `next` and the global `data[]`. Each multi-instruction statement's comment
  sits on its last instruction (`sw $t0, -8($fp)  # n = 6`).
- Of 92 example `.asm` files, 75 have a C original; 19 of those inline at least one C
  function (no label of that name); 12 already carry more than one SYMBOL TABLE.
- `tasks/reference/mips-asm-teaching-style.md` already says "The SYMBOL TABLE (one per
  routine)"; it has no global table and no bracket convention.
- Readers of the format: `tools/check_asm_canonical.py --symbol-tables`, and the
  teaching mode (`src/explain-source.c` collects every SYMBOL TABLE row per routine; the
  Python, Haskell and Rust ports mirror it).

## Plan

1. Settle the two formats in `tasks/reference/mips-asm-teaching-style.md`: the global
   table header and the bracket shape.
2. Teach the readers: `check_asm_canonical.py` checks a procedure per C function and the
   global table; the engines accept the global table (rows not tied to a routine).
3. Convert `bubble-sort-1-fixed.asm` as the worked example; then the other 18 that
   inline a function; then the brackets and global tables across all 75.
4. Gate: `make ci-local` (outputs, canonical checks, teaching-mode goldens, ports).

## Decisions (agent, 2026-12-21, away)

1. The global table's header is `SYMBOL TABLE (global)`; its rows are the file-scope
   `.data` objects.
2. Brackets are plain ASCII (the files are ASCII): the C statement's comment moves to
   the first instruction of the sequence, opened with `-+-`, middle instructions carry
   `|`, the last `'`. The exact shape is settled in step 1 and written into the style
   reference.
3. A procedure keeps the C function's name exactly (`bubble_sort`), with the C signature
   in a comment above its label.

## Open questions

None.
