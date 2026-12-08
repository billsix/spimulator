# Haskell port: build records by field name (record syntax, RecordWildCards)

**Done:** 2026-12-08. Asked for by William Emerison Six <billsix@gmail.com>, who wanted
to know whether `{-# LANGUAGE RecordWildCards #-}` would give the port's constructors
named arguments.

## Outcome

The port no longer builds any hand-written record positionally.

- **`IORef` and array records:** `Spim` (76 fields, `State.hs` `newSpim`), `Repl`
  (`Main.hs` `topLevel`) and `Label` (`SymbolTable.hs` `lookupLabel`) are built from
  do-binds named and typed like their fields, then `pure Spim {..}`. `RecordWildCards`
  is enabled per module, in those three modules only.
  - `Label` mixes the two forms: `Label {labelIdentifier = n, labelName = name, ..}`.
  - `Repl` and `Label` build inside a nested `do`, so the field-named binds don't spread
    into the rest of the function.
- **Pure records use record syntax:** `ScanState`, `Options`, `Loading`,
  `ImmediateExpression` (3 sites), `Instruction`, `Node` (2 sites) and `NameValueValue`
  (4 comprehensions). The last makes `aOpcodeTable`'s swapped value roles visible.
- **The cabal file's `default-language` is now GHC2021,** matching `build.sh`'s plain
  `ghc`. Under Haskell2010 the port did not compile at all: there is no
  `ScopedTypeVariables`, so every do-bind signature was illegal.
- `port/haskell/README.md` ("Conventions") states the rule.

The commits on branch `haskell-record-construction`, in order:

1. The cabal language change.
2. ormolu's postpositive-import reformat that the language change triggered.
3. The record conversion, with this record.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-08)

All four questions were settled with the agent's recommendation:

- Construction only, so patterns keep their accessor calls.
- The cabal fix was made in this task, as its own commit.
- `OverloadedRecordDot` and `DuplicateRecordFields` are out of scope. They would touch
  about 230 field reads and every field name.
- The generated `OpRow` table in `Opcodes.hs` stays positional.

## What was learned

These were established first with small GHC 9.10.3 probes under `-Wall -Werror`, then
confirmed in the port. The probes are in this task's archive commit's parent, under
`tasks/adhoc/haskell-port-record-construction-syntax/`.

- **GHC2021 includes `NamedFieldPuns`, not `RecordWildCards`.** `{..}` needs the pragma.
- **Construction with `{..}` is checked.** A field with no same-named local is a
  `-Wmissing-fields` error. A top-level binding of that name does not fill the field.
- **`{..}` in a pattern binds every field:**
  - A `where` helper named like any field fails `-Wname-shadowing`.
  - A wildcard that uses no field fails `-Wunused-record-wildcards`.
- **Shadowing a field selector is silent once puns or wildcards are on,** which the
  do-bind form relies on. Under Haskell2010 without them, the same local is a shadowing
  error.
- **The `.hie` annotation checker handles the new do-binds.** It sees binds that feed
  `{..}` like any others: deleting one bind's type made `tests/check-annotations.sh`
  report it (`do src/Main.hs 486 … stepCount IORef Int`).
- **ormolu reads `default-language` from the `.cabal` file.** Under GHC2021 it rewrites
  `import qualified X as Y` to `import X qualified as Y` (`ImportQualifiedPost`). Files
  outside the cabal file's `hs-source-dirs` (`tools/BindingTypes.hs`) are formatted
  without it and keep the prefix form.
- **`newSpim` was converted by a codemod** that paired each field of `data Spim` with
  its value from the positional chain, so no value was transcribed by hand. Running it a
  second time changed nothing.

These lessons went into the shared `haskell-coding-standard.md`
(github.com/billsix/runClaudeInContainer `tasks/reference/`, and its two
runCrushInContainer copies) as a "Records" section.

## Verification (2026-12-08, in the project image)

- `port/haskell/build.sh` (`-Wall -Werror`) is clean.
- `tests/check-annotations.sh` is clean.
- `lint.sh` (hlint) gives 47 hints, the same set as the parent commit.
- `meson test --suite port-haskell` passes 99 of 99. That suite runs the C engine's
  suites against the port, plus the engine comparisons.
- `ormolu --mode check` is clean on every file `entrypoint/format.sh` formats.
- `make ci-local` passed both CI jobs on the finished branch, building the images
  without the layer cache: `format` (`make check-format MINIMAL_IMAGE=1`) and `test`
  (`make image MINIMAL_IMAGE=1 RUN_SANITIZERS=1`).
