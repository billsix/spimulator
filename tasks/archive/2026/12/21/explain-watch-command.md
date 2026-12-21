# The REPL's `watch`: narrate only the steps that touch one register or variable

**Completed:** 2026-12-21, on branch `engine-ports-teaching-mode` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21).

**Source:** decision 7 of `tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`
("the REPL `watch` is left to a later task").

The design named a REPL `watch $t0` / `watch i` for a learner following one value
through a run, and left it unbuilt. The C engine has it now; the ports print its help
line and refuse it with the rest of the teaching mode until
`tasks/engine-ports-teaching-mode.md` ports it.

## What was built

- `watch NAME` (`src/spim.c`, `WATCH_COMMAND`; `explain_watch` in `src/explain-views.c`)
  narrates only the steps that read or write the register (`$t0`, `$8`), or whose load
  or store names the C variable: the SYMBOL TABLE name of the real instruction's memory
  operand, else of the source line's, else the source line's data label. `watch` alone
  turns it off. It answers in one line, and adds a second when the teaching mode is off.
  `$zero` is refused (no step writes it); any other argument gets
  `watch takes a register ($t0) or a C variable`.
- The filter sits in `is_narrated`, beside `-explain-only`, so skipped steps are
  summarized the same way and both filters apply together. The unmarked practice view,
  which shows every step, ignores it as it ignores `-explain-only`.
- Help text, man page (`Documentation/spimulator.1`), `CLAUDE.md` and
  `tasks/reference/teaching-mode-learner-model.md` describe it. The three ports print
  the help line and answer `watch` with "The teaching mode is not supported by this
  port".

## Decisions (the agent, 2026-12-21; the design doc had left them open)

- **One name at a time**, replaced by the next `watch`, and **no command-line flag**:
  the design asked only for the REPL command.
- **A variable is matched by the name the narration prints** for a load or store's
  memory, so `watch i` follows `lw $t0, -8($fp)` in the routine whose table names
  `-8($fp)` `i`, and `watch count` follows a load from the data label `count`. An access
  through a pointer is not matched.
- **A run of skipped steps is now one kind of code.** Testing `watch` showed that a
  skipped stretch from the startup code into `main` was summarized as
  `[startup code: 15 instructions ...]`, counting `main`'s instructions as startup. The
  design's example (`[main ran 9 instructions, not narrated]`) expects a line per
  routine, so a step of another kind (startup code, exception handler, another routine)
  now ends the run (`ends_skipped_run`, flushed by `narrate` after the preamble). This
  changes `-explain-only` output the same way; no golden recorded the old lines.

## Verification

- `explain_flags` checks `watch sum` (four full blocks, the repeat of line 74, separate
  summaries for the startup code and `main`), `watch $a0` (line 73 narrated, line 72
  not), `watch`, `watch $zero`, `watch 5` and `watch` with the teaching mode off. The
  regression suite (62 cases, `dispatch_check` and `man_page_coverage` among them)
  passes.
- `port/harness/compare_repl.py`: 27 sessions pass against each port; the Python and
  Rust lint gates pass.
