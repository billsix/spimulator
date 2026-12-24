# Graphical teaching modes: go to the step that last changed a register or a word

**Status:** proposed; needs go-ahead

**Priority:** 5

**Difficulty:** 5

**Created:** 2026-12-24 (William Emerison Six <billsix@gmail.com>)

## BLUF

From a register or a word of memory, one click goes to the step that last wrote it. It
answers the question a learner asks most when a value is wrong: "who changed this?" Done
means all three graphical teaching modes have it, and the session comparison covers it.

## Context (read first)

- `tasks/reference/explain-gui-design.md`: how the programs are built.
- The links to registers and addresses, which this adds to, are done
  (`tasks/archive/2026/12/24/explain-gui-links-to-registers-and-memory.md`). The windows
  have functions that show a register, an address and a line.
- The sessions keep the last 1,000 steps. Each has the registers it wrote and the
  address and width of the memory it touched, so nothing new needs recording.

## Plan

1. In the three sessions, a command that shows the last kept step, at or before the one
   on screen, that wrote register N, or any byte of the word at an address. System calls
   that write memory (`read_string`, `read`) need checking: they may not be recorded as
   a write.
2. In the windows, an entry in a right-click menu on a register or a word.
3. When no kept step wrote it, say so: it has its value from the start, or the step is
   older than those kept.

## Open questions

1. Should it be a right-click menu, so that a plain click keeps its one meaning?
   Recommended: yes.
