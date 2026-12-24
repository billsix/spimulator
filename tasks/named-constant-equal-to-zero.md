# A named constant equal to 0 is taken for an undefined symbol

**Status:** proposed — needs go-ahead

**Priority:** 6

**Difficulty:** 3

**Created:** 2026-12-24 (William Emerison Six <billsix@gmail.com>)

## BLUF

`NAME = 3` defines a constant that an instruction can use, but `NAME = 0` does not: the
program is loaded, and stops at the first instruction that uses the name. Done means a
constant may be 0, in the C engine and in every port, with a regression test.

## Context

- Found on 2026-12-24 while translating `spimcc.c`
  (`tasks/archive/2026/12/24/mini-c-compiler.md`).

- To see it, run this program:

  ```
  ZERO = 0
          .text
          .globl main
  main:   beq  $t0, ZERO, main
          jr   $ra
  ```

  spimulator prints `Instruction references undefined symbol at 0x...`, with
  `lui $at, 0x0 [ZERO]`. With `ZERO = 3` it runs.

- **The likely cause, not checked in the source:** the symbol table keeps a symbol's
  address, and 0 in it means "not defined yet" (`src/symbol-table.c`).

## Plan

1. Find where 0 stands for "undefined", and give the symbol a flag of its own.
2. Follow the change in the Python, Haskell and Rust ports (`port/README.md`).
3. Add a regression test, and write `TOKEN_END`, `BASE_VOID` and `PLACE_VALUE` by name
   in `examples/src/lang/spimcc/spimcc.asm`.
