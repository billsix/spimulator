# Rust port: `size-4`, `4+table` and a directive at the REPL fail to parse

**Status:** proposed — needs go-ahead

**Priority:** 5

**Difficulty:** 3

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Source:** "Found, not fixed" in
`tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md`.

## BLUF

Three inputs were seen to fail in the Rust port while its doc-comment examples were
written. None was run through the C engine or the other two ports, so each may be a
Rust-only difference or the C engine's own behavior. Done means each input's result in
all four engines is recorded here, every Rust-only difference is fixed, and a case for
each is in `port/harness/`.

## Context

The Rust parser is `port/rust/src/parser.rs`, its REPL `port/rust/src/cli.rs`. The C
engine's grammar is the reference; a port that differs from it is wrong
(`tasks/reference/engine-ports-design.md`). `tasks/compute-label-differences-in-data.md`
is open work on label arithmetic in data directives; read it first, since report 1 may
fall inside it.

## The three reports

1. **`label-4` with no spaces.** `addiu $t0, $t1, size-4` fails with "Extra tokens after
   instruction": the scanner reads `-4` as one integer, so the parser never sees a
   `label - value` form. `size - 4` works.
2. **`value+label`.** `lw $t0, 4+table` reports "Expected integer after '+'".
   `parse_address` has a branch for this form that is never taken, because
   `parse_absolute_address` consumes the `+` first.
3. **A directive at the REPL.** `.word 1` prints "Unknown spim command":
   `read_assembly_command` wants an identifier that starts with `.`, and a directive
   scans as its own token. `. nop` (dot, space) is assembled. The help text reads ". --
   Rest of line is assembly instruction to execute".

## Plan

1. Put the three inputs in one assembly file and one REPL transcript; run them through
   the C engine, Python, Haskell and Rust. Record the twelve results in a table here.
2. Where Rust alone differs, fix `port/rust/src/parser.rs` or `port/rust/src/cli.rs` to
   match C, and add the input to the harness's case-by-case comparison.
3. Where C fails too, leave the engines alone and report it; changing the C grammar is a
   separate decision.
4. If report 2's branch is unreachable in C as well, say so in the function's comment
   instead of deleting it (the ports mirror C's structure).
