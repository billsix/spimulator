# pgu book: front matter, copyright and licence notice

**Completed:** 2026-12-21, on branch `pgu-port-review-2026-12-21` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21).

**Source:** `tasks/archive/2026/12/21/pgu-port-review.md`, finding 3.

The book had none of upstream's `<bookinfo>` notices, and `pgu/docs/source/conf.py` said
`copyright = "2025, Jonathan Bartlett"`. The GFDL (section 4) asks a modified version to
keep the copyright and licence notices and to add a notice for the modifications.

## What was done

- `pgu/docs/source/index.rst`, before the contents: author, editor and porter;
  "Copyright © 2004 by Jonathan Bartlett" then "Copyright © 2026 by William Emerison Six
  (MIPS/spimulator port)", the order the port chose (`tasks/archive/2026/06/14/`
  `port-pgu-worklog.md`, UPDATE 5); the licence notice verbatim, linking the licence
  appendix; the trademark notice; the "not a reference book" notice with "x86" made
  "MIPS"; a line on what the port changed, pointing at the history appendix (which
  records the port), and the original edition's address. A comment names the source and
  what was left out (ISBN, publisher, purchase notices).
- `conf.py`: `copyright = "2004, Jonathan Bartlett; 2026, William Emerison Six"`.

## Verification

HTML and PDF build with no warning; the PDF shows the notices (after the contents, where
Sphinx places the root page's text).
