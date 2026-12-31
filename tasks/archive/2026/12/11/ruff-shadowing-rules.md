# Turn on ruff's shadowing rules in the Python port

**Created and completed:** 2026-12-11 (William Emerison Six <billsix@gmail.com> decided
the rule; the agent applied it in the overnight batch on branch
`software-alu-followups`). **Source:** github.com/billsix/runClaudeInContainer
`tasks/archive/2026/12/11/python-error-on-shadowed-names.md` (the rule, "Shadowing a
builtin is an error" in its
`tasks/reference/coding-standards/python-coding-standard.md`, and the sweep of every
Python project of the maintainer's).

## What was done

`port/python/pyproject.toml`'s `select` gained `A001`, `A002`, `A005`, `PLR1704`,
`PLW2901` and `F402`. The two findings were the loop variable `breakpoint` (a builtin)
in `port/python/spimulator_py/spim_utils.py`, renamed `stale` in `delete_breakpoint` and
`entry` in `list_breakpoints`.

## Verification

`entrypoint/format.sh` (ruff on the Python port) passed in the `spimulator` image; the
image build's `port-python` suite runs in `make ci-local` at the end of the batch.
