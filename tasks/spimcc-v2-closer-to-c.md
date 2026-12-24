# The second version of spimcc: closer to real C, built with the first

**Status:** proposed for later — do not start until the first version is settled

**Priority:** 9

**Difficulty:** 9

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

**Depends on:** `tasks/archive/2026/12/23/spimcc-haskell-definition.md`, and
`tasks/archive/2026/12/24/mini-c-compiler.md` (the hand-made assembly version of
`spimcc.c`)

## BLUF

Once the first `spimcc` is settled, in C and in hand-made assembly, use it to build a
second compiler for a language closer to real C. Done means the second language has its
own Haskell definition, and a compiler for it that was built with the first `spimcc` and
passes the demos.

## Context

- **The request (William Emerison Six <billsix@gmail.com>, 2026-12-23):** "Make another
  task for later to define a newer compiler. Once we settle on the first increment using
  spimcc and the 'hand made' assembly port of it, to use that first version to develop a
  second version, which is closer to real C. Whether continuing syntax directed
  translation, or using an abstract syntax tree, I will decide that later. But, for each
  subsequent version, the equivalent haskell program will define that language."
- **What "settled" means:** the maintainer says so, after `spimcc.asm`, the hand
  translation. It has existed since 2026-12-24.
- **Read first:** `tasks/reference/spimc-subset.md`, "What SpimC leaves out", and the
  construct inventory in `tasks/archive/2026/12/24/mini-c-compiler.md`. Together they
  list what the examples use that SpimC lacks.

## Decisions

1. Each version of the language is defined by its own Haskell program (the request).
2. **Not decided, and the maintainer's to decide later:** syntax-directed translation
   again, or an abstract syntax tree. Do not choose it while preparing this task.

## Candidates for the second language

From the inventory of 2026-12-22, with how many demos use each. Nothing here is chosen.

| Construct | Demos | What the compiler needs |
| -- | -: | -- |
| `++` / `--` as a value | 19 | keep the old value while the expression goes on |
| `?:` | 8 | a branch that joins inside an expression |
| `static` locals | 7 | a `.data` name private to the function |
| `double` | 9 | a second set of registers, and conversions |
| `enum` | 3 | named constants |
| `struct`, `typedef`, `switch` | 1 each | member offsets; type names in the parser; a jump over cases |
| more than four parameters | 1 | arguments on the stack |

Most of the demos in the first three rows were since rewritten to avoid the construct
(`tasks/archive/2026/12/23/spimcc-against-every-example.md`), so count again before
choosing.

## Plan

1. Settle the open questions and the translation method with the maintainer.
2. Write the second language's Haskell definition, starting from a copy of the first's,
   so that a diff of the two shows what the language gained.
3. Write the compiler and grow it one construct at a time, against the demos.
4. Keep the first version unchanged: it is what builds the second, and what students
   read first.

## Answers (William Emerison Six <billsix@gmail.com>, 2026-12-23)

1. The second compiler's source is written in the first language (SpimC), and the first
   `spimcc` compiles it. That happens only after the agent has hand-translated the C
   `spimcc` to MIPS (done 2026-12-24, `tasks/archive/2026/12/24/mini-c-compiler.md`).

Still the maintainer's to decide before this starts: syntax-directed translation or an
abstract syntax tree, and which constructs the second language adds.
