# The engine ports: the rules every port follows

The spimulator engine has implementations in C (`src/`), Python (`port/python/`), GHC
Haskell (`port/haskell/`) and Rust (`port/rust/`). This doc records the rules they share
and why. The day's history (who did what, in what order, and the C bugs the ports found)
is in `tasks/archive/2026/11/10/engine-ports.md`. Each port's own decisions are in its
done-record, `tasks/archive/2026/11/10/engine-port-{python,haskell,rust}.md`.
Per-language lessons are in `tasks/reference/engine-port-language-choice.md`. Decided by
the maintainer (William Emerison Six <billsix@gmail.com>) and the agent on 2026-11-10.

## The rules

- **The C engine is the standard** (William Emerison Six <billsix@gmail.com>,
  2026-11-10). A difference between a port and C is a bug in the port, unless it exposes
  a bug in C. Then the C bug is fixed first, with a regression test, and the port
  follows; a port never carries a "C is wrong here" exception. Whether a port could
  later become the standard is left open ("for now").

- **Equivalent means functionally identical** (William Emerison Six <billsix@gmail.com>,
  2026-11-10): for the same arguments and stdin, the same stdout, stderr and exit
  status, on every case in the corpus.

- **Float-to-text differences do not gate a port.** Where two outputs differ only inside
  a printed floating-point number, and the two numbers parse to the same value, or to
  values within 4 units in the last place of a double (`ULP_TOLERANCE` in
  `port/harness/compare_engines.py`), the harness reports a formatting difference as a
  warning and passes the case. Two NaNs count as the same whatever their sign. Anything
  beyond that is a functional failure: `0.5` against `0.6`, or `3.14159` against
  `3.1416`, is a different value, not a formatting difference. (William Emerison Six
  <billsix@gmail.com>, 2026-11-11, from `tasks/review/2026/11/11/repo-review.md` §5.1;
  the earlier rule also forgave one unit in the last printed digit, which passed real
  errors.) A port still matches glibc exactly where that is cheap: each port's formatter
  is checked against glibc by a meson test in its suite (`python-float-format`,
  `haskell-float-format`, `rust-cargo-test`), so a warning should be rare. (William
  Emerison Six <billsix@gmail.com>, 2026-11-10: "floating point to string issues are not
  something that should stop a port … but if you can fix it like you do for ghc haskell,
  please do.")

- **The corpus:** `tests/`, the AST-parity goldens, `tt.alu.bare.s`/`tt.fpu.bare.s`
  under `-bare`, `allinsts.s` from `f570a87^`, the examples, the PGU programs. A case
  that cannot be run deterministically (timing, environment addresses) is fixed or
  excluded by name in the harness, with the reason.

- **One harness for all engines**: each engine is a command line, so adding a port is
  one entry. It runs as a meson suite, so `make image` gates every port.

- **The Python port documents itself with docstrings and doctests.** Every module, class
  and function of `port/python/spimulator_py/` has a Google-style docstring, and
  `port/python/lint.sh` fails on a missing one (ruff's `D` rules, set in
  `port/python/pyproject.toml`). A function has a doctest unless it prints to stdout or
  stderr, reads stdin, the terminal, the clock, a file or the environment, or ends the
  process. `port/python/run_doctests.py` runs every module's doctests in one process, so
  the modules' state is shared: an example that needs a machine starts with
  `spim_utils.initialize_world(None, False)` or its module's own initializer, never
  prints a token number (they change with `include/opcodes.tsv`), and puts back any
  option or flag it sets. A doctest reads a module variable that the code rebinds
  through the module (`memory.data_top` after `from spimulator_py import memory`),
  because the doctest's globals are a copy of the module's. The doctests document the
  port; the comparisons with the C engine remain the test of its behaviour. The
  generated `opcode_table.py` gets its examples from the emitter in
  `tools/gen_opcodes.py`. Record:
  `tasks/archive/2026/12/19/port-python-docstrings-and-doctests.md`.

- **The Rust port documents itself with doc comments and doc tests.** Every item of
  `port/rust/src/` has a `///` (or `//!`) doc comment, fields, variants and private
  items included: `port/rust/Cargo.toml` turns on `missing_docs` and
  `clippy::missing_docs_in_private_items`, and `port/rust/lint.sh` makes warnings
  errors. A public function has a `# Examples` block, which `cargo test` compiles and
  runs (the meson test `rust-cargo-test`), unless it prints to stdout or stderr on the
  path an example would take (the port writes straight to the file descriptors, so the
  test harness does not capture the output), reads stdin, the terminal, the clock, a
  file or the environment, or ends the process. A doc test can only call `pub` items,
  and visibility is not widened for one: a private helper whose example is worth having
  has a `#[test]` in the `#[cfg(test)] mod tests` at the bottom of its file, and
  otherwise is exercised by its public caller's example. Each doc test is its own
  process with its own `Machine`, so examples share no state. An example that needs a
  machine starts with `Machine::new()` and `initialize_world(None, false)`, assembles
  from a byte string with `parser_initialize` and `parse_file`, annotates every `let`,
  and names tokens by their `TOKEN_*` constants, never by number (the numbers change
  with `include/opcodes.tsv`). The generated `opcodes_table.rs` and `opcode_types.rs`
  get their doc comments and examples from the Rust emitter in `tools/gen_opcodes.py`.
  Record: `tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md`.

- **The Haskell port documents itself with Haddock comments and examples.** Every
  top-level binding, type, instance and foreign import of `port/haskell/src/` has a
  `-- |` comment, and so has every field and every constructor of a type with more than
  one (a type's only constructor is described by the type's comment). Nothing enforces
  the comments: the port is built without Haddock. A binding has an example (`>>>`)
  unless it reads standard input, changes the process's own handles, locates a file from
  the running executable's path, writes a file into the working directory, or is the
  process's entry. doctest runs the examples (`port/haskell/tests/check-examples.sh`,
  the meson test `haskell-examples`; the tool and what was measured of it are in
  `tasks/reference/haskell-doctests.md`). It types each example into GHCi with the
  module loaded, so an example calls private functions, and what a function prints is
  part of its expected output, standard error and the port's direct writes to the file
  descriptors included. A module whose examples need a machine has a `-- $setup` chunk
  that binds `machine :: Spim <- newSpim` and defines its helpers; each comment's
  examples start from that setup with a fresh machine. Bindings in an example are typed
  (`label :: Label <- lookupLabel machine "x"`), a token whose number comes from
  `include/opcodes.tsv` is named by its `TOKEN_*` constructor or matched with `...`,
  never written as a number, and addresses are shown in hex. The generated `Opcodes.hs`
  and `OpcodeTypes.hs` get their comments and examples from the Haskell emitters in
  `tools/gen_opcodes.py`. Record:
  `tasks/archive/2026/12/19/port-haskell-docstrings-and-doctests.md`.

