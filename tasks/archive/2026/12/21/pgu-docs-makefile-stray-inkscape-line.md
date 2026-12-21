# pgu/docs/Makefile runs a stray `inkscape inkscape ndcSpace.svg` line

**Completed:** 2026-12-21, on branch `pgu-port-review-2026-12-21` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21).

**Source:** `tasks/archive/2026/12/21/pgu-port-review.md`, finding 5.

`pgu/docs/Makefile` carried the x86 book's `inkscape inkscape ndcSpace.svg` line (its
commit `81fafdf`), for a file neither book has. The line was removed. The top-level
`Makefile`'s comment that named it as a reason to bypass `pgu/docs/Makefile` (and
pointed at the archived `tasks/port-pgu.md`) now gives only the remaining reason, the
interactive aspell step.
