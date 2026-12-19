# Rust port: doc comments and doctests everywhere feasible

**Status:** proposed, to start when
`tasks/archive/2026/12/19/port-python-docstrings-and-doctests.md` is done (overnight
batch, authorized to commit unsigned on the branch `port-docstrings-and-doctests`;
William Emerison Six <billsix@gmail.com>, 2026-12-19)

**Priority:** 5

**Difficulty:** 5

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Depends on:** `tasks/archive/2026/12/19/port-python-docstrings-and-doctests.md` (same
request, done first; it holds the maintainer's words). **Next:**
`tasks/port-haskell-docstrings-and-doctests.md`.

## BLUF

Give every module, type, function and method of the Rust engine port (`port/rust/`) a
`///` or `//!` doc comment, and a doc test wherever one is feasible, as the shared Rust
standard asks. Done = `cargo test` runs the doc tests and passes, `port/rust/lint.sh`
(rustfmt and clippy, warnings are errors) passes, a lint fails the build on an item with
no doc comment, and the `port-rust` meson suite still passes.

## Context

- Read first: `port/README.md`, `tasks/reference/engine-ports-design.md`, and from
  github.com/billsix/runClaudeInContainer the reference docs
  `tasks/reference/rust-coding-standard.md` and `tasks/reference/doctests-by-default.md`
  ("Rust": `cargo test` already compiles and runs every example in a doc comment; show
  the `use` lines or hide setup with `#`; annotate every `let` in the example).
- The port: `port/rust/src/`, 23 files, about 12,300 lines, one crate with `lib.rs` and
  the binary `cli.rs`. Today 5 files hold doc tests (17 fenced examples) and every file
  has some `///` comments.
- The doc tests already run in the gate: the meson test `rust-cargo-test` runs
  `cargo test`. The image builds offline (`cargo build --release --offline`), so no new
  crate may be added.
- **`opcodes_table.rs` is generated** by `tools/gen_opcodes.py`; change its comments in
  the generator's Rust emitter.
- A doc test can only reach `pub` items of the library crate. An item that is private,
  or lives in the binary, takes a `#[cfg(test)]` unit test beside it when an example is
  still worth having, or no test.
- No behaviour changes; `meson test --suite port-rust` is the check.

## What "feasible" means here

As in the Python task: no doc test for a function that needs a large machine state,
touches the terminal, a file or the process, prints a platform-dependent float, or is a
trivial accessor. Its doc comment still says what it does.

## Plan

1. Inventory of items with and without a doc comment and a doc test (the compiler's
   `missing_docs` lint gives the first list).
2. Doc comments and doc tests, leaf modules first, in the order of the Python task.
3. The generated table, through the generator.
4. Turn the missing-docs lint on for the crate, so the gate keeps it true.
5. `cargo test`, `port/rust/lint.sh`, `meson test --suite port-rust`; record counts and
   the items left without a doc test, by reason.
6. Docs: `port/README.md`, `tasks/reference/engine-ports-design.md`.

## Open questions

Answered by the agent on 2026-12-19, under the maintainer's instruction for this batch
to use discretion and log the decisions here (William Emerison Six <billsix@gmail.com>
was away).

1. Should private items be documented too? **Decision: yes.** The request is docstrings
   "everywhere feasible", and the Python port documents its private helpers. The crate
   turns on `missing_docs` and `clippy::missing_docs_in_private_items`; `lint.sh`
   already makes warnings errors.
2. Should an item be made `pub` only so that a doc test can reach it? **Decision: no.**
   Visibility says what other modules may call, and widening it for a test changes the
   interface. A private function whose example is worth having gets a `#[test]` in a
   `#[cfg(test)]` module beside it, and its doc comment shows the example as text
   (fenced `text`, not compiled).
3. Should doc tests replace the `#[test]` functions they duplicate? **Decision: only an
   exact duplicate**, the same input and the same assertion; then the `#[test]` goes, as
   the shared doctests-by-default convention says. Table-driven and comparison tests
   stay.
