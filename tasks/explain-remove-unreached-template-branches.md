# Teaching mode: remove the template branches nothing reaches

**Status:** in progress (go-ahead 2026-12-20, William Emerison Six <billsix@gmail.com>:
do it before any port work, on branch `explain-teach-focus-and-c-anchor`)

**Priority:** 6

**Difficulty:** 3

**Source:** `tasks/archive/2026/12/20/explain-levels-redesign.md`;
`tasks/reference/teaching-mode-learner-model.md`, "Not built".

## BLUF

`src/explain.c`'s per-opcode templates still contain the old level-2 sections (Inputs,
Wrote, "Try it yourself"), 32 `if (level >= 2)` blocks, which nothing runs: the views in
`src/explain-views.c` call the templates at level 1 only, for the "What it did"
sentences shown in the `machine` section. Done means the templates print only those
sentences, the `level` parameter and the helpers only those blocks used are gone, and
the view goldens are byte-identical before and after.

## Context

- Entry point: `explain_write_machine_prose` in `src/explain.c` calls
  `render_dispatch(1, instruction)`; no other caller exists
  (`git grep -n render_dispatch src`).
- Candidates to delete once the branches go: `say_inputs*`, `say_wrote*`,
  `say_try_registers`, `say_try`, the snapshot fields only they read. The build is
  `-Werror` with `-Wunused-function`, so the compiler lists what became unused.
- The explain.c `explain_syscall` template also prints level-2 detail; check which of it
  the `machine` section still shows before cutting.
- Proof of no change: `bash tests/gen-explain-goldens.sh builddir` then
  `git diff --exit-code tests/`, plus the `explain` and `explain_flags` cases, since the
  goldens cover one program and `tests/tt.explain.s` covers every opcode at levels 3 and
  4 (capture its level-3 and level-4 output before and after and diff them).

## Open questions

None.
