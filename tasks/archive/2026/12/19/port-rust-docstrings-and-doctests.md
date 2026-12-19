# Rust port: doc comments and doctests everywhere feasible

**Done:** 2026-12-19, on the branch `port-docstrings-and-doctests`, by the agent in an
overnight batch that William Emerison Six <billsix@gmail.com> authorized to commit
unsigned and to decide its own open questions.

**Before it:** `tasks/archive/2026/12/19/port-python-docstrings-and-doctests.md` (same
request; it holds the maintainer's words). **Follow-up:**
`tasks/archive/2026/12/19/port-haskell-docstrings-and-doctests.md`.

## What was done

Every item of the Rust engine port (`port/rust/src/`, 24 files) has a `///` or `//!` doc
comment, private items, fields and variants included, and the lint gate fails on a
missing one. Every public function for which an example is feasible has a `# Examples`
block that `cargo test` compiles and runs; private helpers have unit tests in a
`#[cfg(test)] mod tests` at the bottom of their file. No code changed: the diff is doc
comments, test modules, `port/rust/Cargo.toml` (the two lints), the Rust emitter of
`tools/gen_opcodes.py`, and the docs. The convention is recorded in
`tasks/reference/engine-ports-design.md` ("The Rust port documents itself with doc
comments and doc tests") and `port/README.md`.

Counts, from `tasks/adhoc/port-rust-docstrings-and-doctests/inventory.py` (a line scan
of the source that relies on rustfmt's layout; removed with this task's archive commit).
"Doc test" means the item's own doc comment holds an example that cargo runs.

| kind | total | doc comment before | after | doc test before | after |
| -- | -- | -- | -- | -- | -- |
| module file | 24 | 24 | 24 | 0 | 11 |
| struct | 24 | 24 | 24 | 0 | 9 |
| enum | 11 | 11 | 11 | 0 | 6 |
| type alias | 2 | 2 | 2 | 0 | 0 |
| const | 417 | 74 | 417 | 0 | 2 |
| free function | 76 | 69 | 76 | 17 | 38 |
| method | 337 | 319 | 337 | 0 | 177 |

- The compiler's and clippy's missing-docs lints reported 450 items before (343 of them
  the generated token constants, the rest fields, variants and methods) and report none
  now.
- `cargo test` ran 17 doc tests and 1 integration test before; it runs 244 doc tests, 90
  unit tests and the same integration test now.
- The source grew from 12,304 lines to 19,373.

Of the 413 functions and methods, 215 have a doc test, 138 are covered by a unit test
(private ones, and one public method, below), and 60 have neither.

## The 60 functions with neither a doc test nor a unit test, by reason

- **Prints to stdout or stderr on every path an example could take (23).** The port
  writes straight to the file descriptors, so the test harness does not capture the
  output and nothing can be asserted. `instruction`: `print_instruction`. `pseudo_op`:
  `parse_error`, `parse_warn`, `check_immediate_range`, `check_unsigned_immediate_range`
  (the two checks have a quiet path with nothing to assert). `parser`: `parse_error_at`,
  `parse_error_on_line`. `symbol_table`: `print_symbols`. `memory`: `print_memory`.
  `machine`: `error`, `error_bytes`, `write_stdout`. `spim_utils`:
  `write_startup_message`, `list_breakpoints`. `display`: `print_text_listing`.
  `console`: `put_console_char`. `cli`: `run_and_report`, `print_command`,
  `print_register`, `print_floating_point_register`, `parse_spim_command`,
  `dump_command`, `explain_not_supported`.
- **Reads stdin (5).** `console`: `read_input_byte`, `read_integer_input`,
  `get_console_char`, `read_command_line`. `cli`: `top_level`.
- **Reads or writes a file, reads the environment, sets a signal, or is the process's
  entry or exit (10).** `spim_utils`: `read_assembly_file`. `console`:
  `restore_sigpipe`. `machine`: `fatal_error`. `cli`: `environment`,
  `initialize_run_stack`, `exit`, `write_assembled_code`, `dump_segments`, `main`.
  `main.rs`: `main`.
- **Reads the clock (2).** `run`: `start_coprocessor_0_timer`,
  `poll_coprocessor_0_timer`.
- **Shown in another item's example, or a `Default::default` (7).** `machine`:
  `run_error` and `install_panic_hook` run inside `catch_run_error`'s example;
  `Options::default` is in the `Options` example and `Machine::default` is
  `Machine::new`. The `default` of `ScanState`, `SymbolTable` and `MappedIo`.
- **Private, exercised through a public caller's example (6).** `instruction`:
  `increment_text_location`, `store_instruction`, `i_type_full_word`, `resolve_a_label`
  (through `Machine::r_type`, `i_type` and `j_type`). `listing`: `listing_write`
  (through every `listing_*` example). `run`: `execute_floating_point_unit` (reached
  through `run_spim`; no example or unit test runs a floating-point instruction through
  it, though its helpers `double_operation`, `move_double` and `compare` are
  unit-tested).
- **Private and needs a long machine state (1).** `instruction`:
  `compensate_lui_for_sign_extension` (a `lui`/load pair with a recorded label).
- **Foreign declarations (6).** `console`: `sys::read`, `write`, `open`, `close`, `poll`
  and `signal`, exercised through the `*_fd` wrappers' examples.

One public method has a unit test instead of a doc test:
`Machine::check_memory_mapped_io` (`memory.rs`). Its visible effect needs a typed or a
printed character, so the test sets the private console fields directly.

## Decisions

The first three were written into this task before the work; the rest were made during
it. All are the agent's, under the maintainer's instruction to use discretion and log
it.

01. **Private items are documented too.** The request is docstrings "everywhere
    feasible", and the Python port documents its private helpers.
02. **A missing doc comment fails the gate, set in one place.** `port/rust/Cargo.toml`
    has a `[lints]` table turning on `missing_docs` and
    `clippy::missing_docs_in_private_items` as warnings, and `port/rust/lint.sh` already
    passes `-D warnings`. The table covers the library, the binary and the integration
    test, where a crate attribute would have to be repeated in each root file.
03. **No item was made `pub` so that a doc test could reach it.** Visibility says what
    other modules may call. A private function whose example is worth having has a
    `#[test]` beside it, and its doc comment shows the example in a `text` fence where
    an illustration helps.
04. **No `#[test]` was deleted.** The rule was to replace only an exact duplicate; the
    source files had no unit tests before, and `port/rust/tests/cformat_vs_c.rs` is a
    comparison with glibc.
05. **The parser's private grammar methods are tested by grammar family.** `parser.rs`
    has 51 private methods covered by 19 unit tests; each test's doc comment names the
    helpers it covers. The tests parse with `print_ast_only` set and compare the
    `-print-ast` dump with the line and column stamp removed, so the expected text
    follows from the grammar.
06. **How an example is written.** `use` lines are shown; every `let` is annotated; a
    machine starts with `Machine::new()` and `initialize_world(None, false)` and
    assembles from a byte string; tokens are named by their `TOKEN_*` constants, never
    by number. The `listing_*` examples hide (with `#` lines) a 12-line writer over a
    shared buffer that reads back what went to the public field `machine.listing`; the
    module example of `listing.rs` shows that writer in full. No API was added for it.
07. **`# Panics` names unwinds, not exits.** A function that can unwind with `run_error`
    or index out of range says so under `# Panics`; one that ends the process through
    `fatal_error` says so in prose.
08. **`catch_run_error`'s example calls `run_error`.** It installs the panic hook and
    shows the `None` path. The message goes to the doc test's own stderr, which rustdoc
    captures, so the test output stays quiet.
09. **The generated files.** `opcodes_table.rs` and `opcode_types.rs` got a doc comment
    on each of the 343 token constants and an example on `OPCODE_ROWS`, `DECODE_TABLE`
    and `OpType` from the Rust emitter in `tools/gen_opcodes.py`, which computes the
    expected values from the data files. The emitter's module comment for
    `opcode_types.rs` named a variant by a spelling the enum does not have
    (`RdRsRtInst`) and now names the real one. After `python3 tools/gen_opcodes.py` only
    those two files changed.
10. **Doc text that named a parameter by another name** (`addr`, `pc`, `rt`, `cc`,
    `arg`) was corrected to the parameter's name where the comment was touched.
11. **The work was split by file among four parallel workers**, each owning a disjoint
    set of files with its own build directory, and the results were gated together.
12. **Where the work ran.** The project's image was being built by another process
    (`podman image exists spimulator` was false, and a `podman build -t spimulator` was
    running), and a second build must not run beside it. So every gate ran with the
    sandbox's own tools (cargo 1.100.0, clippy 0.1.100). This is the stated exception to
    "run a project's code in its own container".

## Proof of no behaviour change

- `tasks/adhoc/port-rust-docstrings-and-doctests/no_code_change.py cb5271e5` (the commit
  before this task's first): for each of the 24 source files it removes the `///` and
  `//!` lines and the trailing `#[cfg(test)]` module from the base and the working text,
  formats both with rustfmt, and compares. All 24 are the same. The formatting step is
  needed for `ast.rs`, where rustfmt lays two variants out on several lines now that
  their fields carry doc comments. In every file the test module is the last item.
- `meson test --suite port-rust`, which compares the port with the C engine on every
  regression case, demo and REPL transcript, passes unchanged.

## Gates

All in the sandbox, not in the project's container:

- `cargo fmt --check`: exit 0.
- `bash port/rust/lint.sh` (rustfmt, clippy with warnings as errors, the missing-docs
  lints on): exit 0.
- `cargo test --offline`: exit 0; 90 unit tests, 1 integration test and 244 doc tests
  passed, 0 failed.
- The same three (`cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`,
  `cargo test`) at each of the six work commits, in a scratch worktree: exit 0 each.
- `python3 tools/gen_opcodes.py --check`: exit 0. `ruff format --check` and `ruff check`
  on `tools/gen_opcodes.py`: clean.
- `meson setup`, `meson compile` and `meson test --suite port-rust` in a scratch build
  directory outside the repository: "Ok: 101, Fail: 0".
- `mdformat --check` on the Markdown touched: clean.

**Unverified:** the same gates inside the project's image; `make check-format`,
`make image` and `make ci-local`; the meson suites other than `port-rust`. The
formatters that ran (`rustfmt`, `ruff format`, `mdformat`) were the sandbox's versions.

## Found, not fixed

None of these was checked against the C engine unless it says so.

- `Machine::set_breakpoint` on a text-segment slot that holds no instruction stores the
  breakpoint instruction and returns `None`; `add_breakpoint` then reports "No
  instruction to breakpoint" and records nothing, yet the breakpoint instruction stays
  in memory.
- `parse_address` has a branch for `value+label` (`lw $t0, 4+table`) that is never
  taken: `parse_absolute_address` consumes the `+` first and reports "Expected integer
  after '+'".
- `label-4` without spaces is not the `label ± value` form: the scanner reads `-4` as
  one integer, so `addiu $t0, $t1, size-4` fails with "Extra tokens after instruction".
  `size - 4` works.
- `.word 1` typed at the REPL prints "Unknown spim command", because a directive scans
  as its own token and `read_assembly_command` wants an identifier starting with `.`.
  `. nop` (dot, space) is assembled. The help text reads ". -- Rest of line is assembly
  instruction to execute".
- `cli::main` is declared `-> i32` and never returns: every path ends in `Engine::exit`
  or `top_level`.
- `Memory::default()` answers "mapped" before any segment exists: on a `Machine::new()`
  with no `initialize_world`, `is_mapped(0x00400000)` is true.
- `initialize_run_stack` leaves `$sp` word-aligned, not double-word-aligned, although
  its comment says "align to a double word": the alignment happens before the pointer
  vectors are pushed. The Python record noted the same.
- `Label::is_defined` is `address != 0`, so a constant `X = 0` counts as undefined. It
  mirrors the C macro.
- `store_float` writes no listing line, unlike the other store helpers.
- `global_pointer_relative_offset` uses the `address` of a `gp` label as an offset from
  `$gp`; the field's doc comment in `symbol_table.rs` does not say so.
- An instruction stored by calling `Machine::r_type`, `i_type` or another builder
  directly after a file was parsed takes the scanner's last source line as its listing
  annotation. The parser does not reach this.
- `memory.rs` has two `format!` lines over 100 columns (130 and 136) and
  `instruction.rs` four code lines, all there before this work; rustfmt leaves them.
- A `-listing` text line is split across two lines. This one is already tracked, in
  `tasks/listing-text-event-splits-across-two-lines.md`.
- The annotate-every-binding rule has no checker for Rust, so the `let` bindings inside
  the examples and unit tests were annotated by review.
