# pgu book: bring the worked-examples prose up to the stack-visible asm

**Status:** in progress (go-ahead William Emerison Six <billsix@gmail.com>, 2026-12-21)

**Priority:** 4

**Difficulty:** 5

**Source:** `tasks/archive/2026/12/21/pgu-examples-appendix-stale-line-ranges.md`, "Not
done".

## BLUF

`pgu/docs/source/examplesap.rst` was written on 2026-05-24 against the examples as they
were then. The 2026-10/11 asm sweeps (for example `ba58522c`, "convert the 14 non-pilot
demos to stack-visible style") moved each demo's C locals into `-N($fp)` stack slots,
but the appendix's prose still explains the register-only versions. Done means each of
the appendix's ~33 asm walkthroughs describes the code its listing now shows.

## Context

- The listings themselves were repointed at the current code on 2026-12-21
  (`tasks/archive/2026/12/21/pgu-examples-appendix-stale-line-ranges.md`); only the
  prose around them is stale.
- Example of a stale claim: print1through10 says "The counter lives in a temporary `$t0`
  because nothing here calls a function"; `examples/src/intro/print1through10/`
  `print1through10.asm` now keeps `i` at `-8($fp)` and uses `$t0` as a working copy.
- The asm files with the most rewritten code (share of the May text left in the listing
  under 45%): factorial, increment-ints-1, gcd, tee, factor, fibonacci, sieve,
  bubble-sort, seq, queens, touch, hanoi, base64.
- The `-explain` traces in the appendix were regenerated on 2026-12-20 (commit
  `5ed4551c`), so they match the current code; the prose between them may not.

## Plan

For each example section: read its listing and the code's own header comment, list the
prose claims about registers, frames and control flow, and rewrite the ones the code no
longer bears out, in the appendix's existing voice. Build and read the PDF.

## Decisions

1. Rewrite the prose to match the stack-visible code (William Emerison Six
   <billsix@gmail.com>, 2026-12-21: "yes rewrite the appendix prose").
