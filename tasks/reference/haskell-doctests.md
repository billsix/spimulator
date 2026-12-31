# Haskell doctests: the tools, and what this repository uses

Read on 2026-12-19; measured in this project's toolchain (Fedora 45, ghc 9.10.3, doctest
0.24.3). The house rules that follow from it are in the Haskell coding standard
(github.com/billsix/runClaudeInContainer
`tasks/reference/coding-standards/haskell-coding-standard.md`, "Runnable examples"); how
this repository's Haskell port applies them is in
`tasks/reference/engine-ports-design.md` ("The Haskell port documents itself with
Haddock comments and examples").

## The short answer

The Haskell port's examples are run by **doctest** (github.com/sol/doctest), from
Fedora's `ghc-doctest-devel` package, as `doctest -isrc src/*.hs` in `port/haskell/`
(`port/haskell/tests/check-examples.sh`, the meson test `haskell-examples`). It is the
only one of the tools below that runs on plain source files with no Cabal package, sees
private names, checks what a function prints, and is packaged by the distribution.

## What an example is

The syntax belongs to Haddock, the documentation tool; a doctest tool runs what Haddock
only typesets (<https://haskell-haddock.readthedocs.io/latest/markup.html>).

```haskell
-- | Add two numbers.
--
-- >>> add 1 2
-- 3
add :: Int -> Int -> Int
```

- **`>>>`** starts an expression, a GHCi statement (`x <- action`, `let x = ...`), an
  `import`, or a GHCi command (`:seti -XOverloadedStrings`). The lines under it, up to a
  blank comment line, are the output expected: what GHCi prints, so the `show` of a
  value, and whatever the action wrote.
- **`<BLANKLINE>`** stands for an empty line in the output.
- **`...`** on a line of its own matches any number of lines; inside a line it matches
  any text. An exception is written as GHCi prints it, `*** Exception: ...`.
- **`:{` and `:}`** bracket an example of several lines, each line after the first
  written without `>>>`.
- **`prop>`** states a QuickCheck property; the tool finds the free variables and tests
  it with random values. It needs the QuickCheck library.
- **`-- $setup`** is a named chunk of documentation (Haddock's `-- $name`; it comes
  after the imports) that doctest runs before the examples of every comment in the
  module. Haddock does not print it.

Examples in one comment share a GHCi session in order: a binding made by one is seen by
the next. Each comment starts again from the module's scope (and its `$setup`).

## The tools

|  | doctest (sol/doctest) | doctest-parallel | cabal-docspec | doctest-extract |
| -- | -- | -- | -- | -- |
| runs on | source files or a Cabal package | a Cabal or Stack package | a Cabal package | source files, through generated test modules |
| needs Cabal | no | yes | yes | no (make, in its examples) |
| sees private names | yes | no | no | not checked here |
| checks printed output | yes | yes | yes | no |
| in Fedora 45 | `ghc-doctest-devel` 0.24.3 | no | no | no |

- **doctest** (<https://github.com/sol/doctest>,
  <https://hackage.haskell.org/package/doctest>). Loads the named modules in GHCi and
  types each example in. It takes GHC's options: `doctest -isrc src/Main.hs` follows the
  imports. Its own options include `--fast` (do not reload between comments),
  `--preserve-it`, `--fail-fast`, `--no-magic` and `--verbose`. Hackage's newest is
  0.25.0.2 (2026-09-24), whose `ghc` library dependency is `>=8.6 && <10.2`. For a Cabal
  package the README gives `cabal repl --with-compiler=doctest` after a `cabal build`
  (with `--build-depends=QuickCheck --build-depends=template-haskell` when there are
  properties), and an experimental `cabal doctest` command (cabal-install 3.12 and
  later, installed with `cabal install --ignore-project doctest --flag cabal-doctest`).
  The README warns that an example does not get the module's `LANGUAGE` pragmas: an
  extension an example needs is turned on in the example, with `:seti`.
- **doctest-parallel** (<https://github.com/martijnbastiaan/doctest-parallel>). A fork
  that runs modules in parallel and reads the package description. Its README says it
  "cannot be used as a standalone binary" and expects a Cabal or Stack project, with
  `write-ghc-environment-files: always`; it tests only what exposed modules export.
- **cabal-docspec**
  (<https://github.com/phadej/cabal-extras/blob/master/cabal-docspec/MANUAL.md>). Works
  from a built package (`plan.json`, or `--no-cabal-plan` with a `.cabal` file), loads
  the compiled library, and so tests exported names only; properties need
  `--check-properties`. It is not in Fedora.
- **doctest-extract** (<https://hackage.haskell.org/package/doctest-extract>, 0.1.2,
  2023-12-22). Copies the examples into ordinary test modules that are compiled, which
  is fast, but it cannot check what an action prints.
- **The Haskell Language Server's eval plugin**
  (<https://haskell-language-server.readthedocs.io/en/latest/features.html>,
  <https://github.com/haskell/haskell-language-server/blob/master/plugins/hls-eval-plugin/README.md>)
  evaluates a `>>>` line from the editor and writes the result under it. It is an
  authoring aid, with no command to run as a gate.

A tutorial with worked examples: <https://serokell.io/blog/doctests-in-haskell>.
Fedora's package: <https://packages.fedoraproject.org/pkgs/ghc-doctest/>.

## Why doctest, for this repository

The port is built by plain `ghc --make` (`port/haskell/build.sh`); most of its functions
are not exported from anything, since `Main` is a program; and many of them print. That
rules out doctest-parallel and cabal-docspec (a package, exported names) and
doctest-extract (no printed output). Fedora ships doctest built for the image's own ghc,
so the image needs one more package and nothing from Hackage.

## What was measured (doctest 0.24.3, ghc 9.10.3)

- `dnf install ghc-doctest` installs the library only. The `doctest` executable is in
  `ghc-doctest-devel` (`/usr/bin/doctest`).
- doctest needs `HOME` set, as GHC does; the port's scripts set it when it is missing.
- An example sees every top-level name of its module, exported or not, and the module's
  imports. Anything else is imported in the example or in `$setup`, and can be any
  module the loaded ones import: a module that nothing loaded imports is not found.
- Typed bindings work, so the house rule holds in examples:
  `>>> cell :: IORef Int <- newIORef 7`, `>>> let x = 5 :: Word32`.
- After a `:{ ... :}` block and its expected output there must be a blank comment line
  (`--`); without it the next `>>>` lines are read as the block's output.
- Text written to standard error, and bytes written straight to file descriptors 1 and 2
  with the C library's `write`, are captured in order with what GHCi prints. So a
  function that prints has an example.
- An exception is shown, `*** Exception: RunErrorJump`; so is leaving the process,
  `*** Exception: ExitFailure 3`, and the run goes on.
- Trailing white space on an output line is not compared. A tab in the output is matched
  by a tab in the comment, or by `...`.
- A failed example skips the rest of its comment's examples.
- An example that uses record wildcards needs `>>> :seti -XRecordWildCards` in `$setup`,
  though the module has the pragma.
- An example must not read standard input: it is the pipe doctest drives GHCi with.
- ormolu 0.7.7.0 leaves examples as written.
- The whole port, 1,166 examples in 23 modules, runs in about 25 seconds.
