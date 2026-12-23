# Examples: bring back the `sizeof` calculations, and drop the word `static`

**Status:** in progress

**Priority:** 2

**Difficulty:** 3

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

## BLUF

Two changes to the C under `examples/src`. The `sizeof` calculations that
`tasks/archive/2026/12/23/examples-c-match-the-assembly.md` replaced with numbers come
back, and the keyword `static` goes away. Done means both are true, the assembly
comments that quote the C agree with it, the style rules say so, and the suite passes
with its goldens unchanged.

## Context

- **`sizeof`:** the maintainer wants the calculation in the C ("I want those sizeof
  calculations back in"). It was removed in `cc92f647` and `b130dfcd`; those diffs are
  the list. The assembly keeps its number, and its comment shows the calculation.
- **`static`:** "that keyword will only confuse the new people". A `static` at file
  scope says only that other files cannot use the name, which no demo depends on.
- The rules to change: `tasks/reference/example-c-teaching-style.md` ("Only what the
  assembly has"), `tasks/reference/example-c-assembly-mismatches.md` and
  `tasks/reference/spimc-subset.md`.
- `pgu/docs/source/examplesap.rst` includes parts of these files by line number.

## Decisions

- **Buffers that were `static` locals stay at file scope.** Without the keyword a local
  would be on the stack, which the assembly does not do.
- **`examples/src/os.h` keeps `static inline`.** Many files of one program include it,
  so without `static` each would define `os_write` and the link would fail.
- **`nologin` keeps `print_string(altMessage)`.** Its old `sizeof(alt) - 1` was the
  length for an `os_write` call that the assembly does not make.
- **`pgu/` is left alone:** it is the book's own code, not one of the examples.

## Plan

- [x] 1. Restore the `sizeof` calculations, in the C and the assembly comments; `spimcc`
  must read each form a demo it compiles uses.
- [ ] 2. Remove `static` from the C, and from the comments that quote or explain it;
  rename where two files of one program then define the same name.
- [ ] 3. Update the three reference documents and the book's line ranges.
- [ ] 4. Run `make ci-local`, and build the book's HTML to check the line ranges.