- **Layout:** `port/python/`, `port/haskell/`, `port/rust/`, the harness under
  `port/harness/` (William Emerison Six <billsix@gmail.com>, 2026-11-10: "port works for
  now").

- **A port's opcode table is generated, not written or parsed** (2026-11-11).
  `tools/gen_opcodes.py` writes every engine's table from `include/opcodes.tsv`,
  including the decode table that settles shared encodings. A new language adds an
  emitter there: `tasks/reference/opcode-table-generator.md`, "Adding an engine port in
  a new language".

- **Each port is a command with the C engine's CLI**: `spimulator-python`,
  `spimulator-haskell`, `spimulator-rust`. It takes the same flags and arguments as
  `spimulator`, so the harness and the example headers call each one the same way.

- **The image installs every port's toolchain, unconditionally** (William Emerison Six
  <billsix@gmail.com>, 2026-11-10: "no conditions for that in the Dockerfile"). One
  group script, `entrypoint/05-install-ports.sh` (`python3`, `ruff`, `ty`, `ghc`,
  `hlint`, `rust`, `cargo`, `clippy`, `rustfmt`), runs from the Dockerfile with no `ARG`
  and no `if`. A lean image keeps it too, since the ports are part of the test gate. The
  first port to start adds the script and lists every language; later ports only use it.
  GHC adds about 1 GB.

