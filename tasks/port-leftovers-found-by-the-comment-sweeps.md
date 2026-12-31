# Ports: small leftovers the comment and example sweeps found

**Status:** proposed — needs go-ahead

**Priority:** 8

**Difficulty:** 3

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Source:** "Found, not fixed" in the three records
`tasks/archive/2026/12/19/port-python-docstrings-and-doctests.md`,
`tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md` and
`tasks/archive/2026/12/19/port-haskell-docstrings-and-doctests.md`.

## BLUF

Ten small items in the three ports: unused state, duplicated helpers, a misleading name,
and four places where a port's behavior looked odd and was not compared with the C
engine. None changes what a correct program prints. Done means each item is fixed,
recorded as mirroring C on purpose, or dropped with a reason. The findings with their
own tasks are not repeated here:
`tasks/archive/2026/12/19/breakpoint-on-empty-text-slot-and-missing-list-entry.md`
(done), `tasks/archive/2026/12/27/port-rust-label-offset-forms-and-repl-directive.md`
(done: all four engines agree) and `tasks/run-stack-pointer-alignment-after-argv.md`.

## Context

Each port mirrors the C engine's structure (`tasks/reference/engine-ports-design.md`),
so "unused" in a port may be "unused in C too"; check `src/` before deleting. The gates
are `port/python/lint.sh`, `port/rust/lint.sh`, `port/haskell/tests/check-examples.sh`
and the meson suites in `port/meson.build`.

## Items

### Haskell

1. `port/haskell/src/State.hs`: nothing sets `forceBreak` to `True`, and nothing reads
   or writes `dataDirectiveLine`.
2. `port/haskell/src/Main.hs` and `port/haskell/src/Parser.hs` each define
   `valueInteger` and `valueString`. Keep one pair and import it.
3. `resolveSubtractMaybe` in `port/haskell/src/SymbolTable.hs` ignores its label
   argument. Compare with the C function it mirrors.
4. `registerNumber` in `port/haskell/src/InstFormat.hs` returns a register's name.
   Rename it, or compare with C if the name is C's.

### Python

5. `symbol_table.LabelUse` and `spim_utils._Breakpoint` each have a field named
   `instruction_module` that holds an `Instruction`, not a module (127 uses of the name
   in `port/python`, most of them the real module alias). Rename the two fields.
6. The instruction compilers in `port/python/spimulator_py/run.py` bind fields by tuple
   unpacking with no annotation, which the annotation check accepts and the "annotate
   every binding" rule in github.com/billsix/runClaudeInContainer
   `tasks/reference/coding-standards/python-coding-standard.md` does not.

### Rust

07. `cli::main` in `port/rust/src/cli.rs` is declared `-> i32` and never returns.
    Declare it `-> !`, or return the status and let the binary's `main` exit.
08. `Memory::default()` (`port/rust/src/memory.rs`) answers `is_mapped(0x00400000)` with
    true before `initialize_world` has made any segment.
09. `store_float` in `port/rust/src/data.rs` writes no `-listing` line, unlike the other
    store helpers. Compare a `.float` listing with the C engine's.
10. Done 2026-12-27 in all four engines: a constant `X = 0` is defined
    (`tasks/archive/2026/12/27/named-constant-equal-to-zero.md`).

## Not worth a change unless wanted

- `port/rust/src/memory.rs` has two `format!` lines over 100 columns and
  `port/rust/src/instruction.rs` four; rustfmt leaves them.
- Rust has no checker for the annotate-every-binding rule; the bindings in examples and
  unit tests were annotated by review.
- A Haddock example that needs an extension its module turns on by pragma must turn it
  on again in `$setup`; `tasks/reference/haskell-doctests.md` records this.
