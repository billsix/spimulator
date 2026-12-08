# Haskell port: build records by field name (record syntax, RecordWildCards)

**Status:** proposed — decisions recorded 2026-12-08; work not started, waits for the
maintainer's go-ahead

**Priority:** 6

**Difficulty:** 3

**Created:** 2026-12-08 (William Emerison Six <billsix@gmail.com> asked whether
`{-# LANGUAGE RecordWildCards #-}` would give the port's constructors named arguments)

## BLUF

The Haskell port builds every record positionally. The worst case is `newSpim`, which
fills 76 fields of `Spim` with an unlabeled `<$> … <*>` chain. The plan is to build
records by field name, choosing the form by how the fields are produced:

- **Pure fields:** plain record construction, `Foo {field = expr}`. It needs no
  extension.
- **Fields produced by IO actions:** do-binds named like the fields, then
  `RecordWildCards`' `Foo {..}`.
- **Patterns:** never `{..}`.

This task is done when the constructions listed in the inventory below are converted,
every port gate passes, and the lessons are written into the shared Haskell standard
(the last step).

## Context

- **Read first:**
  - `port/haskell/README.md` ("Conventions").
  - The shared Haskell standard: `haskell-coding-standard.md` in
    github.com/billsix/runClaudeInContainer, `tasks/reference/`. In particular read
    "Type annotations" and "Locals and helpers".
- **Build:** `port/haskell/build.sh` runs plain `ghc --make -Wall -Werror`. With no
  `default-language`, GHC 9.10.3 (the image's version) compiles under **GHC2021**.
  `port/haskell/spimulator-haskell.cabal` says `default-language: Haskell2010`; see
  Findings, item 6.
- **Probes:** `tasks/adhoc/haskell-port-record-construction-syntax/probes/*.hs` are
  small GHC programs, one claim each, and `run-probes.sh` compiles them under the port's
  flags. Reproduce with
  `[HOST] make shell-exec SCRIPT=tasks/adhoc/haskell-port-record-construction-syntax/run-probes.sh`.
  The expected results are recorded in Findings.

## What the extensions do (background)

- **Record construction syntax**, `Opts {verbose = True, level = 3}`, is standard
  Haskell. It already gives named arguments, in any order. Leaving out a field is an
  error under `-Wall -Werror`: `-Wmissing-fields` is on by default.
- **`NamedFieldPuns`:** `Opts {verbose, level}` means
  `Opts {verbose = verbose, level = level}`, in both patterns and construction. Each
  field is still listed by name.
- **`RecordWildCards`:** `Opts {..}` means "every field, from the variable of the same
  name".
  - In a pattern it binds every field.
  - In construction it fills each field from a same-named variable bound locally.
  - It never fills a field from a top-level or imported binding (probe P5).
- **Related, not proposed here** (Decisions, item 3):
  - `OverloadedRecordDot`: `s.optionQuiet` instead of `optionQuiet s`.
  - `DuplicateRecordFields`: two records may share a field name, so the
    `scanState…`/`immediateExpression…` prefixes could go.

## Findings (GHC 9.10.3, `-Wall -Werror`, in the image and the sandbox)

1. **`NamedFieldPuns` is already on; `RecordWildCards` is not.** Puns compile with no
   pragma under plain `ghc`, because GHC2021 includes them (P1). `{..}` is rejected
   until you add `{-# LANGUAGE RecordWildCards #-}`: "Illegal \`..' in record
   construction" (P2).

2. **Construction with `{..}` is checked.** If a field has no same-named local in scope,
   the build fails with `-Wmissing-fields` ("Fields of 'Opts' not initialised: level")
   (P3). A top-level binding of that name does not count (P5). So a misspelled or
   forgotten do-bind is a compile error, not a silent `undefined`.

3. **The do-bind shape works and keeps every binding typed** (P6). It looks like this:

   ```haskell
   newMachine = do
     quiet :: IORef Bool <- newIORef False
     steps :: IORef Int <- newIORef 0
     pure Machine {..}
   ```

   The annotate-every-binding rule then states each field's type at the line that
   creates it. That is exactly what the positional `<*>` chain hides.

4. **`{..}` in a pattern is the risky side.** It brings *every* field into scope, so it
   collides with the port's own rules:

   - A `where`/`let` helper or local named like any field fails `-Wname-shadowing`, even
     when the wildcard's use of that field is incidental (P4). `Spim {..}` in a function
     head would put 76 names in scope, so almost any local would collide.
   - If no wildcard field is used, `-Wunused-record-wildcards` fails the build (P4).
   - A reader can't see where a name comes from, which goes against the standard's
     "imports are explicit" reasoning.

5. **Shadowing a field selector is silent once puns or wildcards are on** (P7). Under
   GHC2021, a local named like a field (`let verbose = …`) gives no shadowing warning.
   Under Haskell2010 without those extensions, the same code fails `-Wname-shadowing`.
   The do-bind shape in item 3 relies on this.

6. **The cabal file cannot build the port, independent of this task.** Under
   `-XHaskell2010`, every do-bind signature is "Illegal type signature" (P6). That is
   because `ScopedTypeVariables` is in GHC2021, not Haskell2010. The same check on the
   real source fails too: `ghc -fno-code -XHaskell2010 -isrc src/Main.hs` errors on the
   first module it type-checks. The `.cabal` header says it exists "for editors and for
   cabal users", and both of those would use Haskell2010. The fix is
   `default-language: GHC2021` (Decisions, item 2).

7. **Probe noise:** the `-Wunused-top-binds` errors in P3, P5 and P7 come from a probe
   field that is never read. They are not findings.

## Inventory: positional constructions in `port/haskell/src`

Found by grepping for each record type's constructor applied to arguments. Re-grep
before editing; line numbers rot.

| Record (fields) | Site | Fields produced by | Proposed form |
| -- | -- | -- | -- |
| `Spim` (76) | `State.hs` `newSpim` | `newIORef` / `newArray` | do-binds + `Spim {..}` |
| `Repl` (7) | `Main.hs` (REPL setup, `Repl <$> newIORef …`) | `newIORef` | do-binds + `Repl {..}` |
| `Label` (7) | `SymbolTable.hs` `lookupLabel` | 2 pure + 5 `newIORef` | do-binds + `Label {..}` (the 2 pure fields as `let` bindings or explicit `field = expr`) |
| `ScanState` (11) | `State.hs` `initialScanState` | pure | `ScanState {scanStateInput = input, …}` |
| `Options` (5) | `Main.hs` `spimMain` (`opts0`) | pure | record syntax |
| `Loading` (6) | `Main.hs` (`loop 0 argv opts0 (Loading False …)`) | pure | record syntax |
| `ImmediateExpression` (4) | `Assemble.hs` (2 sites), `Parser.hs` (1) | pure | record syntax |
| `Instruction` (5) | `Types.hs` `emptyInstruction` | pure | record syntax |
| `Node` (3) | `Parser.hs` (2 sites) | pure | record syntax |
| `NameValueValue` (3) | `OpcodeTables.hs` (4 comprehensions) | pure | record syntax (optional; 3 fields, short names) |
| `OpRow` (4) | `Opcodes.hs`, ~360 rows | generated table | **leave positional** (Decisions, item 4) |
| `UpwardSegment` (6) | `Memory.hs` (2 sites) | — | already record syntax; the model to follow |

Not in scope: record *updates* (`ld {badUsage = True}`) are already by name (50 sites),
and field reads stay accessor calls (`upTop segment`).

## How it interacts with the house rules

- **Annotate every binding:** do-binds feeding `{..}` carry their types like any
  do-bind. Record-syntax construction adds no binding.
- **Standard rule 1, "a binding used once is inlined":** a do-bind that exists only to
  feed `{..}` is covered by its "monadic bind" exception. A *pure* value should not get
  a `let` just to feed `{..}`. Write `field = expr` in the construction instead: the
  field name is the name that rule 1's comment would have given it.
- **Do not shadow:** item 5 means the do-binds shadow the selectors silently. Within
  `newSpim` no selector is called after the binds, so nothing changes meaning. If one
  were called, the result would be a type error, not a wrong value.
- **The `.hie` annotation checker** (`port/haskell/tests/check-annotations.sh`): `{..}`
  in construction introduces no binders, so the checker should be unaffected. Confirm it
  on the first converted site (Plan, step 2).
- **`ormolu`:** formats `Foo {..}` and multi-line record syntax. Expect `newSpim` to
  grow from ~80 lines to ~80 do-bind lines plus `pure Spim {..}`, about the same.

## Plan

1. Set `default-language: GHC2021` in `spimulator-haskell.cabal`, as its own staged
   unit.
2. Convert `Repl` first, because it is small. Add the pragma to `Main.hs`, rebuild with
   `build.sh`, and run `check-annotations.sh`, to confirm the checker against a real
   `{..}`.
3. Convert `Spim`'s `newSpim`. Give each do-bind its field's type from the `data Spim`
   declaration and keep the field order. Then `Label`.
4. Convert the pure constructions to record syntax (inventory rows marked "pure").
5. Gates, all through the image:
   - `make shell-exec CMD='port/haskell/build.sh'`
   - `port/haskell/tests/check-annotations.sh`
   - `port/haskell/lint.sh`, which is advisory
   - the `port-haskell` meson suite, which includes the engine comparisons
   - `make check-format MINIMAL_IMAGE=1`, for ormolu
   - finally, `make image` (the repo's gate)
6. Update `port/haskell/README.md` ("Conventions") with one line on the construction
   rule.
7. **Last step (the maintainer's instruction):** write what was learned into the shared
   `haskell-coding-standard.md`.
   - Edit the canonical copy in runClaudeInContainer `tasks/reference/`, then re-copy it
     byte-identical to runCrushInContainer `tasks/reference/` and to
     `client/entrypoint/dotfiles/.config/crush/reference/`. Its banner names all three.
   - Candidate content:
     - a "Records" subsection under "Data, names and modules": the construction forms
       table above, and "never `{..}` in a pattern", with the shadowing and
       unused-wildcard reasons;
     - in "(a)", a note that GHC2021 is plain `ghc`'s default, but a `.cabal`
       `default-language` overrides it, and Haskell2010 rejects do-bind signatures;
     - the rule-1 interaction above.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-08)

All four questions were answered with the recommendation. No question is open.

1. **Patterns stay accessor calls.** No `{..}` and no puns in function heads (e.g. not
   `growSegment UpwardSegment {upTop, upLimit, upBytes}`). The task covers construction
   only, which is what the maintainer asked about; Findings, item 4 is why `{..}` in a
   pattern is unsafe here.
2. **The cabal file is fixed in this task:** `default-language: GHC2021`, staged as its
   own unit ahead of the conversion (Plan, step 1). It is a one-line, pre-existing bug
   (Findings, item 6) that anyone opening the port in an editor hits.
3. **`OverloadedRecordDot` and `DuplicateRecordFields` are out of scope.** Changing them
   would touch every field read (about 230 accessor calls on the prefixed records alone)
   and every field name. Any later look at them gets its own task.
4. **`OpRow` in the generated `Opcodes.hs` stays positional.** It is a table, one row
   per opcode, written by `tools/gen_opcodes.py`, and named fields would quadruple each
   row with no gain in readability. The generator is not touched.
