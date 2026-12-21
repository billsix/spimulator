# pgu/ container: catch up with the template

**Completed:** 2026-12-21, on branch `pgu-container-conformance` (fleet check, William
Emerison Six <billsix@gmail.com>: "go ahead with the fleet conformance check").

**Source:** github.com/billsix/runClaudeInContainer
`tasks/review/2026/12/21/fleet-template-conformance.md`, finding 4.

## What was done

`pgu/`'s container now matches github.com/billsix/programmingFromTheGroundUp's after its
2026-12-21 conformance pass, adapted to this folder:

- `CONTAINER_NAME = programmingfromthegroundup-mips`: the old name was the x86 book's,
  so building either image replaced the other.
- The whole `pgu/` folder is mounted at `REPO_MOUNT = /pgu`, plus the repository's
  `examples/` read-only at `/examples`, which the worked-examples appendix includes
  (`../../../examples/...` from `docs/source`). Before, only `docs/` and `src/` were
  mounted, so those includes failed (65 "Include file … not found" warnings).
- `shell-exec` with `SHELL_RUN_FLAGS` shared with `shell`, `REQUIRE_IMAGE`, and
  `shell.sh` ending in `exec bash "$@"`; the default goal is `help`.
- `html`/`pdf`/`epub` run without `-it`: their scripts call the new
  `entrypoint/build-book.sh` (inkscape, then `sphinx-build -M`), skipping
  `docs/Makefile`'s interactive aspell pass, as the top-level `Makefile`'s book targets
  do. `README.md` says how to run the spell check by hand.
- `format.sh` formats only `src/` (never `upstreamSource/`) and fails when clang-format
  does; the Markdown is formatted by the repository's root `format-markdown.sh`.
- The `Dockerfile` no longer passes `--skip-unavailable`.

## Verification

`make image` built on Fedora 45 without the flag. `make html` with no terminal attached
(`</dev/null`) succeeded with no Sphinx warnings (inkscape still prints GTK noise).
`make shell-exec CMD='pwd; ls'` runs in `/pgu`; `format.sh` exits 0 in the container;
shellcheck is clean on every script changed here (one finding remains in the untouched
`entrypoint/entrypoint.sh`). The repository's format gate changed nothing else. The PDF
and EPUB targets were not run; they use the same `build-book.sh` path.
