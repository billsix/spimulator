# Haskell port: Haddock comments and doctests everywhere feasible

**Status:** proposed, to start when
`tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md` is done (overnight
batch, authorized to commit unsigned on the branch `port-docstrings-and-doctests`;
William Emerison Six <billsix@gmail.com>, 2026-12-19)

**Priority:** 6

**Difficulty:** 6

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Depends on:** `tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md`, and
before it `tasks/archive/2026/12/19/port-python-docstrings-and-doctests.md` (same
request; that task holds the maintainer's words).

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

Answered by the agent on 2026-12-19, under the maintainer's instruction for this batch
to use discretion and log the decisions here (William Emerison Six <billsix@gmail.com>
was away).

1. Which tool runs the examples? **Decision: `doctest` (github.com/sol/doctest, on
   Hackage as `doctest`), provisionally, to be confirmed by the research in step 1.** A
   first search on 2026-12-19 found that it is the one tool that takes plain source
   files (`doctest src/Fib.hs`), which is how this port is built; `doctest-parallel`
   needs a Cabal or Stack project; and Fedora has a `ghc-doctest` source package
   (https://packages.fedoraproject.org/pkgs/ghc-doctest/), so the image can install it
   with dnf like `ghc`, `hlint` and `ormolu`.
2. If Fedora does not package the chosen tool, or packages only its library, may the
   image fetch it another way? **Decision: a library-only package is used through a
   small driver compiled by `ghc` (`Test.DocTest.doctest`), which needs no network. A
   tool Fedora does not package at all is not installed in this task**: the image builds
   offline from dnf, and a Hackage fetch at image build is a permanent change to what
   the image ships, which is the maintainer's to approve. In that case the comments and
   examples are still written, and the test is left as the open item.
3. Must a binding inside an example carry its type? **Decision: yes where an example
   binds a name** (`>>> let x = 5 :: Word32`), since an example is code a reader copies.
   Most examples are one expression and bind nothing.
4. Should the examples test be a gate or advisory? **Decision: a gate.** An example that
   no longer matches the code is a false statement in the documentation, unlike an
   `hlint` hint, which is advice.

## State at stop (2026-12-19)

The agent was stopped by the session's usage limit partway through step 3. Nothing is
archived; the task is open.

**Tool decision (step 1), confirmed by measurement.** `doctest` (github.com/sol/doctest)
from Fedora's `ghc-doctest-devel` package, version 0.24.3 on Fedora 45 with ghc 9.10.3.
The `-devel` package ships the executable `/usr/bin/doctest` (the `ghc-doctest` package
alone is the shared library only), so no driver program is needed. It runs on plain
source files: `doctest -isrc src/Module.hs`, from `port/haskell/`. Rejected:
doctest-parallel (its README says it cannot run as a standalone binary and expects a
Cabal or Stack project), cabal-docspec (needs a `.cabal` file and cabal's `plan.json`,
tests only exported names, not packaged by Fedora), doctest-extract (generates test
modules, cannot test IO output, last release 2023), the language server's eval plugin
(editor only). Sources read: https://github.com/sol/doctest,
https://hackage.haskell.org/package/doctest,
https://github.com/martijnbastiaan/doctest-parallel,
https://github.com/phadej/cabal-extras/blob/master/cabal-docspec/MANUAL.md,
https://hackage.haskell.org/package/doctest-extract,
https://haskell-haddock.readthedocs.io/latest/markup.html,
https://haskell-language-server.readthedocs.io/en/latest/features.html.

**Measured in the sandbox with doctest 0.24.3** (not from the documentation):

- An example sees the module's private names and its imports; a name the module does not
  import needs an `import` line in the example or in `-- $setup`.
- A typed bind works: `>>> cell :: IORef Int <- newIORef 7`.
- After a `:{ ... :}` block's expected output, a blank `--` line is required; without it
  the following `>>>` lines are read as expected output.
- Output written to standard error, and bytes the port writes straight to file
  descriptors 1 and 2, are captured in order, so the printing functions can have
  examples. An exception shows as `*** Exception: RunErrorJump`; `exitWith` shows as
  `*** Exception: ExitFailure 3` and does not end the run.
- `$setup` runs before every comment's examples, and doctest's "Examples:" total counts
  it each time, and counts the examples of imported modules found through `-isrc`.
- ormolu leaves the examples alone. `prop>` needs QuickCheck, which the image does not
  have; no property is written.

**Done and committed:** Haddock comments and examples for `State`, `Types`, `Output`,
`AsmCommon`, `OpcodeTables`, `CFormat`, `Ast` and `Registers` (fields and the
constructors of sum types included; a one-constructor type's constructor is covered by
the type's comment). Each module's examples pass (`doctest -isrc src/<Module>.hs`, 0
failures), `ghc --make -fno-code -Wall -Werror` type-checks the port, and
`ormolu --mode check` is clean, all in the sandbox. Three comments that named
identifiers by old spellings (`inFields`, `lblId`, `ImmExpr`, `InstRef` in `Memory` is
still to do) were corrected.
`tasks/adhoc/port-haskell-docstrings-and-doctests/inventory.py` counts items; before the
work it printed module 23/23 commented, data 27 of 28, type 2 of 5, instance 0 of 2,
foreign import 0 of 7, constructor 42 of 467 (343 are the generated `Opcode`
constructors), field 40 of 142, binding 320 of 460, and no examples. It still counts a
record's own constructor as uncommented, which is to be excluded.

**Remaining:**

- Step 3 for `Memory` (read, annotations drafted but not applied), `SymbolTable`,
  `DataSegment`, `Instruction`, `Assemble`, `InstFormat`, `DisplayUtils`, `Scanner`,
  `Parser`, `Run`, `Syscall`, `SpimUtils`, `Main`.
- Check these `Spim` field comments in `State.hs` against the code that uses the fields;
  they were written from the names: `optionBare`, `firstBadException` (the code records
  the first exception that is not an interrupt, system call or breakpoint),
  `delayedLoad1`, `delayedLoad2`, `receiverTimer`, `transmitterTimer`, `dataStoreDepth`,
  `scannerStack`, `localLabels`, `nullTerm`, `autoAlign`, `cachedBreakInstruction`,
  `expressionUnresolvedLabel`, `dataDirectiveLine`, `globalPointerMidpoint`,
  `forceBreak`.
- Step 4: the generated modules are `Opcodes.hs` and `OpcodeTypes.hs` (not
  `OpcodeTables.hs`, which is hand-written); their comments and examples go in
  `haskell_opcodes` and `haskell_opcode_types` of `tools/gen_opcodes.py`.
- Step 2: add `ghc-doctest-devel` to `entrypoint/05-install-ports.sh`, a script
  `port/haskell/tests/check-examples.sh` running `doctest -isrc src/*.hs`, and its meson
  test in the `port-haskell` suite.
- The no-behaviour-change proof (planned: compare `ghc -ddump-parsed` output of each
  module at the base commit bfad2f42 and now), `tasks/reference/haskell-doctests.md`,
  `port/README.md`, `tasks/reference/engine-ports-design.md`, the done-record, the
  archive.
- Step 6, not started: the Haskell standard and `doctests-by-default.md` in
  github.com/billsix/runClaudeInContainer and their mirrors in
  github.com/billsix/runCrushInContainer; `ghc-doctest-devel` in both sandbox base lists
  (it was installed in this sandbox with dnf, not persisted).

**Unverified:** `bash port/haskell/build.sh`, `haskell-annotations`,
`meson test --suite port-haskell`, `make format`, and every gate inside the project's
image (a `podman build -t spimulator` was running; the image lacks the doctest package
until it is rebuilt).
