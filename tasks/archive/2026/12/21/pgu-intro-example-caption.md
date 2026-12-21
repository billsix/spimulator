# pgu book: the intro's keyboard diagram lost its title

**Completed:** 2026-12-21, on branch `pgu-port-review-2026-12-21` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21).

**Source:** `tasks/archive/2026/12/21/pgu-port-review.md`, finding 2.

Upstream's `<example>` "How the computer processes keyboard sigals" had become an
untitled literal block in `pgu/docs/source/intro.rst`. It is now a `code-block`
captioned "How the computer processes keyboard signals" (typo fixed, as in the x86
book); the PDF shows "Listing 1: How the computer processes keyboard signals".

The x86 book's other half of this finding, six note and warning boxes that lost their
titles, does not apply here: the MIPS rewrite has no such boxes.
