# `$sp` is word-aligned at program start, though the code says double word

**Status:** proposed — needs go-ahead

**Priority:** 6

**Difficulty:** 2

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Source:** "Found, not fixed" in
`tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md`; that record says the
Python sweep saw the same.

## BLUF

`initialize_run_stack` aligns the stack pointer to a double word and then pushes the
`argv` and environment pointer vectors, so the `$sp` a program starts with is aligned to
4 bytes, not 8. Its comment says "align to a double word". Done means the C engine's
behavior is recorded and either the comment or the code is changed, the same way in all
four engines.

## Context

The function is `initialize_run_stack` in `src/spim-utils.c`,
`port/python/spimulator_py/spim_utils.py`, `port/rust/src/spim_utils.rs` and
`initializeRunStack` in `port/haskell/src/SpimUtils.hs`. The MIPS o32 convention wants
`$sp` aligned to 8 bytes at a call; a program that stores a double at an `$sp`-relative
offset depends on it.

## Plan

1. Run a program that prints `$sp` at `main` with zero, one and two arguments through
   the four engines. Record the values here.
2. If C leaves `$sp` at 4 modulo 8 for some argument count, decide (open question 1).
3. Apply the decision to all four engines in one change; the tests that compare a port
   with C catch a port left behind.

## Open questions

1. If the C engine starts programs with `$sp` aligned to 4 bytes only, should the code
   be changed to align after the vectors are pushed (a behavior change: `$sp` moves by 4
   for some argument counts), or should the comment be corrected to say what happens?
