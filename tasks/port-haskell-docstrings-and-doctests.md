# Haskell port: Haddock comments and doctests everywhere feasible

**Status:** proposed, to start when `tasks/port-rust-docstrings-and-doctests.md` is done
(overnight batch, authorized to commit unsigned on the branch
`port-docstrings-and-doctests`; William Emerison Six <billsix@gmail.com>, 2026-12-19)

**Priority:** 6

**Difficulty:** 6

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Depends on:** `tasks/port-rust-docstrings-and-doctests.md`, and before it
`tasks/port-python-docstrings-and-doctests.md` (same request; that task holds the
maintainer's words).

## BLUF

Give every module and top-level binding of the Haskell engine port (`port/haskell/`) a
Haddock comment, and an example that a tool runs and checks wherever one is feasible:
Haskell's equivalent of a doctest, which this task first has to choose. Then write that
choice into the shared Haskell coding standard. Done = the examples run in a meson test
that fails when one is wrong, the port still builds with `-Wall -Werror` and passes the
`port-haskell` suite, and the Haskell standard in
github.com/billsix/runClaudeInContainer and its mirror in
github.com/billsix/runCrushInContainer name the tool and the style.

## Context

- Read first: `port/README.md`, `port/haskell/README.md`,
  `tasks/reference/engine-ports-design.md`, and from
  github.com/billsix/runClaudeInContainer the reference docs
  `tasks/reference/haskell-coding-standard.md` (today it asks for a Haddock comment on
  every top-level binding and says nothing about runnable examples) and
  `tasks/reference/doctests-by-default.md` (which has Python, Rust and C++ sections and
  no Haskell one).
- The port: `port/haskell/src/`, 23 modules, about 8,900 lines, built by
  `port/haskell/build.sh` with plain `ghc` (no cabal build, no Stack; the image is built
  offline from Fedora's `ghc`, `hlint` and `ormolu` packages,
  `entrypoint/05-install-ports.sh`). Every module has some `-- |` comments; none has a
  runnable example.
- **`OpcodeTables.hs` is generated** by `tools/gen_opcodes.py`.
- `port/haskell/tests/check-annotations.sh` (meson `haskell-annotations`) enforces the
  type-on-every-binding rule from `.hie` files.
- No behaviour changes; `meson test --suite port-haskell` is the check.

## Plan

1. Research, online: how Haskell projects run the examples in their Haddock comments
   (the `>>>` lines). Candidates to compare: the `doctest` package, `cabal-docspec`,
   `doctest-parallel`, and anything newer. For each: whether Fedora packages it, whether
   it works without cabal, what it needs at run time, how examples and properties are
   written. Record the comparison in a reference doc.
2. Install the chosen tool in the image (`entrypoint/05-install-ports.sh`) and add a
   meson test that runs it over `port/haskell/src`.
3. Haddock comments and examples, leaf modules first.
4. The generated table, through the generator.
5. Gates: the new test, `build.sh`, `haskell-annotations`,
   `meson test --suite port-haskell`, `make format` (ormolu must leave the examples
   alone).
6. Last: the shared standard. In runClaudeInContainer, add the tool and the style to
   `tasks/reference/haskell-coding-standard.md` and a Haskell section to
   `tasks/reference/doctests-by-default.md`; copy both to their mirrors, in that repo
   and in runCrushInContainer, as each doc's header says.

## Open questions

1. Which tool runs the examples?
2. If Fedora does not package the chosen tool, may the image fetch it another way?
3. Must a binding inside an example carry its type, as the standard asks of code?
4. Should the examples test be a gate or advisory, as `hlint` is here?