- **When a port is done, the examples show it** (William Emerison Six
  <billsix@gmail.com>, 2026-11-10). Every example's BUILD AND RUN header gains a line
  per finished port, after the `spimulator` line:

  ```
  *   the same assembly, in the Python port:
  *     $ spimulator-python -f echo.asm hello world
  ```

  `tools/check_example_commands.py` runs each documented `spimulator*` line and compares
  it with the native run, as it does for `spimulator`, so the documented commands stay
  tested. Its docstring, `tasks/reference/example-c-teaching-style.md` and the example
  template get the new line too. This is the last step of each port's task.

- **The teaching mode was ported last** (William Emerison Six <billsix@gmail.com>,
  2026-11-10; done 2026-12-21). Each port stopped after the CLI/REPL milestone, and
  `-explain` waited for `tasks/archive/2026/11/11/explain-mode-correctness-bugs.md` and
  `tasks/archive/2026/12/20/explain-levels-redesign.md` in C, because porting it then
  would have ported output that was about to change. Each port mirrors the four C
  files one module per file (`explain-source.c`, `explain-c.c`, `explain.c`,
  `explain-views.c`); its narration must match C byte for byte, wrapping counted in
  bytes, so the ports carry C's UTF-8 text as bytes. Where C compares names by pointer
  (the routine a step is in), each port keeps one shared value per name and compares
  identity. Record: `tasks/archive/2026/12/21/engine-ports-teaching-mode.md`.

- **Order of milestones, the same for every port:** machine arithmetic → assembler
  (gate: AST-parity bytes) → executor + syscalls (gate: regression + examples) →
  CLI/REPL → teaching mode (`-explain`, after
  `tasks/archive/2026/11/11/explain-mode-correctness-bugs.md` lands in C).

## How a port is tested

`port/meson.build` lists the ports (`ports`). For each port it registers, in the suite
`port-<name>`:

- every regression test except the teaching mode;
- every examples demo;
- the documented example commands (`tools/check_example_commands.py --port`);
- `port/harness/compare_engines.py`: 35 cases from `port/harness/corpus.txt`;
- `port/harness/compare_all_programs.py`: every `.s`/`.asm` in the repo, assembled six
  ways and run, about 1,300 cases, six skipped by name (two step-limit programs and
  yes(1), in run and listing modes).
- `port/harness/compare_repl.py`: 26 REPL sessions from `port/harness/repl_corpus/`,
  covering every command in `src/spim.c`'s command table, compared as whole transcripts
  (stdout, stderr, exit status and any `dump` files).

The image build runs them all. A behavior change in C fails every port's suite until the
port follows it.

**Compiled ports are built before the tests, never by them.** The Haskell and Rust
launchers (`port/haskell/spimulator-haskell`, `port/rust/spimulator-rust`) build their
binary on first use when it is missing or older than a source file, which keeps
`make shell` edits live. The image build must not rely on that. A test that triggered
the compile would pay for it inside its own time limit, and the regression cases in
`tests/run-test.sh` that run under `timeout 10` would then fail whenever the build was
slow: the ghc build takes about 9 s on an idle machine, and more while meson runs tests
in parallel. So the Dockerfile builds both binaries in their own layer before
`meson test`. The test layer starts with `port/check-binaries-fresh.sh`, which repeats
each launcher's staleness test and fails the build, on every machine, if a binary is
missing or stale. A new compiled port adds its build to that layer and its check to that
script.

**Heavy checks carry an explicit meson `timeout:`.** Under the image build's full
parallelism (the port suites included), a test runs several times slower than alone. For
example, `designated_init_check` takes about 4 s alone and 45–49 s in the build. Meson's
30 s default is too short for such a test, so `dispatch_check` and
`designated_init_check` get `timeout: 300` in `meson.build`, and the port suites get
600–3600 s in `port/meson.build`. A new test that does real work (a clang pass over the
tree, a whole-corpus comparison) gets an explicit `timeout:` too. A new port is an entry
in `ports`, plus `tools/add_port_lines.py NAME LABEL` for the example headers.

## What is not ported yet

Nothing: every flag and REPL command of the C engine, the teaching mode's included, is
in all three ports (2026-12-21).
