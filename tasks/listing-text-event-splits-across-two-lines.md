# A `-listing` text event spills its hex word onto a second line

**Status:** proposed — needs go-ahead

**Priority:** 7

**Difficulty:** 2

**Created:** 2026-12-04 (William Emerison Six <billsix@gmail.com>)

**Source:** found while refreshing the `-listing` sample in
`examples/TEACHING-ASSEMBLER-INTERNALS.md` for
`tasks/archive/2026/12/04/ast-line-numbers-after-newline.md`.

## BLUF

Each `text` event of `-listing` prints the whole disassembly line (bracketed address,
hex word, instruction, `; N:` source annotation), then a newline, then the hex word
again on a line of its own. A one-line event per instruction (address, instruction, hex)
is what the rest of the format suggests. Done means each `text` event is one line in all
four engines, and the sample in `examples/TEACHING-ASSEMBLER-INTERNALS.md` matches.

## Context

- Repro: `spimulator -noexception -assemble -listing - -f hello.asm` with the
  `hello.asm` of `examples/TEACHING-ASSEMBLER-INTERNALS.md`:

  ```
  line    4  text   0x00400000  [0x00400000]  0x34020004  ori $v0, $r0, 4    ; 4: ...
    0x34020004
  ```

- Likely cause, unverified: the text event's instruction string is the disassembler's
  full line, which ends in a newline, and the event then appends the hex word.

- The listing observer is declared in `include/assembler-event.h`; `-listing` is
  described in `examples/TEACHING-ASSEMBLER-INTERNALS.md` ("The four surfaces").

- The ports copy the C behavior; `tests/` has a `listing` case (`tests/tt.listing.s`)
  whose expected text will change.

## Open questions

1. Which fields should a `text` event show: (a) address, instruction, hex (the old
   sample's shape), or (b) also the `; N:` source annotation?
