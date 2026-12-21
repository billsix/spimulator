# Review the pgu book against upstream, as the x86 book was reviewed

**Status:** in progress

**Priority:** 3

**Difficulty:** 4

## BLUF

`pgu/` is the MIPS rewrite of the Sphinx port of *Programming from the Ground Up*. The
x86 Sphinx port it came from (programmingFromTheGroundUp, branch
`sphinx-port-review-2026-12-21`) was reviewed against the upstream DocBook XML and PDF
on 2026-12-21 and five conversion problems were fixed. Done means each problem is
checked here, fixed where it applies, and the rest recorded with the reason.

## Context

- The upstream source is `pgu/upstreamSource/` (the same XML as the x86 book's).
- `pgu/` was imported from the x86 port at `942acf7f` and rewritten for MIPS at
  `23fa3110`; the rewrite's decisions are in `tasks/archive/2026/06/14/port-pgu.md` and
  `port-pgu-worklog.md` (GUI appendix dropped, `examplesap.rst` added, copyright
  "original author first, the maintainer second").
- Build: `make shell-exec CMD=...` running the `html`/`pdf` recipe's commands (the
  `make html` target depends on `image`).

## Findings

The x86 review's findings, as they apply to the MIPS book (decided with the maintainer's
go-ahead to "use your discretion", William Emerison Six <billsix@gmail.com>,
2026-12-21):

1. **Chapter order** is the pandoc conversion's, as in the x86 book: Records is 13th,
   the appendices are numbered as chapters, and two pages upstream never includes
   (`cch.rst`, `guidelines.rst`) are in the contents. Applies:
   `tasks/pgu-chapter-order-matches-upstream.md`.
2. **Titled notes and warnings**: does not apply. The rewrite has no note or warning
   boxes; their text was rewritten for MIPS into the prose or dropped, so there is no
   title to restore. The intro's keyboard diagram did keep its lost example title:
   `tasks/pgu-intro-example-caption.md`.
3. **Front matter and copyright** are missing, and `conf.py` says 2025. Applies, with
   the port's copyright line: `tasks/pgu-front-matter-and-copyright.md`.
4. **Index**: no `.. index::` entries. Applies, limited to the terms the rewritten text
   still uses: `tasks/pgu-restore-index-entries.md`.
5. **Stray `inkscape inkscape ndcSpace.svg` line** in `pgu/docs/Makefile`: present; the
   top-level `make html` avoids that Makefile, but `pgu/docs/Makefile` still runs it.
   `tasks/pgu-docs-makefile-stray-inkscape-line.md`.
6. **Found by the build, not in the x86 book:** 67 of the worked-examples appendix's 68
   line-range includes had drifted from the code they were written for:
   `tasks/archive/2026/12/21/pgu-examples-appendix-stale-line-ranges.md`; the prose that follows them is
   `tasks/pgu-examples-appendix-prose-after-asm-sweeps.md` (proposed).
