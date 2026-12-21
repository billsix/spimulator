# Teaching-mode golden files for exceptions, delay slots and the other views

**Completed:** 2026-12-21, on branch `engine-ports-teaching-mode` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21).

**Source:** "Not done" in `tasks/archive/2026/12/20/explain-levels-redesign.md` ("Golden
files per concept").

The views' goldens covered one program at four views; an exception, a delay slot, the
decode frames, `-explain-only` and the unmarked practice view were checked only by
property tests, so their wording could change unnoticed.

## What was done

- `tests/explain-views.list` gained a program column (view, program, flags);
  `tests/run-test.sh` (`explain_views`) and `tests/gen-explain-goldens.sh` read it.
- Seven new goldens, `tests/tt.explain_views.<view>.expected`: `l4`, `only`
  (`-explain-only=total`) and `unmarked` on `tests/tt.explain_views.s`; `exception_l1`
  and `exception_l2` on `tests/tt.explain_parity.s` (an unaligned load the handler
  reports); `delay_l2` and `delay_l3` on `tests/tt.explain_branches.s` under
  `-delayed_branches`. No new program was needed: the property tests' programs already
  hold each concept and are small.
- The four existing goldens did not change.
- `tasks/reference/teaching-mode-learner-model.md` ("Testing contract") lists them.

## Reading the goldens

Each was read against the design. Nothing wrong was found to fix in C first; the `only`
golden records the per-routine summary lines that
`tasks/archive/2026/12/21/explain-watch-command.md` introduced (`[startup code: 6 ...]`,
then `[main ran 6 instructions, not narrated]`).

## Verification

`explain_views` passes with all eleven goldens; every port's suite runs it once
`tasks/engine-ports-teaching-mode.md` unskips it.
