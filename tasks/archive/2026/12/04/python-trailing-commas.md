# Python: wrapped calls stack one argument per line (trailing commas)

**Created:** 2026-12-04 (William Emerison Six <billsix@gmail.com>). **Done:**
2026-12-04, overnight batch, branch `overnight-2026-12-04`.

## What was done

The shared Python coding standard says a wrapped call, signature or display stacks its
items one per line, by a trailing comma after the last item
(github.com/billsix/runClaudeInContainer
`tasks/reference/coding-standards/python-coding-standard.md`, "A wrapped call stacks its
arguments one per line"). The shared tool `add_trailing_commas.py` (same repository,
`tasks/reference/`) added the commas, and `ruff format` stacked them.

- **Scope:** every tracked `.py` file of this repository's own: `port/` (the Python
  port, the harness, the Haskell port's generator), `tools/`, `tasks/adhoc/` and
  `pgu/docs/source/conf.py`. Left out: `pgu/upstreamSource/` and `pgu/src/*.py` (the
  imported book's own listings, never formatted), and the shared tools kept
  byte-identical to their canonical copies in runClaudeInContainer
  (`tools/check_local_annotations.py`, `tools/ci_local.py`,
  `tools/c_designated_init_check.py`, `tools/c_dispatch_check.py`).
- **Baseline:** 3 file(s) had drifted from the pinned ruff; commit `435f8e7` formatted
  them first.
- **Commits:** 113 commas in 18 files, then `ruff format` (`6af89c2`). A second run of
  the tool added nothing. The format commits are in `.git-blame-ignore-revs`.
- **Gates:** `entrypoint/format.sh` and `port/python/lint.sh` clean (ruff, ty, the
  annotation checker, 38 harness doctests); `make image` passed (393 meson tests, every
  port against the C engine among them, then 56 and 56 regression runs under UBSan and
  ASan). The format gate also rewrapped a comment in `src/ast.c` that the same night's
  statement-line change had left too long; that went in a commit of its own.
