# Software ALU: one `#ifdef` inside each `arithmetic_*` function

**Status:** proposed — waits on the runClaude rule

**Priority:** 4

**Difficulty:** 2

**Created:** 2026-12-11 (William Emerison Six <billsix@gmail.com>).

**Depends on:** github.com/billsix/runClaudeInContainer
`tasks/c-ifdef-inside-each-function.md` (adds the rule to its `c-coding-standard.md`);
`tasks/software-alu-restore-host-path.md` (changes the `#else` bodies first).

## BLUF

`include/alu.h` defines fifteen `arithmetic_*` functions twice: once under one
`#ifdef SPIM_SOFTWARE_ALU`, once under its `#else`. Rewrite it as one definition per
function with the `#ifdef` inside its body, per the new C rule. Done = each
`arithmetic_*` is written once, both builds pass `meson test`, and the image builds.

## Context

- The current shape: `#ifdef SPIM_SOFTWARE_ALU` at the top of the `arithmetic_*` block,
  `#else` about 60 lines later, `#endif` after the host versions; `arithmetic_add` and
  `arithmetic_subtract` follow, outside both.
- If `tasks/software-alu-regular-functions.md` moves the functions into `src/alu.c`,
  this rewrite happens there instead; doing the two together is fine.

## Plan

1. Once the C rule has landed, merge each pair into one function.
2. Gates: `meson test` in both builds, `entrypoint/format.sh`, `make ci-local`.

## Open questions

None.
