# Teaching mode L1: use a bracket's C statement as a heading

**Status:** in progress (go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-22,
away batch)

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

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-22)

1. In addition: the bracket's C statement becomes a heading for its instructions, and
   full-line comments stay as the larger-step headings.
