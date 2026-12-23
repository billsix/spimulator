# Name integer types by their size, in the examples and in the explanations

**Status:** proposed — do not start: to be talked over with the maintainer first

**Priority:** 5

**Difficulty:** 8

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

## BLUF

Write `int32_t`, `uint32_t`, `uint8_t`, `size_t` and so on wherever the examples' C, the
assembly's comments and the teaching mode now write `int`, `unsigned int` and
`unsigned char`. Done means that a reader sees the size and the sign of every number in
its type, that both `spimcc` compilers accept those types, and that every test passes.
Nothing starts until the open questions below are answered.

## Context

- **The request (William Emerison Six <billsix@gmail.com>, 2026-12-23):** "for all of
  the stuff, like the gui explanations and stuff, it should be using precise types like
  the int8 types, int32 types, size_t etc, both in the example code, and in the
  explanations. if there's a good reason not to, let's talk about it, and put them in
  open questions. this will also involve updating the spimcc compiler, both in C and in
  haskell, so don't start this work until we've talked about it, after the haskell work
  is done". The Haskell work is done
  (`tasks/archive/2026/12/23/spimcc-haskell-definition.md`).
- **Why it fits this project:** a MIPS instruction works on 8, 16 or 32 bits, signed or
  not, and that is what `lb`, `lbu`, `lh`, `lhu`, `sltu` and `srl` are about. `int32_t`
  says it; `int` leaves it to a rule the reader has to know. It also makes the native
  build and the simulator agree: `long` is 8 bytes in the native build and 4 on MIPS.
- **What uses the plain names now** (counted 2026-12-23, declarations in the `.c` files
  under `examples/src`): 579 `int`, 291 `char`, 26 `long`, 25 `unsigned int`, 6
  `unsigned char`. No demo uses a sized type.
- **Read first:** `tasks/reference/example-c-teaching-style.md`,
  `tasks/reference/spimc-subset.md`, `tasks/reference/teaching-mode-learner-model.md`,
  `tasks/reference/simulator-integer-types.md` (the same change, already made in the
  simulator's own source).

## What it touches

1. **The examples' C**, `os.h` and `io.h`, and `lib/`. `<stdint.h>` and `<stddef.h>`
   work without a C library, so the `-nostdlib` builds can include them.
2. **The assembly beside it:** the `C type` column of every SYMBOL TABLE, and the C
   quoted in comments and brackets.
3. **The teaching mode:** `src/explain-c.c` writes `*(int *)`, `(unsigned)` and
   `*(unsigned char *)`; `(uint32_t)` and `*(uint8_t *)` say more. The Python, Haskell
   and Rust ports follow, and every golden is regenerated.
4. **The explanation pages:** the C column of `port/gui/instructions.txt`, then
   `make generate`.
5. **Both `spimcc` compilers:** `port/spimcc-haskell/` first, since it defines the
   language. The names are types built into the compiler, because it reads no headers.
   16-bit types need `lh`, `lhu` and `sh`, which neither compiler writes today. The C
   compiler's own source changes too, since it is written in the language it compiles.
6. **The prose:** `spimc-subset.md`, the teaching-style guides, `README.md`.

## Open questions

Each is a place where there is a reason not to, or where two sized types would both do.

1. **Text.** Should characters and strings stay `char`? A string literal is an array of
   `char`, and `int8_t *` is a different type from `char *`, so every
   `print_string("...")` would need a cast. Recommended: `char` for text, `uint8_t` for
   bytes that are not text (`cksum`, `od`, `base64`).
2. **Counters and indexes.** Should they be `int32_t` or `size_t`? `size_t` is what
   `sizeof` gives, but it is unsigned: `while (i >= 0)` counting down never ends, the
   loop tests in the assembly become unsigned (`sltu`), and it is 8 bytes in the native
   build and 4 on MIPS. Recommended: `int32_t` for counters and indexes, `size_t` only
   for a length handed to `os_read`, `os_write` or `os_brk`.
3. **Names C fixes.** Should `int main`-style signatures stay as C has them? `argc` is
   an `int` by definition, and so are the parameters and results of the standard
   functions in `lib/` (`atoi`, `isalpha`, `strcmp`). Recommended: they stay, with
   `my_main(int argc, char **argv)` left alone.
4. **What an expression's type is called.** In C, adding two `int8_t` gives an `int`,
   and the literal `5` is an `int`. Should the explanations call that `int32_t`, since
   the two are the same type here? Recommended: yes, with one sentence saying so where
   the teaching mode first shows it.
5. **The other plain names.** Should SpimC still accept `int`, `unsigned int` and
   `long`, for C that a student brings? Recommended: yes, the examples just stop using
   them.
6. **16-bit types.** Should SpimC gain `int16_t` and `uint16_t` though no demo needs
   them? Recommended: yes; it is three instructions in each compiler, and leaving out
   the middle size would need an explanation.
7. **Scope.** Does this include the C in `pgu/`, which is the port of a published book?
   Recommended: no.
8. **The hand translation of `spimcc.c`.** Should it wait until this change is made in
   `spimcc.c`? Otherwise the assembly is written once with `int` in its tables and
   comments, and then gone through again. Recommended: wait.
