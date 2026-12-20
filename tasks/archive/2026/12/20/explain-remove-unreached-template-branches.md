# Teaching mode: the unreached template branches removed from `src/explain.c`

**Completed:** 2026-12-20, on branch `explain-teach-focus-and-c-anchor`.

**Source:** `tasks/archive/2026/12/20/explain-levels-redesign.md` ("Not done").
Go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-20, to do it before any port
work so the ports copy less.

After the redesign, the views in `src/explain-views.c` asked `src/explain.c`'s
per-opcode templates only for their "What it did" sentences, by calling them at level 1.
Everything the templates printed from level 2 (Inputs, Wrote, Try it yourself) was
unreached.

## What was done

- The 32 `if (level >= 2) { ... }` blocks were deleted, and the `level` parameter was
  dropped from `render_dispatch`, every `template_*` function and `explain_syscall`. A
  script did this part (`remove_level_branches.py`, run twice to show the second run
  changes nothing; removed in the archive commit).
- The compiler (`-Werror`) then named what had lost its last use, removed by hand: eight
  helpers (`say_input_register`, `say_input_immediate`, `say_wrote_register`,
  `say_wrote_multiply_divide_high`, `say_wrote_multiply_divide_low`, `say_wrote_memory`,
  `say_try_registers`, `say_try`), the `width` parameter of `template_load` and
  `template_store`, and five locals.
- Four comments that described the old sections were rewritten.
- `src/explain.c` went from 2,901 lines to 2,332.

## Verification

- **Same output.** The narration of five test programs at levels 1 to 4, each with and
  without `-delayed_branches`, of `fibonacci` and `get-char-from-user-1` at levels 1 to
  4, the practice view and a REPL session using `explain` and `more` was captured before
  and after: 47,227 lines, identical.
- All 414 meson tests pass (the C suites and the three port suites), and
  `make ci-local`.
