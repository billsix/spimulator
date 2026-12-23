# Teaching mode as a GUI: imgui in the Python port, Tauri in the Rust port

**Status:** in progress; the design is written and waits for the maintainer (Open
questions)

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
- This task absorbed an earlier proposal,
  `tasks/archive/2026/12/22/gui-and-cli-parity-investigation.md` ("Also in scope"
  below).
- The assembler reports its steps as events (`src/assembler-event.c`: label definitions,
  text instructions, data bytes), a ready source for a view of what is added to memory
  and when.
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
- **Later**, let a person type in arbitrary instructions and execute them.

### Also in scope, from the earlier proposal

- **Every command-line feature is reachable from the GUI**, whose flags are listed in
  `Documentation/spimulator.1`.
- **Load a file and step through the assembler's phases** (scan, parse, syntax tree,
  emit, relocation) with the memory space shown filling up, then run and step the
  program. What each phase shows, and where it can pause, is to be worked out in step 2.
- The earlier proposal considered imgui inside the C program or a separate process
  speaking a protocol. Neither is needed: each GUI lives in a port and reads that port's
  own state.

## Plan

- [x] **1a. The list** (2026-12-23): "What goes where" in
  `tasks/reference/explain-gui-design.md`.
- [ ] **1b. The static pages.** Generate the static pages from the sources the text mode
  uses (`include/opcodes.tsv`, the glossary in `src/explain-views.c`), so the wording is
  written once for C, Python and Rust.
- [x] **2. Design** (2026-12-23): sketches of the main window and one page of each kind,
  and how a link opens, in `tasks/reference/explain-gui-design.md`. **Stopped here to
  show the maintainer before building.**
- [ ] **3. One slice in Python:** step a demo, with one static link and the live memory
  page.
- [ ] **4. The same slice in Rust with Tauri.** Keep the Tauri crate outside the port's
  own build, so that building the port needs no web libraries.
- [ ] **5. The rest of the content,** in both, then the assembler-phase view and the
  remaining command-line features.
- [ ] **6. After the first version:** arbitrary instructions, fed to the assembler that
  the REPL uses.

If it goes ahead, split this into an umbrella with one task per step.

## Verification

The port suites still pass. Each GUI starts under a virtual display and steps a demo,
and the facts it shows match the text mode's for the same step. The look needs the
maintainer, on a real display.

## Decisions

All (William Emerison Six <billsix@gmail.com>, 2026-12-22):

- Python with imgui is built first, then Rust with Tauri.
- The earlier GUI investigation is folded in here and closed.
- Running arbitrary instructions is not part of the first version.

## Open questions

All about `tasks/reference/explain-gui-design.md`:

1. Is the main window's step panel the right amount of text (the instruction as C, what
   changed, one sentence, then links)? Recommended: yes, and judge it again in the first
   slice.
2. Should a followed link reuse one explanation window, with Back, and open another only
   on Ctrl-click? Recommended: yes; a new window for every link soon covers the program.
3. May the glossary's text move to one data file that the C, Python and Rust versions
   are generated from? Recommended: yes, so that the pages and the text mode cannot
   differ.
