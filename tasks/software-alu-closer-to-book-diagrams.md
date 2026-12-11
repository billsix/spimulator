# Software ALU: closer to the books' diagrams

**Status:** proposed — do not start until the previous task is done

**Priority:** 6

**Difficulty:** 4

**Created:** 2026-12-11 (William Emerison Six <billsix@gmail.com>).

**Depends on:** `tasks/apue-c-subset-reference-for-the-alu.md`.

## BLUF

The software ALU is for learning, so its C should follow the circuit diagrams in
Patterson & Hennessy (*Computer Organization and Design*, chapter 3 and appendix A) as
closely as C allows: one function per box in a figure, named as the figure names it,
wired as the figure wires it. That may mean dropping helpers that do not appear in a
diagram, such as the bitwise-operation function (the maintainer, 2026-12-11: "we may not
even want something like the bitwise function"). Done = each ALU function cites the
figure it implements, and every helper that has no figure is either removed or kept with
a written reason.

## Plan

1. List the figures the ALU follows and map each `src/alu.c` function onto them; list
   the helpers with no figure.
2. Propose the changes (a table: function, figure, keep / rewrite / remove) and wait for
   the maintainer's answer.
3. Apply them in the subset from `tasks/reference/teaching-c-subset.md`.

## Open questions

To be written in step 2, once the mapping exists.
