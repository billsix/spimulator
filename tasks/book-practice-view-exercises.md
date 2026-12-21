# Exercises on the practice view in the book's appendix

**Status:** in progress (go-ahead 2026-12-21, William Emerison Six <billsix@gmail.com>,
in the `engine-ports-teaching-mode` batch)

**Priority:** 6

**Difficulty:** 3

**Created:** 2026-12-21 (William Emerison Six <billsix@gmail.com>)

**Source:** "Not done" in `tasks/archive/2026/12/20/explain-levels-redesign.md` ("The
book chapter's exercises on the practice view are not written").

## BLUF

The practice view (`-practice`, `-practice=unmarked`) is the teaching mode's last
stage: a debugger's register display, first with the changed values marked, then with
nothing marked. Its purpose is the third goal of the design (knowing what to ignore),
and the design says the book can set questions on it ("which register holds `i`
here?", "which line ran next?"). The book's appendix describes the view but sets no
questions. Done means the appendix has a short set of exercises on a real trace, with
answers, and the trace in the book is what the simulator prints.

## Context

- The book: `pgu/docs/source/examplesap.rst`, section "Reading -explain output" (the
  reading method, the skip table and the practice view's description).
- The view: `tasks/reference/teaching-mode-learner-model.md`, "The practice view"; the
  golden `tests/tt.explain_views.practice.expected`.

## Plan

1. Pick a demo the appendix already traces, capture `-practice` and
   `-practice=unmarked` output for a few steps.
2. Write five or six questions (which register changed, which holds a variable, which
   line ran next, the value stored), first on the marked display, then the unmarked,
   with answers after them.
3. Build the book (`make docs` needs `BUILD_DOCS`; otherwise check the reST with the
   image's docutils) and check the trace against a fresh run.
