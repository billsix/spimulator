# pgu book: bring the worked-examples prose up to the stack-visible asm

**Completed:** 2026-12-21, on branch `pgu-port-review-2026-12-21` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21: "yes rewrite the appendix prose").

**Source:** `tasks/archive/2026/12/21/pgu-examples-appendix-stale-line-ranges.md`.

`pgu/docs/source/examplesap.rst` was written on 2026-05-24; the 2026-10/11 asm sweeps
(for example `ba58522c`) moved each demo's C locals into `-N($fp)` stack slots, and the
prose still explained the register-only versions.

## What was done

A subagent reread each section's listing (as its `literalinclude` now selects it) and
the asm's header comment, and rewrote the claims the code no longer bore out in 23
sections: print1through10, increment-ints, fizzbuzz, bubble-sort, binary-search, rev,
expand, nl, wc, cat, cp, cksum, touch, echo, factorial, gcd, seq, fibonacci, hanoi,
queens and ctype-demo (where a local lives, frame sizes, quoted instructions and labels,
`wc`'s line references). Two were wrong outright, not just stale: seq was described as
counting down and choosing `print_uint` (it only counts up, with `print_int`), and cksum
said `lbu` loads the table index. Sections still correct were left alone, as were the
`-explain` traces (regenerated 2026-12-20). The agent's quotes were spot-checked against
the code (seq's slots, hanoi's frame and reload, wc's line references).

## Left as it was

Several sample outputs show a program's numbers on one line (print1through10, fizzbuzz,
seq) where the program prints one per line; read as a deliberate condensation in the
original text. The runs that were checked (seq, factor, gcd, factorial, cksum) matched
their samples otherwise.

## Verification

HTML and PDF build with no warning.
