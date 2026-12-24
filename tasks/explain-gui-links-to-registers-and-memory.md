# Graphical teaching modes: a register or an address is a link to its window

**Status:** proposed; waits for the answers below

**Priority:** 3

**Difficulty:** 5

**Created:** 2026-12-24 (William Emerison Six <billsix@gmail.com>)

## BLUF

In all three graphical teaching modes (C, Python, Rust), a click on a register brings the
Registers window to the front, and a click on a memory address brings the Memory window
to the front with that address in the middle of it. The learner no longer scrolls or
types an address. Done means every place in the table below is a link in all three.

## Context (read first)

- `tasks/reference/explain-gui-design.md`: how the programs are built. The three sessions
  (`gui/session.c`, `port/python/spimulator_gui/session.py`, `port/rust/src/session.rs`)
  must answer alike; `port/harness/compare_sessions.py` compares them.
- The windows: `gui/window.c`, `port/python/spimulator_gui/app.py`,
  `port/rust/tauri/frontend/main.js`. `make gui-check` opens and steps all three;
  `gui/web/check-page.mjs` checks the C one in a browser.

## What is there now

| Place | Now | Wanted |
| -- | -- | -- |
| This step: a register in the instruction | a link to its explanation page | Registers |
| This step, In detail: `read $t0`, `wrote $t0` | plain text | Registers |
| This step: `=> $t0 = 5` | plain text | Registers |
| This step, In detail: `4 bytes at 10010000`, and the instruction's address | plain text | Memory |
| Registers: a value that is an address (`$sp`, `$ra`, `pc`, a pointer) | plain text | Memory |
| Memory: a word that holds an address (a saved `$ra` or `$fp`, a pointer) | plain text | Memory, at that address |
| Memory: the `<- $sp` and `<- $fp` marks | plain text | Registers |
| Program: the column of addresses (Rust shows it) | plain text | Memory |

A register's name in the Registers window keeps its link to its explanation page, and so
do the registers named inside explanation pages.

## Plan

1. **The sessions.** For an address, answer with the region it is in ("stack", "data",
   "program") or, outside those, the words on both sides of it. Today "an address" starts
   *at* the address (`session_memory`, 64 words), so it could never be in the middle. The
   stack and program regions already have names beside their words, so prefer them.
   `DATA_WORDS_MAX` cuts the data region short; an address past the cut needs the second
   form. Say too whether a value is an address. Add both to `compare_sessions.py`.
2. **The C and Python windows.** One function each, `show_register(number)` and
   `show_address(address)`: open the window if it is collapsed, bring it to the front, and
   scroll with 0.5, the middle (`gui_scroll_here`). `gui_focus_next_window` exists;
   uncollapsing needs a new wrapper function. `scroll_stack`, which follows `$sp`, must
   not scroll away again in the same frame. A row near the end of a region can only be
   centered with empty space after it.
3. **The Rust window** is a page whose parts never cover each other: scroll the part and
   the row into view (`scrollIntoView({block: "center"})`). From an explanation, which is a
   window of its own, bring the main window forward first.
4. **Checks:** in `port/gui/check.sh` and `check-page.mjs`, click an address and compare
   the picture; the session comparison covers the rest.

**An older step:** Memory shows memory as it is now, also when an earlier step is on
screen, and says so. A link from an older step can therefore lead to a value that has
changed since. The note stays next to it.

## More in the same spirit

Recommended with this task, because they reuse its two functions:

1. **The row lights up** for a second on arrival, so the eye finds it.
2. **Resting the pointer on a register or an address shows its value**, so that a glance
   needs no click and no window moves.
3. **A Back button in Memory**, as the explanations have, to return from a followed
   pointer to where one was.
4. **C variables and labels** are links to their address, wherever they are named.
5. **An instruction in Memory's program region** is a link to its line in Program, and so
   is the instruction in This step. The line is put in the middle.
6. **Addresses in the simulator's messages** ("Bad address in data/stack read:
   0x00000000") and in "What the assembler did".

Recommended as a task of its own, because the sessions have to search the kept steps:

7. **"Who changed this?"** From a register or a word of memory, go to the step that last
   wrote it. It answers the question a learner asks most when a value is wrong.

## Open questions

1. In This step, a click on a register opens its explanation today. Should it go to
   Registers instead, where the register's name still opens the explanation? Recommended:
   yes.
2. Should any value that lies inside the program's memory be a link, not only those in
   `$sp`, `$fp`, `$gp`, `$ra` and `pc`? Recommended: yes; a pointer in `$t0` or on the
   stack is the case that teaches most. A plain number would rarely be mistaken for one,
   because the program's memory starts at 0x00400000.
3. Should the address of an instruction (`pc`, `$ra`) go to Memory like every other
   address, with the source line one more click away (extra 5)? Recommended: yes, one
   rule for all addresses.
4. Should extras 1 to 6 be part of this task? Recommended: yes.
5. Should extra 7, "Who changed this?", get its own task? Recommended: yes.
