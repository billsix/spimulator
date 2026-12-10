# Compute `.word b - a` (a difference of two labels) instead of rejecting it

**Status:** proposed — needs go-ahead

**Priority:** 6

**Difficulty:** 5

**Created:** 2026-12-10, by the agent in the overnight batch the maintainer (William
Emerison Six <billsix@gmail.com>) authorized that day, as the follow-up to
`tasks/archive/2026/12/10/word-label-difference-expression.md`.

## BLUF

Since 2026-12-10 a data expression may add one label; `.word second - first` is an
assembly error ("Only one label may appear in an expression"), where it used to
assemble silently to `second`. Upstream SPIM computed it when both labels were defined
earlier in the source, and GNU `as` computes it for labels in one section. Done = a data
expression may add and subtract labels (each with coefficient +1 or -1, so
`(end - start) / 4` stays an error unless the design takes it on), the C engine and every
port agree, the AST printers show the terms, and the regression case
`label_expression` is updated.

## Context

- Why it is not a one-line change: the parser builds an AST and addresses are assigned
  only when `emit_ast` walks it, so at parse time every label of the current file reads
  as 0. The expression's one label rides in `immediate_expression.symbol` and is patched
  by `record_data_uses_symbol` / `resolve_label_uses` (`src/symbol-table.c`), which
  overwrite the datum with `address + offset`.
- A design that fits: carry a short list of (label, sign) terms on the expression; at
  emit, write the constant, and for each term add `sign * address`, at once if the label
  is defined by then, else through a label use that adds rather than overwrites (a
  `sign` field on `label_use`). The `-print-ast`/`-print-ast-json` output and their
  goldens (`tests/golden.ast_parity*.txt`) change with it, in all four engines.
- The Forth rungs (`examples/src/lang/forth/`) hand-count offsets; they could use label
  differences after this (optional).

## Open questions

1. Is a difference with a forward label worth the `label_use` change, or is "both labels
   defined above the directive" (upstream's reach) enough? The agent leans to forward
   labels too, since `emit_ast` defers everything and "defined above" would be a
   surprising rule.
