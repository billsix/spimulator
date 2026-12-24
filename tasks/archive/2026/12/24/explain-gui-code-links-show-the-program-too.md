# Graphical teaching modes: a link to code shows the Program window's line too

**Status:** done, 2026-12-24

**Created:** 2026-12-24 (William Emerison Six <billsix@gmail.com>)

A click on an address or a label used to bring only Memory to the front. In the C,
Python and Rust windows, and in the browser, it now also brings Program forward with the
line of source at that address in the middle, lit up together with the row in Memory.
One rule covers every link that has a line: a label, `pc`, `$ra`, an address in the
listing. Memory is raised last, and its Back button returns Memory only.

**Labels of data** (`nl: .asciiz "\n"`) show the line that defines them, which the
maintainer chose on 2026-12-24. `locate` in the three sessions gave a line only for an
instruction, so each now keeps the file and line of every label. The C session has them
from the assembler's own report. The Python and Rust sessions read the listing, which
has the line but not the file, so they look for the label on that line of each file in
turn.

**Checks:** `port/harness/compare_sessions.py` has a case, `data-labels`, with labels at
odd addresses, two on one line and one after the last instruction; the sessions give the
same answers. `port/gui/check.sh` and `gui/web/check-page.mjs` click the value of `pc`
and look for both lit-up lines.

The behavior is described in `tasks/reference/explain-gui-design.md`, "Links between the
windows".
