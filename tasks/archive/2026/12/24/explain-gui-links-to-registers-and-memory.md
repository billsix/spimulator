# Graphical teaching modes: a register or an address is a link to its window

**Status:** done 2026-12-24 (asked for by William Emerison Six <billsix@gmail.com>)

In all three graphical teaching modes (C, Python, Rust), a click on a register brings
the Registers window to the front, and a click on a memory address brings the Memory
window to the front with that address in the middle. The learner no longer scrolls or
types an address. How it works is in `tasks/reference/explain-gui-design.md`, "Links
between the windows".

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-24)

The maintainer took every recommendation:

1. In This step, a click on a register goes to Registers. The register's name there
   still opens its explanation.
2. Any value that lies inside the program's memory is a link, not only those in `$sp`,
   `$fp`, `$gp`, `$ra` and `pc`.
3. The address of an instruction goes to Memory like every other address, with the
   source line one more click away.
4. Six extras were part of the task: the row lights up on arrival; resting the pointer
   on a register or an address shows its value; Memory has a Back button; C variables
   and labels lead to their address; an instruction leads to its line in Program;
   addresses in the simulator's messages and in "What the assembler did" are links.
5. "Who changed this?" is its own task, `tasks/explain-gui-who-changed-this.md`.

## What was done

- **The sessions** (`gui/session.c`, `port/python/spimulator_gui/session.py`,
  `port/rust/src/session.rs`) got two commands, `locate` and `links`, and the state got
  `segments`. The region "an address" shows the words on both sides of the address; it
  used to start at it. `port/harness/compare_sessions.py` runs the new commands on every
  example program.
- **The windows** draw what the sessions say. In This step, `line 90` after the
  instruction leads to the line in Program. The words "an address", which the teaching
  mode writes in place of a pointer's value, lead to the address they stand for.
- **In the Rust window**, an instruction in memory stays on one line. It was wrapped
  over five, so that few instructions fitted. "What the assembler did" covers the whole
  window there, so a link in it closes it.
- **Not a link:** the largest and the least `int32_t`, although both lie in memory, and
  the registers in the program's own text.

## Verification

- The session comparison: 106 programs and cases, no difference between C, Python, Rust
  and the WebAssembly build.
- `make gui-check` and the browser check now also click the value of `pc` and look for
  the lit-up row in the middle of the memory; all passed.
- By hand on a virtual display, in pictures: each kind of link in the three windows,
  Back, the listing, an exception's message, and in the C window an address whose Memory
  window was both collapsed and behind the Source window.
