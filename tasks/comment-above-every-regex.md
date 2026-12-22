# A comment above every regular expression

**Completed:** 2026-12-22, on branch `regex-comments-2026-12-22` (William Emerison Six
<billsix@gmail.com>, 2026-12-22: approved the fan-out,
`tasks/archive/2026/12/22/comment-above-every-regex-fan-out.md` in
github.com/billsix/runClaudeInContainer).

## What was done

Every regular expression in this repository's own code got a plain-words comment above
it, per "A regular expression gets a comment above it" in
github.com/billsix/runClaudeInContainer `tasks/reference/code-style-conventions.md`.
`tasks/adhoc/comment-above-every-regex/discover.sh` (the fan-out's discovery script,
plus `--extended-regexp` and the C, JavaScript and Emacs Lisp idioms) listed 34 sites in
`data/regex-sites.txt`; 18 comments were added. The script and its list were removed
when this task was archived; they are in the work commit.

- `Makefile` and `pgu/Makefile`: each `help` target's `grep --extended-regexp` (which
  lists the targets with a `## description` comment) got a comment above `.PHONY: help`,
  outside the recipe.
- `.githooks/pre-commit`, `port/harness/compare_engines.py`, `tests/run-test.sh` (the
  listing data events, the level-1 narration filter, the glossary-term check),
  `tools/check_asm_canonical.py` and `tools/check_man_page.py` got comments; a run of
  pattern constants defined together (`BASE_OFFSET`/`LABEL_PLUS`/`GROUP`, the seven in
  `check_man_page.py`) got one comment naming each, and `LITERAL`'s existing one-line
  comment was extended.
- Already commented: the directive-completion patterns in
  `entrypoint/dotfiles/.emacs.d/mips-spim-ts-mode.el`, `NUMBER` in `compare_engines.py`,
  both patterns in `tools/add_port_lines.py`, and `C_FUNCTION` in
  `check_asm_canonical.py`.
- `tools/ci_local.py` was not commented in place: it was re-copied byte-identical from
  the canonical in github.com/billsix/runClaudeInContainer `tasks/reference/ci_local.py`
  (the copy matched the canonical's previous version, so it had no local changes).
- Excluded beyond the fan-out's standing exclusions: `pgu/upstreamSource/` (third-party,
  never formatted).

## Verification

`make help` and `make -C pgu help` still print the target lists. `python3 -m py_compile`
passes on the four changed Python files and `ruff check` on them is clean;
`ruff format --check` reports `check_asm_canonical.py` and `check_man_page.py`
unformatted on lines this change did not touch (the format gate formats only
`port/python/`). `bash -n` passes on `tests/run-test.sh` (shellcheck reports the same 27
findings as on `master`) and `sh -n` on `.githooks/pre-commit`. The test suite was not
run: only comments changed.
