# pgu book: chapters and appendices in upstream's order

**Status:** in progress (go-ahead William Emerison Six <billsix@gmail.com>, 2026-12-21)

**Priority:** 3

**Difficulty:** 2

**Source:** `tasks/pgu-port-review.md`, finding 1.

## BLUF

Put `pgu/docs/source/index.rst`'s chapters in upstream's order, letter the appendices
in the PDF, and take `cch.rst` and `guidelines.rst` out of the contents. Done means
the HTML and PDF contents read chapters 1 to 13 and appendices in upstream's order.

## Plan

- Chapters: intro, memory, firstprog, functions, files, records, robust, linking,
  memoryint, counting, otherlang, optimization, wherenext.
- Appendices (upstream's, less the dropped GUI appendix; the port's own
  `examplesap.rst` placed after the GDB appendix, before the history): instructionsap,
  syscallap, asciiap, ctranslationap, gdbap, examplesap, historyap, fdlap,
  dedicationap. HTML-only toctree; `latex_appendices` in `conf.py`.
- `cch.rst`, `guidelines.rst`: `:orphan:` with a comment saying why.
