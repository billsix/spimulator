# The pgu book includes code by named regions

**Done 2026-12-23.** Asked for by William Emerison Six <billsix@gmail.com>. All 93
listings of the pgu book now name a `doc-region-begin` / `doc-region-end` pair in the
source; 68 of them, all in `pgu/docs/source/examplesap.rst`, had selected by line number
or by a line of code. The rule: github.com/billsix/runClaudeInContainer
`tasks/reference/sphinx-book-conventions.md`, "Include code by a named region, never by
line number".

- **The test** `book_regions` (suite `regression`) runs `tools/check_sphinx_regions.py`,
  vendored from runClaudeInContainer. The Dockerfile copies the book's pages and all of
  `pgu/src` in for it.
- **Mechanical part:** a script put the markers in and rewrote the page, and compared
  what every listing showed before and after. Listings that start at a routine now also
  show the comment with its C signature.
- **Listings that were wrong, now fixed.** `libstdlib.asm` showed a comment and a
  `.data` section under "exit's reverse-walk loop"; it now shows the loop.
  `fizzbuzz.asm` stopped after the first branch of the ladder it describes. In
  `memoryint.rst`, the listing for `allocate` showed `allocate_init`, because Sphinx
  takes the first line that contains the name; that region is now `record heap start`.
  About fifteen others ended inside a statement, on a label or on a blank line.
- **Narration quoted in the book** prints line numbers. In `print1through10.asm` and
  `fibonacci.asm` the begin marker took the place of a blank line, so nothing below it
  moved. The `fibonacci` quotation was already stale and was taken again.
- **Prose** that named line ranges of `wc.asm`, also stale, names the loop's label
  instead.
- **Checked:** `make html` on the committed branch. The image passed all 437 tests, the
  sanitizer and software-ALU runs included, and Sphinx built the book with no warning.
