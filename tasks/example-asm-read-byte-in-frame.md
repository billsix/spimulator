# Example asm: give the C's read byte `c` a stack slot

**Status:** in progress (go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-22)

**Priority:** 7

**Difficulty:** 3

**Created:** 2026-12-22, by the agent in the away batch the maintainer (William Emerison
Six <billsix@gmail.com>) authorized that day; found while doing
`tasks/archive/2026/12/22/example-asm-and-c-disagree.md`.

## BLUF

Eleven transforms keep the C's `char c` (a local of `my_main` whose address goes to
`os_read(fd, &c, 1)`) in `.data` as `oneByte`, so the asm does not mirror the C's
storage. Done means each keeps `c` in a stack slot of `main`'s frame and passes its
address with `addiu $a1, $fp, -N`, as `transforms/wc/wc.asm` already does, with output
unchanged.

## Context

- The files: `examples/src/transforms/` `base64`, `cut`, `expand`, `head`, `nl`, `od`,
  `rev`, `tac`, `tail`, `tail-dynamic`, `uniq` (`git grep -l "oneByte (.data)"`).
- The rule: `tasks/reference/mips-asm-teaching-style.md` ("The stack frame convention":
  a local whose address is taken in C must be a real stack slot).
- The same kind of change was made for `strings.asm`'s `pending[4]` in the task above.
- Each file's frame grows by 4 bytes (or uses an unused slot); its SYMBOL TABLE row for
  `c` moves from the global table to `main`'s; SNAPSHOT diagrams that show the frame
  need the new slot. Verify with before/after output equivalence, the `#CANONICAL`
  checker and `--symbol-tables`.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-22)

1. Convert all eleven: `c` becomes a stack slot in `main`'s frame, as in `wc.asm`.
