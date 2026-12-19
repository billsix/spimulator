# Haskell port: Haddock comments and doctests everywhere feasible

**Done:** 2026-12-19, on the branch `port-docstrings-and-doctests`, by the agent in an
overnight batch that William Emerison Six <billsix@gmail.com> authorized to commit
unsigned and to decide its own open questions.

**Before it:** `tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md`, and
before that `tasks/archive/2026/12/19/port-python-docstrings-and-doctests.md` (same
request; it holds the maintainer's words). **Its last step, the shared Haskell
standard:** github.com/billsix/runClaudeInContainer
`tasks/archive/2026/12/19/haskell-standard-doctests.md`.

## What was done

Every item of the Haskell engine port (`port/haskell/src/`, 23 modules) has a Haddock
comment: modules, types, instances, foreign imports, top-level bindings, every field,
and every constructor of a type with more than one. Every binding for which an example
is feasible has one (`>>>`), and doctest runs them all as the meson test
`haskell-examples` in the `port-haskell` suite (`port/haskell/tests/check-examples.sh`).
No code changed: the diff is comments, the layout ormolu gives a commented constructor
or field, the gate script, the meson test, one package in
`entrypoint/05-install-ports.sh`, the Haskell emitters of `tools/gen_opcodes.py`, and
the docs. The tool comparison, with its sources and what was measured, is
`tasks/reference/haskell-doctests.md`; the port's convention is in
`tasks/reference/engine-ports-design.md` ("The Haskell port documents itself with
Haddock comments and examples"), `port/README.md` and `port/haskell/README.md`.

Counts, from `tasks/adhoc/port-haskell-docstrings-and-doctests/inventory.py` (a line
scan of the source that relies on ormolu's layout; removed with this task's archive
commit), before at commit bfad2f42 and after. "Example" means the item's own comment
holds a `>>>` line.

| kind | total | comment before | after | example before | after |
| -- | -- | -- | -- | -- | -- |
| module | 23 | 23 | 23 | 0 | 0 |
| data, newtype | 28 | 27 | 28 | 0 | 9 |
| type synonym | 5 | 2 | 5 | 0 | 1 |
| instance | 2 | 0 | 2 | 0 | 0 |
| foreign import | 7 | 0 | 7 | 0 | 1 |
| constructor | 467 | 57 | 467 | 0 | 0 |
| field | 142 | 40 | 142 | 0 | 0 |
| top-level binding | 460 | 320 | 460 | 0 | 451 |

- 343 of the constructors are the generated `Opcode` ones; their comments come from the
  generator.
- The source holds 1,166 example lines (`>>>`), none before; doctest reports
  `Examples: 1166  Tried: 1166  Errors: 0  Failures: 0` for the whole port, in about 25
  seconds.
- The source grew from 8,944 lines to 11,728.
- Haddock, run once over the result in the sandbox, reports every exported item of all
  23 modules documented, and GHC's `-haddock -Winvalid-haddock` reports no misplaced
  comment.

## The 9 bindings without an example, by reason

- **Reads standard input (4).** Under doctest, GHCi's standard input is the pipe doctest
  types the examples into. `Output`: `readByte`. `Syscall`: `readInput`,
  `readIntegerInput`. `Main`: `topLevel`.
- **Changes the process's own handles and signal action (1).** `Output`: `setupHandles`
  would change them for GHCi itself.
- **Is the process's entry (1).** `Main`: `main` reads the command line and exits.
  `spimMain`, which it calls, has an example.
- **Finds a file from the running executable's path (1).** `Main`: `defaultHandler`;
  under doctest the executable is ghc.
- **Writes a file into the working directory (2).** `Main`: `dumpDataSegment` and
  `dumpTextSegment` write `data.asm` and `text.asm`, which would land in the source
  tree.

All nine run in the `port-haskell` suite's comparisons with the C engine.

## Decisions

01. **The tool is doctest (github.com/sol/doctest), 0.24.3 from Fedora's
    `ghc-doctest-devel`.** It is the only candidate that runs on plain source files with
    no Cabal package, which is how the port is built; it sees private names, and most of
    the port is private to a program; it checks printed output, and many functions
    print; and Fedora builds it for the image's ghc, so the image needs one dnf package
    and nothing from Hackage. Rejected: doctest-parallel (needs a Cabal or Stack
    project, exported names only), cabal-docspec (needs a Cabal package and its build
    plan, exported names only, not in Fedora), doctest-extract (cannot check printed
    output), the language server's eval plugin (an editor aid with no command to gate
    on).
02. **No driver program.** `ghc-doctest` is the library only, but `ghc-doctest-devel`
    holds `/usr/bin/doctest`, so the planned driver that calls `Test.DocTest.doctest`
    was not needed.
03. **The examples test is a gate**, as the task had decided: an example that no longer
    matches the code is a false statement in the documentation.
04. **Fields and constructors are documented too**, as the Rust port's are. A type's
    only constructor is described by the type's comment and has none of its own.
05. **Printing functions have examples.** doctest captures standard error and the port's
    direct writes to file descriptors 1 and 2, in order, so the reasons that left the
    Python and Rust ports' printing functions without examples do not apply here.
06. **Bindings in examples are typed**
    (`>>> label :: Label <- lookupLabel machine "x"`), per the house standard; doctest
    accepts the annotations.
07. **A module's shared state and helpers are in its `-- $setup` chunk**, which doctest
    runs before each comment's examples, so examples share no machine.
08. **No properties (`prop>`).** They need QuickCheck in the image, a second package for
    little gain in a port whose behaviour is fixed by comparison with the C engine.
09. **A token whose number comes from `include/opcodes.tsv` is never written as a
    number** in an example's expected output; one JSON dump matches it with `...`.
10. **The comments are not enforced by a tool.** The port is built without Haddock, and
    GHC has no missing-documentation warning for private items. The inventory script was
    the check for this task and is not kept: it is a line scan tied to ormolu's layout.
11. **Stale names in existing comments were corrected** where a comment was touched
    (`inFields` to `instructionFields`, `lblId` to `labelIdentifier`, `ImmExpr` to
    `ImmediateExpression`, `InstRef` to `InstructionRef`, `instEncode` to
    `instructionEncode`): a comment describes the present.
12. **The two generated modules are `Opcodes.hs` and `OpcodeTypes.hs`** (the open task
    named `OpcodeTables.hs`, which is hand-written). Their comments and examples come
    from `haskell_opcodes` and `haskell_opcode_types` in `tools/gen_opcodes.py`, with
    the expected values computed from the table.
13. **The work was done in one thread**, module by module from the leaves, each module
    checked by doctest before the next.

## Proof of no behaviour change

`tasks/adhoc/port-haskell-docstrings-and-doctests/no_code_change.sh bfad2f42` has GHC
parse every module at the base commit and in the working tree and print each parse tree
back as source (`-ddump-parsed`), which drops comments and normalizes layout, then
compares the two sets with `diff`. Result: "no code change: 23 modules parse to the same
tree as at bfad2f42". A deliberate one-digit change to a constant made it fail and show
the line. The script was removed with this task's archive commit.

## Gates

Run on the final tree, 2026-12-19. "Sandbox" is the agent's container, with the same
Fedora 45 packages as the image (ghc 9.10.3, ormolu 0.7.7.0) plus `ghc-doctest-devel`.

| gate | where | result |
| -- | -- | -- |
| `port/haskell/build.sh` (`-Wall -Werror`) | sandbox, and the image through `make shell-exec` | pass |
| `port/haskell/tests/check-examples.sh` | sandbox | pass, 1,166 examples |
| `port/haskell/tests/check-annotations.sh` | sandbox, and the image | pass |
| `ormolu --mode check` on the hand-written modules | sandbox, and the image | pass |
| `python3 tools/gen_opcodes.py --check` | sandbox, and the image | pass |
| `meson test --suite port-haskell`, scratch build directory | sandbox | 104 of 104 pass, `haskell-examples` among them |
| `port/haskell/lint.sh` (hlint, advisory) | sandbox | 47 hints, the same number as at bfad2f42 |
| `mdformat --check` on the Markdown touched | sandbox | pass |
| `ruff format`, `ruff check`, `ty check` on `tools/gen_opcodes.py` | sandbox | pass |

## Unverified

- **`haskell-examples` has not run in the project's image.** The `spimulator` image that
  existed on 2026-12-19 was built before `ghc-doctest-devel` was added to
  `entrypoint/05-install-ports.sh` and has no `doctest`; the agent was told not to build
  images that night. Required: rebuild the image (`make image`), whose build runs
  `meson test` and so this test.
- The full `meson test` (every suite) and `make ci-local` were not run; only the
  `port-haskell` suite was.
- `Makefile`'s `make format` and `make lint` were not run as targets; their Haskell and
  generator steps were run by hand as listed above.

## Found, not fixed

- `State.hs`: nothing sets `forceBreak` to True, and nothing reads or writes
  `dataDirectiveLine`. Their comments say so.
- `Main.hs` and `Parser.hs` each define their own `valueInteger` and `valueString`.
- Seen while writing examples and not compared with the C engine: `resolveSubtractMaybe`
  ignores its label argument (its comment says so), and `registerNumber` returns a
  register's name.
- An example that needs an extension the module turns on with a pragma must turn it on
  again (`Main.hs`'s `$setup` has `:seti -XRecordWildCards`); doctest does not carry the
  pragma into GHCi.
