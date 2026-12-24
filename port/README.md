# Ports of the spimulator engine

Implementations of the engine in other languages, side by side with the C one. **The C
engine is the standard**: each port must behave the same (same stdout, stderr and exit
status), checked against it. How a floating-point number is printed is the one
difference allowed; it is reported as a warning. Rules, ordering and decisions:
`tasks/reference/engine-ports-design.md`.

| Port | Directory | Command | Task |
| -- | -- | -- | -- |
| Python | `port/python/` | `spimulator-python` | `tasks/archive/2026/11/10/engine-port-python.md` |
| GHC Haskell | `port/haskell/` | `spimulator-haskell` | `tasks/archive/2026/11/10/engine-port-haskell.md` |
| Rust | `port/rust/` | `spimulator-rust` | `tasks/archive/2026/11/10/engine-port-rust.md` |

Each port takes the C engine's flags and arguments, the teaching mode's included
(`-explain`, `-encoding`, `-practice`, `-explain-only`, and the REPL's `explain`, `more`
and `watch`).

In the container all three commands are on the `PATH` beside the C `spimulator` (in
`/usr/local/bin`), so `spimulator-rust -f helloworld.asm` works from any directory. They
are the image's build: `port/install.sh` copies the compiled Rust and Haskell binaries
and the Python package there during `make image`, then fails the build unless each runs
`helloworld.s` as the C engine does. After editing a port in `make shell`, run its
in-tree launcher (`port/rust/spimulator-rust` and so on), which rebuilds when a source
file is newer than its binary; the tests always call the in-tree launchers.

Each port's opcode table is generated from `include/opcodes.tsv` by
`tools/gen_opcodes.py` (`make generate`), like the C engine's. A port in a new language
adds an emitter there: `tasks/reference/opcode-table-generator.md`, "Adding an engine
port in a new language".

The C engine and the Python and Rust ports also have a graphical teaching mode,
`make gui-c`, `make gui-python` and `make gui-rust` (`README.md`, "The graphical
teaching mode"). Each is a window over a session layer, `gui/session.c`,
`port/python/spimulator_gui/session.py` and `port/rust/src/session.rs`; the three must
answer alike, which the meson test `gui-sessions` checks. **A change to a port's
teaching mode shows up there too.** `make gui-check` opens both windows on a virtual
display. Design: `tasks/reference/explain-gui-design.md`.

## The other compiler here: `spimcc-haskell`

`port/spimcc-haskell/` is not a port of the engine and follows the opposite rule. It
compiles SpimC, the subset of C that the students' compiler
(`examples/src/lang/spimcc/spimcc.c`) accepts, and **the Haskell program is the
standard**: it defines the language, in about 1,000 lines, with Parsec. Each later
version of the language gets a Haskell program of its own.

- `src/Syntax.hs` is the syntax as data types, `src/Parser.hs` the grammar,
  `src/Generate.hs` the meaning of each construct, as MIPS.
- `port/spimcc-haskell/spimcc-haskell < program.c > program.asm` runs it, building it
  first when it is out of date.
- Its assembly behaves as the C compiler's does; the text differs (no SYMBOL TABLE and
  no brackets).
- The meson tests `spimcc-haskell` (every demo) and `spimcc-haskell-compare`
  (`tests/compare_compilers.py`: small programs at the edges of the language, through
  both compilers) check it. Where the C compiler is wrong, the case is listed in that
  script's `KNOWN`, and what to do about it is the maintainer's decision (the last ones:
  `tasks/archive/2026/12/24/spimcc-differs-from-its-definition.md`).

## Testing a port

```
# [CONTAINER] the C engine's own suites, run against a port, plus the comparison:
meson test -C builddir --suite port-python

# [CONTAINER] just the case-by-case comparison with the C engine:
port/harness/compare_engines.py --reference builddir/spimulator --engine port/python/spimulator-python
```

The Haskell and Rust launchers compile their port on first use when the binary is
missing or older than a source file. The image build does not rely on that. A Dockerfile
layer builds both binaries before `meson test`, and `port/check-binaries-fresh.sh` fails
the build if they are missing or stale. Otherwise the first test to call a launcher
would pay for the compile, and the regression cases that run under `timeout 10` would
fail on a slow or loaded machine
(`tasks/archive/2026/11/15/port-lazy-build-times-out-image-gate.md`).

`port/meson.build` registers, for each port in its `ports` list:

- every regression test, every examples demo, and the documented example commands;
- `port/harness/compare_engines.py` (its cases are in `port/harness/corpus.txt`),
  `port/harness/compare_all_programs.py` (every `.s`/`.asm` in the repo) and
  `port/harness/compare_repl.py` (the REPL sessions in `port/harness/repl_corpus/`,
  whole transcripts, covering every REPL command);
- a check of the port's float formatter against glibc (`python-float-format`,
  `haskell-float-format` and `haskell-strtod`, `rust-cargo-test`);
- the port's lint gate, `port/<port>/lint.sh` (`port-python-lint`, `port-rust-lint`, and
  `port-haskell-hlint`, which is advisory). The Python gate runs ruff (it fails on a
  module, class or function without a Google-style docstring), ty, the
  annotate-every-binding check, and the doctests in every module
  (`port/python/run_doctests.py`). The Rust gate runs rustfmt and clippy with warnings
  as errors, and `port/rust/Cargo.toml` turns on `missing_docs` and
  `clippy::missing_docs_in_private_items`, so it fails on any item, private ones
  included, without a doc comment. `rust-cargo-test` runs the examples in the doc
  comments (the doc tests) and the unit tests of the private helpers;
- for Haskell, `haskell-annotations` (every do-bind and `let`/`where` binding has a
  written type) and `haskell-examples`: `port/haskell/tests/check-examples.sh` runs
  doctest over every module, so each example (`>>>`) in a Haddock comment gives the
  result written under it. Every top-level item, constructor and field of
  `port/haskell/src/` has a Haddock comment; no tool enforces that part.
