# Graphical teaching modes: a link to code shows the Program window's line too

**Status:** proposed; one open question

**Priority:** 3

**Difficulty:** 3

**Created:** 2026-12-24 (William Emerison Six <billsix@gmail.com>)

## BLUF

A click on a code label (`main`, `beginningOfLoop`) brings Memory to the front with that
address in the middle. The same click should also bring Program to the front, with the
line of source at that address in the middle and lit up. Done means it does so in the C,
Python and Rust windows, and the display checks test it.

## Context (read first)

- `tasks/reference/explain-gui-design.md`, "Links between the windows".
- The answer is already there: `locate ADDRESS` in every session gives the `file` and
  `line` of the instruction at the address, or 0 and 0 when it holds none or its file is
  not shown (the start-up code). No session has to change.
- The functions to join: `show_address` and `show_line` in `gui/window.c`,
  `port/python/spimulator_gui/app.py`, and `showAddress` and `showLine` in
  `port/rust/tauri/frontend/main.js`.

## Plan

1. When `locate` gives a line that Program shows, `show_address` shows that line too.
   This covers every link to an instruction: a label, `$ra`, `pc`, an address in the
   listing. The maintainer asked for "a label for code or something"; one rule for all
   of them is the simplest to learn.
2. Two things are lit up at once, which the windows do not allow today: a new mark
   clears the old one (`mark_afresh`, `mark`), and one name holds the window to raise
   (`window_to_raise`). Both windows have to be raised, Memory last, since it is the one
   that has the keyboard after the click today.
3. Memory's Back button returns Memory only. Program stays where it is.
4. Checks: `port/gui/check.sh` and `gui/web/check-page.mjs` click the value of `pc`
   already; look for the lit-up line in Program as well.
5. Change decision 3 in the design document's account: the source line is no longer one
   more click away.

## Open questions

1. A label of **data** (`nl: .asciiz "\n"`) has a line in the source too, but `locate`
   gives none, because only instructions keep their line. Should a click on it show its
   line in Program as well? Recommended: yes. It needs the line of each label from
   `src/explain-source.c` and its two ports, so it is the larger half of the work.
