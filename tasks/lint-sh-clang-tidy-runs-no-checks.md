# `entrypoint/lint.sh` runs no clang-tidy check

**Status:** proposed — needs go-ahead

**Priority:** 5

**Difficulty:** 2

**Created:** 2026-12-21 (William Emerison Six <billsix@gmail.com>)

**Source:** the 2026-12-21 session-end sweep.

## BLUF

`entrypoint/lint.sh` (run on shell exit, `CLAUDE.md` "Build / container workflow") is
`run-clang-tidy . -fix`, and it prints `No checks enabled.` and
`Unable to run clang-tidy.` without linting anything. `.clang-tidy`'s `Checks:` only
disables three checks and enables none; plain `clang-tidy` falls back to its defaults
(`clang-diagnostic-*,clang-analyzer-*`) and lints, but `run-clang-tidy` does not, and
its positional `.` is a file regex while the compile database is in `builddir`, not `.`.
Done means `lint.sh` lints `src/` against `builddir`'s compile database with the checks
the project wants, and reports findings.

## Context

- `entrypoint/lint.sh`: `[ -d /spimulator ] && cd /spimulator`, then
  `run-clang-tidy . -fix`. Unchanged since `db72a532` (2026-08-14).
- `.clang-tidy`:
  `Checks: '-clang-analyzer-security.insecureAPI.DeprecatedOrUnsafeBufferHandling,-clang-diagnostic-zero-length-array,-cppcoreguidelines-const'`
  (`6185d493`, 2025-11-10).
- Reproduce:
  `make shell-exec CMD='cd /spimulator && run-clang-tidy -p builddir -quiet src/explain-views.c'`
  prints `No checks enabled.`; `clang-tidy -p builddir src/explain-views.c` runs and is
  clean (2026-12-21).
- CI does not run `lint.sh` (`.github/workflows/checks.yml`), so nothing fails today.
- The shared C standard (github.com/billsix/runClaudeInContainer
  `tasks/reference/coding-standards/c-coding-standard.md`) names the clang-tidy tier;
  read it for the check set before choosing one.

## Plan

1. Give `.clang-tidy` an enabling list first (e.g.
   `clang-diagnostic-*,clang-analyzer-*,` then the three exclusions, plus whatever the C
   standard names).
2. `lint.sh`: `run-clang-tidy -p builddir -quiet 'src/.*\.c$'`. Decide whether `-fix`
   stays: on shell exit it rewrites files unasked.
3. Run it, triage the findings (fix, or exclude with a reason in `.clang-tidy`), and
   decide whether CI should run it (a `make lint` target in `checks.yml`).

## Open questions

1. Should `lint.sh` keep `-fix` (rewrite on shell exit), or only report? Recommendation:
   report only, as the format gate is the only step that rewrites.
2. Should CI run clang-tidy? Recommendation: yes, once the baseline is clean.
