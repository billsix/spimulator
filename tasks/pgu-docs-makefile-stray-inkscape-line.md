# pgu/docs/Makefile runs a stray `inkscape inkscape ndcSpace.svg` line

**Status:** in progress (go-ahead William Emerison Six <billsix@gmail.com>, 2026-12-21)

**Priority:** 5

**Difficulty:** 1

**Source:** `tasks/pgu-port-review.md`, finding 5.

## BLUF

Inherited from the x86 book (its commit `81fafdf`); no `ndcSpace.svg` exists in this
book. The top-level `Makefile` already routes around it (its comment calls it "a
known-buggy inkscape line"). Done means the line is gone.
