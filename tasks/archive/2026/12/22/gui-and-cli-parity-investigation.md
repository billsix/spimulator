# A GUI with every command-line feature, and an imgui view of memory (superseded)

**Status:** superseded 2026-12-22 by `tasks/explain-gui-python-imgui-and-rust-tauri.md`;
no work was done under this task.

**Created:** 2026-11-14 (William Emerison Six <billsix@gmail.com>)

This proposed investigating a graphical front end with every command-line feature, able
to load an assembly file, step through the assembler's phases while showing memory, and
then run and step the program. It left open whether the GUI should be imgui inside the C
program or a separate process speaking a protocol.

The maintainer chose to fold it into the teaching-mode GUI task (William Emerison Six
<billsix@gmail.com>, 2026-12-22). That task carries the goals (every command-line
feature, the assembler-phase view, the memory view) and the two sources found here: the
assembler's events (`src/assembler-event.c`) and the per-step facts in
`src/explain-views.c`. The architecture question fell away, because each GUI lives in a
port and reads that port's state.
