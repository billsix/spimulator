# Teaching mode L1: use a bracket's C statement as a heading

**Status:** proposed — needs go-ahead

**Priority:** 7

**Difficulty:** 3

**Source:** `tasks/archive/2026/12/21/asm-procedure-symbol-tables-and-brackets.md`,
decision 6.

## BLUF

The example asm now marks each multi-instruction C statement with a bracket
(`# -.  i = 0` … `# -'`), but the teaching mode's L1 view still takes its group headings
only from full-line comments. Done means L1 groups the instructions of a bracket under
its C statement, in the C engine (`src/explain-source.c`) and the three ports, with the
goldens regenerated and the port harness agreeing.

## Open questions

1. Should a bracket's statement replace the full-line-comment heading in L1, or be shown
   in addition to it? (Recommended: in addition; full-line comments name larger steps.)
