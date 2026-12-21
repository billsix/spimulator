# pgu/ container: catch up with the template

**Status:** in progress (fleet check, William Emerison Six <billsix@gmail.com>,
2026-12-21: "go ahead with the fleet conformance check")

**Priority:** 4

**Difficulty:** 2

**Source:** github.com/billsix/runClaudeInContainer
`tasks/review/2026/12/21/fleet-template-conformance.md`, finding 4.

## BLUF

`pgu/`'s container has the drift github.com/billsix/programmingFromTheGroundUp had
before its 2026-12-21 conformance pass, and shares that repo's image name, so building
one overwrites the other. Done means `pgu/` matches that repo's container (adapted to
this folder), under its own image name, and builds the book without a terminal.

## Plan

1. `CONTAINER_NAME = programmingfromthegroundup-mips`.
2. Mount the whole `pgu/` folder at `REPO_MOUNT = /pgu`; add `shell-exec` with the
   shared `SHELL_RUN_FLAGS`; `shell.sh` with `set -e` and `exec bash "$@"`.
3. `html`/`pdf`/`epub` without `-it`: their scripts call a new
   `entrypoint/build-book.sh` (inkscape, then `sphinx-build -M`), skipping
   `docs/Makefile`'s interactive aspell pass, as the top-level `Makefile`'s book targets
   already do.
4. `format.sh`: only `src/`, failing if clang-format fails. The Markdown in `pgu/` is
   formatted by the repository's root `format-markdown.sh`.
5. No `--skip-unavailable` in the `Dockerfile`.
6. Build the image; build the HTML without a terminal.

## Open questions

None.
