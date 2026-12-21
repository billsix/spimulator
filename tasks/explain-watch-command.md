# The REPL's `watch`: narrate only the steps that touch one register or variable

**Status:** in progress (go-ahead 2026-12-21, William Emerison Six <billsix@gmail.com>,
in the `engine-ports-teaching-mode` batch)

**Priority:** 5

**Difficulty:** 4

**Created:** 2026-12-21 (William Emerison Six <billsix@gmail.com>)

**Source:** decision 7 of `tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`
("the REPL `watch` is left to a later task"); `tasks/reference/teaching-mode-learner-model.md`,
"Detail on demand, and narrowing".

## BLUF

The design names a REPL `watch $t0` / `watch i` that narrates only the steps that read
or write the register or C variable, for a learner following one value through a run;
it was not designed in detail or built. Done means the C engine has the command, with a
test, the man page and help text describe it, and the ports follow (the port task,
`tasks/engine-ports-teaching-mode.md`, ports it with the rest of the teaching mode).

## Context

- The filter that already exists: `-explain-only=LABELS` (`is_narrated`,
  `note_skipped` and `flush_skipped` in `src/explain-views.c`): a step that is not
  narrated is counted, and the run of such steps is summarized in one line before the
  next narrated step.
- A step's facts (`step_facts`): `reads` (registers read), `writes` (registers written),
  the memory operand (`real.operands[1]` of a load or store), which
  `explain_source_variable` maps to a SYMBOL TABLE name.
- The REPL commands are in `src/spim.c` (`EXPLAIN_COMMAND`, `MORE_COMMAND`, the
  command table and the help text).

## Design (the agent, 2026-12-21; the design doc left these open)

- `watch NAME` narrows the narration to the steps that touch NAME; `watch` with no
  argument turns the filter off. One name at a time: a new `watch` replaces the old.
- NAME is a register (`$t0`, `$8`, `$zero`) or a C variable a SYMBOL TABLE names.
- A step touches a register when it reads it or writes it (the `read` and `wrote`
  sections); it touches a variable when its load or store names the variable's memory
  (the variable the narration prints for it).
- Skipped steps are summarized as `-explain-only` summarizes them, and the two filters
  combine: a step is narrated only when both pass.
- The command answers with one line saying what it now narrates. With the teaching mode
  off, it still sets the filter and says that the teaching mode is off.

## Plan

1. `src/explain-views.c`: the filter, `explain_watch(const char*)`; `include/explain.h`.
2. `src/spim.c`: `WATCH_COMMAND`, the help line; the man page.
3. Tests: `explain_flags` (REPL transcript checks).
4. Docs: `tasks/reference/teaching-mode-learner-model.md`, `CLAUDE.md`.
