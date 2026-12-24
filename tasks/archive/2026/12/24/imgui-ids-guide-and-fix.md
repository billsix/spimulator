# Dear ImGui's IDs: study them, write down how to choose them, fix the clashes here

**Status:** done, 2026-12-24

**Created:** 2026-12-24 (William Emerison Six <billsix@gmail.com>)

Dear ImGui makes a widget's ID from its label and the scope it is in. In the C window,
two `$sp` links under "In detail" had the same ID: `draw_detail` numbered the registers
0, 1, 2, and `draw_linked_line` had just numbered the parts of the instruction 0, 1, 2
in the same scope. The Python window had such clashes too, with `$t0`.

**What a clash does**, measured with a small program on the vendored version (1.92.5): a
click on the first of the two works and a click on the second does nothing. Two text
fields with one ID both take what is typed.

**The rule that fixes it:** a function that draws several widgets takes an ID from its
caller and draws in a scope of that name. `draw_paragraph`, `draw_linked_line` and
`draw_linked_text` in `gui/window.c`, and `linked_line` and `linked_text` in
`port/python/spimulator_gui/app.py`, now do. The guide to choosing IDs is in
github.com/billsix/runClaudeInContainer
`tasks/reference/imgui-native-and-webassembly.md`, "Widget IDs: when to push one", with
the same text in github.com/billsix/runCrushInContainer.

**The check:** `make gui-check` steps two demos 80 times with the assembler's listing
and every section open, and fails if two buttons, links, selectables, collapsing headers
or closed combos of a frame have the same ID. Text fields, menus and tabs are not
watched. On the code from before the fix it reported clashes in the C window (`$sp`,
`$fp`, `$a0`, `$at`) and in the Python one (`$t0`); after the fix it reports none. It is
in `gui/imgui-wrapper.cpp` (class `IdCheck`) and `port/gui/check_ids.py`;
`tasks/reference/explain-gui-design.md`, "Widget IDs", describes it.

The maintainer's three other projects that draw with Dear ImGui were read for clashes.
Each got a task: towersofhanoi and Programming3DComputerGraphics
`tasks/imgui-widget-ids-check.md`, geometricalgebra
`tasks/imgui-ids-for-labels-from-data.md`.

The work is in one commit with `explain-gui-code-links-show-the-program-too`, since both
changed the same functions.
