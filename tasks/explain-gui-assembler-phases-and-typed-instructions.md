# Graphical teaching mode: type instructions, and watch the assembler work

**Status:** proposed; needs go-ahead

**Priority:** 7

**Difficulty:** 6

**Created:** 2026-12-23

## BLUF

The two graphical teaching modes load, step and explain a program. Three things from the
original request are not in them yet: typing in an instruction and running it, watching
the assembler's phases one after another, and the last few command-line options. Done
means both programs have them, and the session comparison covers them.

## Context (read first)

- `tasks/reference/explain-gui-design.md`: how the programs are built. New behavior goes
  into the two sessions first (`port/python/spimulator_gui/session.py`,
  `port/rust/src/session.rs`), where `port/harness/compare_sessions.py` can test it.
- The request: `tasks/archive/2026/12/23/explain-gui-python-imgui-and-rust-tauri.md`.
  The maintainer decided on 2026-12-22 that typed instructions were not for the first
  version.

## What is missing

1. **Typed instructions.** The REPL assembles a line typed at its prompt; the session
   would do the same and then step it.
2. **The assembler's phases.** "What the assembler did" shows the finished syntax tree
   and listing. The request was to step through scan, parse, syntax tree, emit and
   relocation, with memory shown filling up. The listing's events are in order already,
   so the emit phase could be replayed from them.
3. **Options with no menu item:** another exception handler file (the session accepts
   `handler_file`), and the sizes and limits of the memory segments
   (`Documentation/spimulator.1`).

## Open questions

1. Should typed instructions run in the loaded program, changing its registers, or in an
   empty machine of their own? Recommended: in the loaded program, as the REPL does.
