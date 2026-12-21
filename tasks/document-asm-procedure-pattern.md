# Write down the procedure, symbol-table and bracket pattern for all example asm

**Status:** in progress (William Emerison Six <billsix@gmail.com>, 2026-12-21: "Per the
previous task, make a reference doc or update claw.md to reflect the fact that all of
the assembly made in this project for the examples should follow this pattern".)

**Priority:** 3

**Difficulty:** 2

**Depends on:** `tasks/asm-procedure-symbol-tables-and-brackets.md` (the pattern is
settled and applied there).

## BLUF

Record, where every agent writing example assembly reads it, that each example follows
the pattern of the task above: one procedure per C function, a SYMBOL TABLE per
procedure plus one for the globals, ASCII brackets over multi-instruction statements.
Done means `tasks/reference/mips-asm-teaching-style.md` states the pattern with the
converted bubble sort as its example, and `CLAUDE.md` says in one line that all example
assembly follows it.

## Decisions (agent, 2026-12-21, away)

1. Both, not either: the reference doc holds the rule and the example (it is already the
   style reference for example asm); `CLAUDE.md` gets one line pointing at it, since
   `CLAUDE.md` is what every session reads. ("claw.md" read as `CLAUDE.md`.)

## Open questions

None.
