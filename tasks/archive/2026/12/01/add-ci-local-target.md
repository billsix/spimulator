# Add a local-only `make ci-local` target that runs every CI job

**Archived:** 2026-12-01

**Part of:** github.com/billsix/runClaudeInContainer
`tasks/archive/2026/12/01/run-ci-jobs-locally-before-merge.md` (the rule and the tool)

`make ci-local` runs every `make` line in `.github/workflows/checks.yml` the way CI runs
it, with each image built without the layer cache (`BUILDAH_LAYERS=false`; `CACHED=1`
reuses the cache), and prints a PASS/FAIL line per job. No workflow calls it.
`tools/ci_local.py` is vendored byte-identical from
github.com/billsix/runClaudeInContainer `tasks/reference/ci_local.py` and reads the
workflow each run, so a new CI job needs no change to the target. `CLAUDE.md`'s CI
section names it.

## First full run (2026-12-01, nested in the sandbox, no layer cache)

| job | command | time | result |
| -- | -- | -- | -- |
| `checks.yml:format` | `make check-format MINIMAL_IMAGE=1` | 2.9 min | PASS |
| `checks.yml:test` | `make image MINIMAL_IMAGE=1 RUN_SANITIZERS=1` (the build runs the tests) | 2.5 min | PASS |

Exit 0. The work commit was made before the format gate ran; the `format` job above is
that gate on the committed tree, and it passed.
