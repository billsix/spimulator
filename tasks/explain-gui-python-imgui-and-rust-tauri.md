# Teaching mode as a GUI: imgui in the Python port, Tauri in the Rust port

**Status:** proposed — needs go-ahead (and answers to the Open questions)

**Priority:** 5

**Difficulty:** 9

**Created:** 2026-12-22 (William Emerison Six <billsix@gmail.com>)

## BLUF

Give the Python and Rust ports a graphical teaching mode: Python with imgui, Rust with
Tauri, as github.com/billsix/towersofhanoi does. The C version stays as it is, meant to
be read from top to bottom. The GUIs carry the same content but show little at once,
with links that open a fuller explanation in a new window or tab. Done means a student
can step a program in either GUI and follow a link for anything the text mode would have
explained.

## Context (read first)

- `tasks/reference/teaching-mode-learner-model.md`: who the learner is, and what each
  level teaches. Its "hide, mark, fade" principle is what the links serve: `new here`
  prints a definition the first time a term appears, where a GUI would show a link.
- `tasks/gui-and-cli-parity-investigation.md`: an earlier proposal for an imgui front
  end with every command-line feature and a memory view. It overlaps (question 2).
- The teaching mode in each port: `port/python/spimulator_py/explain*.py` and
  `port/rust/src/explain*.rs`. Each step's facts are gathered in one structure and
  rendered from it, which is what a GUI needs.
- `tasks/reference/engine-ports-design.md`: the ports must match the C engine's output.
  A GUI is an addition and must not change the text mode.
- In towersofhanoi: `python/src/hanoigame/hanoigl.py` (Python GUI), `rust/tauri/`, and
  `tasks/reference/tauri-frontend-native-look.md`. In
  github.com/billsix/runClaudeInContainer: `tasks/reference/tauri-desktop-apps.md`.

## What was asked for

- **The same content, not all at once.** Something taught for the first time is a link
  to learn more.
- **Static pages** for what does not depend on the running program: anything in a lookup
  table, such as the opcodes. (The dictated request breaks off here, at "anything that's
  in a lookup table, like".)
- **Live pages** for what does: memory addresses and their values, with a choice of hex,
  binary or decimal.
- **Perhaps**, let a person type in arbitrary instructions and execute them.

## Plan

- [ ] **1. Content.** List everything the text mode explains and mark each item static
  or live. Generate the static pages from the sources the text mode uses
  (`include/opcodes.tsv`, the glossary in `src/explain-views.c`), so the wording is
  written once for C, Python and Rust.
- [ ] **2. Design.** Sketch the main window and one page of each kind, and settle which
  links open a window (imgui) or a tab or window (Tauri). Show the maintainer before
  building.
- [ ] **3. One slice in Python:** step a demo, with one static link and the live memory
  page.
- [ ] **4. The same slice in Rust with Tauri.** Keep the Tauri crate outside the port's
  own build, so that building the port needs no web libraries.
- [ ] **5. The rest of the content,** in both.
- [ ] **6. Arbitrary instructions,** if wanted: feed the assembler that the REPL uses.

If it goes ahead, split this into an umbrella with one task per step.

## Verification

The port suites still pass. Each GUI starts under a virtual display and steps a demo,
and the facts it shows match the text mode's for the same step. The look needs the
maintainer, on a real display.

## Open questions

1. Which GUI first? Recommendation: Python; imgui needs no web frontend, so the content
   and links get tested sooner.
2. Should this replace `gui-and-cli-parity-investigation.md`, or stand beside it?
   Recommendation: fold that task's memory view and "every command-line feature" goal
   into this one, and close it.
3. Is typing in and running arbitrary instructions part of the first version?
   Recommendation: no, add it after the links work.
