# Port the teaching mode (`-explain`) to the Python, Haskell and Rust engines

**Status:** proposed — needs go-ahead

**Deferred (the agent, 2026-12-10):** not started in the 2026-12-10 overnight batch:
porting the teaching mode to three engines is a multi-session job, too large to finish
unattended in one night.

**Depends on:** the C teaching mode's correctness fixes and redesign, both done:
`tasks/archive/2026/11/11/explain-mode-correctness-bugs.md` and
`tasks/archive/2026/12/20/explain-levels-redesign.md` (2026-12-20).

**Priority:** 8

**Difficulty:** 7

**Created:** 2026-11-10 (William Emerison Six <billsix@gmail.com>)

**Follows:** `tasks/archive/2026/11/10/engine-ports.md`

## BLUF

The three ports (`port/python/`, `port/haskell/`, `port/rust/`) implement everything the
C engine does except the teaching mode: given `-explain`, each says it is not supported
and exits 2. The maintainer decided to port the teaching mode only after the C version
is fixed and redesigned, because porting it first would port output that is about to
change. Done means each port runs `-explain` at every level with output identical to C,
and the port suites stop skipping the `explain` test (`port_skipped_tests` in
`port/meson.build`).

## Context

- `src/explain.c` (about 3,300 lines) is the C implementation; the levels and the
  learner model are in `tasks/reference/teaching-mode-learner-model.md`.
- The ports' structure and the harness: `port/README.md`,
  `tasks/archive/2026/11/10/engine-ports.md`.
- A parity test belongs with the C fixes
  (`tasks/archive/2026/11/11/explain-mode-correctness-bugs.md`, "Note from the
  engine-port prerequisites"): a program's stdout and exit status must not change with
  `-explain`.

## What the redesign added to the port (2026-12-20)

The C teaching mode was rebuilt on 2026-12-20
(`tasks/archive/2026/12/20/explain-levels-redesign.md`; behaviour in
`tasks/reference/teaching-mode-learner-model.md`), so each port has more to mirror than
narration templates:

- `src/explain-source.c`: the scan of each loaded file's text for statement comments,
  labels, routines and SYMBOL TABLE rows, and `source_file` / `source_line_number` on
  each instruction;
- `src/explain-c.c`: the mnemonic-to-C table (`forms`, hand-written C, not generated
  from `include/opcodes.tsv`) and the parser that turns a source line into a statement;
- `src/explain-views.c`: the step-facts structure, the C, instruction and machine views,
  the practice view, the glossary, and the session state behind "say a thing once"
  (terms explained, how often each instruction has run, loop passes, skipped runs);
- `src/explain.c`: the per-opcode machine prose, the field box and the decode frames;
- the flags `-encoding`, `-practice` and `-explain-only` and the REPL commands
  `explain N` and `more`. Each port already parses them and answers that the teaching
  mode is not supported, and prints the C usage and help text.

The tests to run against a port are the six `port_skipped_tests` in `port/meson.build`;
the goldens are `tests/tt.explain_views.*.expected`.

## Plan

1. When the C tasks are done, add explain cases to `port/harness/corpus.txt` (small
   programs; the narration of `tests/tt.core.s` is about 45 million lines a minute).
2. Port the teaching mode to each engine, in the order Python, Haskell, Rust, each gated
   by the port suite with `explain` no longer skipped.
