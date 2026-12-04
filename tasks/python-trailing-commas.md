# Python: wrapped calls stack one argument per line (trailing commas)

**Status:** in progress (overnight batch, 2026-12-04)

**Priority:** 3

**Difficulty:** 2

**Created:** 2026-12-04 (William Emerison Six <billsix@gmail.com>)

## BLUF

The shared Python coding standard says a wrapped call, signature or display stacks its
items one per line, by a trailing comma after the last item
(github.com/billsix/runClaudeInContainer `tasks/reference/python-coding-standard.md`, "A
wrapped call stacks its arguments one per line"). Add those commas with the shared tool
`add_trailing_commas.py` (same repository, `tasks/reference/`), then `ruff format`. Done
means a second run of the tool adds nothing and the gates pass.

## Scope

every tracked `.py` file of this repository's own: `port/` (the Python port, the
harness, the Haskell port's generator), `tools/`, `tasks/adhoc/` and
`pgu/docs/source/conf.py`. Left out: `pgu/upstreamSource/` and `pgu/src/*.py` (the
imported book's own listings, never formatted), and the shared tools kept byte-identical
to their canonical copies in runClaudeInContainer (`tools/check_local_annotations.py`,
`tools/ci_local.py`, `tools/c_designated_init_check.py`, `tools/c_dispatch_check.py`).

## Progress

- [x] `ruff format` on the 3 file(s) that had drifted from the pinned ruff (commit
  `435f8e7`).
- [x] The tool added 113 commas in 18 files (this commit).
- [ ] `ruff format`, then the gates.
