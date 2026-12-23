# The pgu book includes code by named regions

**Status:** in progress **Priority:** 2 **Difficulty:** 4

## BLUF

`pgu/docs/source/examplesap.rst` has 68 `literalinclude`s that select by line number or
by a line of code, so an edit to an example silently changes what the book shows. Give
each listing a `doc-region-begin` / `doc-region-end` pair in the example, make the page
name it, and make a test fail if a listing ever selects by position again.

## Context

- Asked for by William Emerison Six <billsix@gmail.com>, 2026-12-23. The rule:
  github.com/billsix/runClaudeInContainer `tasks/reference/sphinx-book-conventions.md`,
  "Include code by a named region, never by line number".
- The other chapters of the book already use named regions.

## Plan

1. `tasks/adhoc/sphinx-named-regions/convert.py` inserts the markers and rewrites the
   page. It prints every listing whose text changes.
2. Listings that today start or end inside a statement, or show the wrong lines, get
   whole-statement edges.
3. Vendor `check_sphinx_regions.py` into `tools/` and run it as a meson test.
4. The narration the book quotes prints line numbers: keep them right.
