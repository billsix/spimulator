# Integer types that say their size, in the examples and in the explanations

**Status:** done 2026-12-24 (go-ahead: William Emerison Six <billsix@gmail.com>,
2026-12-24)

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

The maintainer asked that "all of the stuff, like the gui explanations", name integer
types by size, "both in the example code, and in the explanations", which meant a change
to both `spimcc` compilers too. A MIPS instruction works on 8, 16 or 32 bits, signed or
not; `int32_t` says which, and `int` left it to a rule the reader had to know.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-24)

1. **Text stays `char`**; `uint8_t` is for bytes that are not text (`cksum`, `od`,
   `base64`).
2. **Counters and indexes are `int32_t`**; `size_t` only for a length handed to
   `os_read`, `os_write` or `os_brk`.
3. **Signatures that C fixes stay**: `int argc`, and the standard functions in `lib/`.
4. **The explanations call an expression's `int` type `int32_t`**, with one sentence
   saying that they are the same type, where the teaching mode first shows it.
5. **SpimC still accepts `int`, `unsigned int` and `long`.**
6. **SpimC gains `int16_t` and `uint16_t`.**
7. **The C in `pgu/` is left out.**
8. **The hand translation of `spimcc.c` waits for this change.**

## What changed

- **SpimC and both compilers:** `int8_t` to `uint32_t` and `size_t` are types they know;
  `int`, `long`, `unsigned int` and `unsigned char` are other names for them. 16-bit
  types use `lh`, `lhu` and `sh`. A `return` now converts to the function's type, and
  `sizeof` is unsigned, as in C. `tasks/reference/spimc-subset.md` has the table;
  `port/spimcc-haskell/tests/compare_compilers.py` has a case for each point, and its
  answers were checked against gcc once.
- **The examples:** every `.c`, `.h` and `.asm` under `examples/src`, converted by two
  scripts, then the results read. `os.h` was changed by hand: its wrappers take and
  return sized types, and keep `long` inside for a value that fills a register. No
  demo's output changed.
- **The teaching mode, in all four engines:** loads and stores are `*(int32_t *)`,
  `*(uint8_t *)` and so on, and an unsigned operand is `(uint32_t)`. Level 1's opening
  text and a new `int32_t` entry in the glossary say that it is the type C calls `int`.
  `lb` and `sb` are both `int8_t`; `sb` was `char`.
- **The graphical mode's pages:** the same names, and a page for the sized types.
- **The rules for a new demo:** `tasks/reference/example-c-teaching-style.md`.

`intro/increment-ints` keeps its name, and "one int per line" in a demo's prose stays:
it means a number, not a type.
