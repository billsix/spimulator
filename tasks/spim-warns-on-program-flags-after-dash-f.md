# spim warns about a program's own flags given after `-f FILE`

**Status:** proposed — needs go-ahead

**Priority:** 5

**Difficulty:** 3

**Created:** 2026-12-10, by the agent in the overnight batch the maintainer (William
Emerison Six <billsix@gmail.com>) authorized that day, found while writing
`examples/src/transforms/tail/tail-dynamic.asm`.

## BLUF

`spimulator -f tail.asm -n 3 tail.input` runs correctly (the program sees
`-n 3 tail.input`) but first prints `Unknown argument: -n (ignored)` and the whole usage
text on stderr. Every demo whose documented command passes a dash flag to the program
after `-f` does this (tail's `-n`, head's `-n`, cut's `-c`). Done means a program's
arguments after the last `-f FILE` produce no warning in the C engine and every port,
with a regression case, and the man page says where the program's arguments begin.

## Context

- `src/spim.c`, the argument loop in `main`: after an explicit `-f FILE` it keeps
  parsing flags, so `-n` reaches the "Unknown argument" branch; after the loop,
  `program_argc = argc - last_file_index` hands everything from the last file on to the
  program, the "ignored" flag included. The bare form (`spimulator tail.asm -n 3`) stops
  flag parsing at the file and prints nothing.
- The 2026-11-10 review describes the parsing (`tasks/review/2026/11/10/repo-review.md`,
  the command-line paragraph) but not this case.
- Tests compare stdout only in `tools/check_asm_canonical.py` and the
  documented-commands test, so they pass; `examples/tests/run-demo.sh` merges stderr, so
  `tail-dynamic` names its asm bare (a comment there points here).
- The ports copy the C engine's argument handling and must change with it
  (`port/README.md`).

## Open questions

1. Which rule: (a) after the first `-f FILE`, an unrecognized dash argument starts the
   program's arguments (recommended: no flag is lost, the documented commands keep
   working); or (b) require `--` before the program's arguments and keep the warning?
