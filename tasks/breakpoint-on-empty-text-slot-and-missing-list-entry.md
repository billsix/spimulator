# A breakpoint instruction left in memory with no breakpoint recorded for it

**Status:** proposed — needs go-ahead

**Priority:** 5

**Difficulty:** 3

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Source:** "Found, not fixed" in
`tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md` and
`tasks/archive/2026/12/19/port-python-docstrings-and-doctests.md`.

## BLUF

Two paths leave the shared breakpoint instruction in the text segment while the
breakpoint list has no entry for that address. Neither was compared with the C engine.
Done means each is reproduced in all four engines, the C engine's behavior is recorded,
and either the engines are fixed together or the task records that C behaves this way
and the ports follow it on purpose.

## Context

The breakpoint list lives in `spim_utils` (`src/spim-utils.c`,
`port/python/spimulator_py/spim_utils.py`, `port/rust/src/spim_utils.rs`,
`port/haskell/src/SpimUtils.hs`); the instruction swap lives in `instruction`
(`src/instruction.c`, `port/python/spimulator_py/instruction.py`,
`port/rust/src/instruction.rs`). A C behavior change must be followed in every port
(`CLAUDE.md`, the `port/` entry; `tasks/reference/engine-ports-design.md`).

## The two reports

1. **Empty slot (seen in Rust).** `Machine::set_breakpoint` in
   `port/rust/src/instruction.rs`, called on a text-segment address that holds no
   instruction, stores the breakpoint instruction and returns `None`. `add_breakpoint`
   in `port/rust/src/spim_utils.rs` then prints "No instruction to breakpoint" and
   records nothing, yet the breakpoint instruction stays in memory. Reproduce at the
   REPL: load a short program, then `breakpoint` at a text address past its last
   instruction, then `print` that address.
2. **No list entry (seen in Python).** `format_an_instruction` in
   `port/python/spimulator_py/instruction.py`, given an address whose word is the
   breakpoint instruction while the list has no entry for it, calls
   `spim_utils.delete_breakpoint` (which prints "No breakpoint to delete"), then calls
   itself on the same word, and ends in `RecursionError`. A direct call to
   `instruction.set_breakpoint` reaches it; so would report 1, if Python shares it.

## Plan

1. Write one REPL transcript for report 1 and run it through the C engine and the three
   ports (`port/harness/` has the REPL-transcript comparison). Record the four outputs
   here.
2. Read `set_breakpoint` and `add_breakpoint` in `src/instruction.c` and
   `src/spim-utils.c`: does C restore the slot when there was no instruction?
3. If C leaves the instruction behind too, decide (open question 1). If only a port
   does, fix the port to match C and add the transcript to the harness.
4. For report 2, make the formatter return a line for the breakpoint instruction itself
   when the list has no entry, in whichever engines recurse.

## Open questions

1. If the C engine also leaves the breakpoint instruction on an empty slot, should all
   four engines be fixed (restore the slot when nothing is recorded), or is the C
   behavior kept as is?
