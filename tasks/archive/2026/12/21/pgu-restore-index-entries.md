# pgu book: restore upstream's index entries where the text still uses them

**Completed:** 2026-12-21, on branch `pgu-port-review-2026-12-21` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21).

**Source:** `tasks/archive/2026/12/21/pgu-port-review.md`, finding 4.

Upstream marks 775 index terms; the x86 port's conversion dropped them all, so the pgu
book, rewritten from it, had no index.

## What was done

- `tasks/adhoc/pgu-restore-index-entries/insert_index.py`, the x86 book's one-off script
  (programmingFromTheGroundUp `tasks/archive/2026/12/21/book-restore-index-entries.md`)
  pointed at `pgu/`, aligned each chapter's XML with its reStructuredText and placed
  each term as an `.. index::` entry at the start of its block (paragraph, whole list,
  section body), with one rule added for the rewritten text: a term is kept only when
  its primary text, as whole words or their plural, occurs in the port's passage from
  that block to the end of the paragraph the term aligned to. A first cut matched
  substrings and kept x86's `ret` and `call` against "return" and "calls"; whole-word
  matching replaced it before anything was committed.
- 285 terms kept in 141 directives; 485 dropped (x86 instructions and registers, and
  passages the rewrite replaced), listed per chapter in
  `tasks/adhoc/pgu-restore-index-entries/data/dropped/`. The GUI appendix, dropped by
  the port, was skipped. A second run changed nothing.
- Remaining looseness, accepted: an x86 instruction name that is also an English word
  ("call") is kept where the MIPS text uses the word.

## Verification

HTML and PDF build with no warning and no unresolved reference; `genindex.html` has 271
entry links, the PDF ends with an index, and no `.. index::` text leaked into a page.
