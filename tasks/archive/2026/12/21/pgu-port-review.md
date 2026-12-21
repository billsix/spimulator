# Review the pgu book against upstream, as the x86 book was reviewed

**Completed:** 2026-12-21, on branch `pgu-port-review-2026-12-21` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21: "make a task equivalently in the
spimulator port of the book ... use your discretion").

`pgu/` is the MIPS rewrite (`23fa3110`) of the x86 Sphinx port of *Programming from the
Ground Up*, imported at `942acf7f`. The x86 port (programmingFromTheGroundUp, branch
`sphinx-port-review-2026-12-21`) was reviewed the same day against the upstream DocBook
XML and PDF; each of its findings was checked here, and the pgu build turned up one of
its own.

## Findings and what became of them

1. Chapter order left by the pandoc conversion (Records 13th, appendices numbered as
   chapters, two non-book pages in the contents): fixed,
   `tasks/archive/2026/12/21/pgu-chapter-order-matches-upstream.md`.
2. Titled notes and warnings: do not apply (the rewrite has no such boxes). The intro's
   keyboard diagram had lost its title: fixed,
   `tasks/archive/2026/12/21/pgu-intro-example-caption.md`.
3. No front matter, and `conf.py` said "2025, Jonathan Bartlett": fixed with the port's
   copyright line second, `tasks/archive/2026/12/21/pgu-front-matter-and-copyright.md`.
4. No index: 285 of upstream's 775 terms restored where the MIPS text still uses them,
   `tasks/archive/2026/12/21/pgu-restore-index-entries.md`.
5. Stray `inkscape inkscape ndcSpace.svg` line in `pgu/docs/Makefile`: removed,
   `tasks/archive/2026/12/21/pgu-docs-makefile-stray-inkscape-line.md`.
6. Found by the build: 67 of the worked-examples appendix's 68 line-range includes had
   drifted from their code; repointed,
   `tasks/archive/2026/12/21/pgu-examples-appendix-stale-line-ranges.md`. The prose
   around the asm listings still describes the pre-sweep code:
   `tasks/pgu-examples-appendix-prose-after-asm-sweeps.md` (proposed, needs go-ahead).

## How it was checked

The book was built with `tasks/adhoc/pgu-port-review/build_check.sh` (deleted with this
archive; it ran the `html`/`pdf` recipes' commands into a scratch directory) in the
host-built full image: the locally built `spimulator` image was a minimal one, without
Sphinx, so `make shell-exec` could not build the book. Final build: no warning, no
unresolved reference.

## Second pass: tables and formatting

The maintainer asked whether tables and formatting had really been checked (William
Emerison Six <billsix@gmail.com>, 2026-12-21). In the x86 book a comparison of every
rendered page with the XML (programmingFromTheGroundUp
`tasks/archive/2026/12/21/sphinx-port-review.md`, "Second pass") found errors this book
inherited, fixed here:

- The three figures it keeps had lost upstream's captions; they are `figure`s with the
  caption in italics.
- The ASCII table's `+` and `-` cells were empty, `&` and `'` shared a cell, and `"` and
  `'` came out curly.
- 42 book titles in "Moving On from Here" had lost their italics.
- The licence's addendum template had lost its "©".

The x86 book's other second-pass findings do not apply: the footnote, the GDB table
title and the `lseek` row are in passages the MIPS rewrite replaced.
