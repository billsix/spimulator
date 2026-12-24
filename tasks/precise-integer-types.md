# Name integer types by their size, in the examples and in the explanations

**Status:** in progress (go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-24)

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

## Decided (William Emerison Six <billsix@gmail.com>, 2026-12-24)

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
