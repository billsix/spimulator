# Python port: docstrings and doctests everywhere feasible

**Done:** 2026-12-19, on the branch `port-docstrings-and-doctests`, by the agent in an
overnight batch that William Emerison Six <billsix@gmail.com> authorized to commit
unsigned and to decide its own open questions.

**Follow-ups:** `tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md`, then
`tasks/archive/2026/12/19/port-haskell-docstrings-and-doctests.md`.

## The request (2026-12-19, the maintainer's words)

> spimulator - Make a task for the Python port, to add in docstrings and doctests
> everywhere feasible, per our python standard convention. As a follow-up task, do the
> equivalent for Rust, with their equivalent for docstrings, per our rust standard. As a
> follow-up task, do the same thing for Haskell, look up online how to do the equivalent
> of doctests.m, as a last step for this, update runClaude/runCrush language standards
> for haskell to use whatever package and style for doctests for haskell.

## What was done

Every module, class and function of `port/python/spimulator_py/` (25 modules) had its
docstring completed to the Google convention of the shared Python standard
(github.com/billsix/runClaudeInContainer
`tasks/reference/coding-standards/python-coding-standard.md`), and every function for
which an example is feasible got a doctest. No code changed: the diff is docstrings,
plus `port/python/pyproject.toml` and the Python emitter of `tools/gen_opcodes.py`. As a
check, each module's `ast.dump` with every docstring removed was compared between
`master` and the branch, and all 25 are equal.

Counts, from `tasks/adhoc/port-docstrings-and-doctests/inventory.py` (an `ast` walk of
the package, removed with this task's archive commit):

| kind | total | docstring before | docstring after | doctest before | doctest after |
| -- | -- | -- | -- | -- | -- |
| module | 25 | 25 | 25 | 0 | 18 |
| class | 20 | 20 | 20 | 0 | 20 |
| function (module and method) | 431 | 429 | 431 | 26 | 386 |
| nested function | 81 | 5 | 81 | 0 | 0 |

`port/python/run_doctests.py` ran 38 examples before and runs 1,992 now. The package
grew from about 12,400 lines to 17,473.

All 25 modules are done; none remains.

## The 45 functions without a doctest, by reason

- **Prints to stdout or stderr (20):** `console.output`, `message`, `error`,
  `run_error`, `fatal_error` (which also ends the process) and `put_console_char`;
  `display.print_text_listing`; `instruction.print_instruction`; `memory.print_memory`;
  `parser._parse_error_at`; `pseudo_op.parse_warn`, `parse_error` and `_range_warning`;
  `spim._report_breakpoint`, `_print_address`, `_print_register` and
  `_print_floating_point_register`; `spim_utils.write_startup_message` and
  `list_breakpoints`; `symbol_table.print_symbols`.
- **Reads stdin or the terminal (9):** `console.read_byte`, `read_input`,
  `read_integer_input`, `console_to_program` and `console_to_spim`;
  `memory.check_memory_mapped_io`; `spim._read_line`, `top_level` and
  `parse_spim_command`.
- **Reads or writes a file, reads the environment, handles a signal or is the process's
  entry (11):** `spim.main`, `_main`, `_after_arguments`, `write_assembled_code`,
  `_write_file`, `_dump_data_segment`, `_dump_text_segment`, `_dump_command` and
  `_control_c_seen`; `spim_utils._startup_environment` and `read_assembly_file`.
- **Reads the clock (2):** `run._start_coprocessor_0_timer` and
  `_poll_coprocessor_0_timer`.
- **Needs a machine state longer than a few lines (1):** `symbol_table._compensate_lui`
  (a `lui`/`addiu` pair in memory with a recorded forward reference).
- **A constructor whose class docstring holds the example (2):** `Instruction.__init__`
  and `CPU.__init__`.

The 81 nested functions (76 of them the step functions and factories inside `run.py`'s
instruction compilers) have a one-line docstring and no doctest: the doctest finder does
not collect a nested function, and the enclosing compiler's example runs it. Seven
modules have no example in the module docstring itself (`__init__`, `cformat`,
`machine`, `memory_layout`, `opcodes`, `options`, `traps`); their functions have them.

## Decisions

Made by the agent, under the maintainer's instruction to use discretion and log it.

1. **A missing docstring fails the gate.** `port/python/pyproject.toml` selects ruff's
   `D` rules with `convention = "google"`, so `port/python/lint.sh` (meson test
   `port-python-lint`) fails on a module, class or function with no docstring. One rule
   is ignored, `D403` (capitalize the first word): a summary may start with a
   parameter's name or a mnemonic (`value`, `x`, `bgez`), which stays lowercase. Five
   docstrings that hold a backslash became raw strings (`D301`).
2. **Doctest bindings are annotated by review, not by a checker.**
   `tools/check_local_annotations.py` does not read docstrings (it has no mention of
   doctests), so the bindings inside the examples (`>>> name: T = ...`) were annotated
   by hand. Teaching the tool to read doctest lines is a change for its source,
   github.com/billsix/runClaudeInContainer, and was not made.
3. **No plain test was deleted.** The port's tests compare it with the C engine; the
   doctests document single functions.
4. **Which docstring fields.** The docstrings follow the port's existing models
   (`machine.py`, `cformat.py`): a summary, prose, then `Args:`, `Returns:` and
   `Raises:` where they say something the signature and summary do not, then `Example:`.
   The standard's full field set on every function is for symbols a Sphinx book renders,
   which this package is not. A docstring that named a parameter by an older name
   (`addr`, `inst`, `expr`) was corrected to the current name when touched.
5. **How a stateful example is written.** All doctests run in one process, so an example
   that needs a machine starts with `spim_utils.initialize_world(None, False)` (or the
   scanner's or parser's own initializer), assembles its instructions from a bytes
   buffer, and puts back any option or flag it sets. No example prints a token number,
   which changes with `include/opcodes.tsv`. These rules are recorded in
   `tasks/reference/engine-ports-design.md`.
6. **Line length.** `E501` is off in this package, and its code has lines past 88
   columns. Doctest lines were kept to 88 columns where a rewrite was cheap; 19 run to
   between 89 and 96.
7. **The generated table.** `port/python/spimulator_py/opcode_table.py` got its three
   examples from the Python emitter in `tools/gen_opcodes.py`, which computes the
   expected values from the data files. After `python3 tools/gen_opcodes.py` only that
   file changed, and `python3 tools/gen_opcodes.py --check` passed.
8. **Where the work ran.** The project's image was being built by another process all
   night (`podman image exists spimulator` was false at every check, the last one after
   the final gate), and a second build must not run beside it. So the lint gate, the
   generator and the meson suite ran with the sandbox's own tools. This is the stated
   exception to "run a project's code in its own container".

## Gates

All in the sandbox, not in the project's container:

- `bash port/python/lint.sh` (ruff check with the `D` rules, ruff format check, ty, the
  annotation check, the doctests): exit 0 before every commit; "doctests: 1992 run, 0
  failed" at the end. It also passed with an empty environment and with nine different
  environment sizes.
- `python3 tools/gen_opcodes.py --check`: exit 0.
- `meson setup`, `meson compile` and `meson test --suite port-python` in a scratch build
  directory outside the repository: "Ok: 101, Fail: 0". The first run was "Ok: 100,
  Fail: 1": `port-python-lint` failed under meson's environment because an example
  written earlier that night for `spim_utils.initialize_run_stack` assumed a stack
  pointer aligned to 8, which holds only for some environment sizes. The example was
  corrected to the alignment the code gives (4) and the suite re-run.

**Unverified:** the same gates inside the project's image; `make check-format`,
`make image` and `make ci-local`; the meson suites other than `port-python`. The
formatters that ran (`ruff format`, `mdformat`) were the sandbox's versions.

## Found, not fixed

- `symbol_table.LabelUse` and `spim_utils._Breakpoint` each have a field named
  `instruction_module` that holds an `Instruction`, not a module. It reads like the
  residue of a rename; behaviour is unaffected.
- `instruction.format_an_instruction` does not return when the word at its address is
  the shared breakpoint instruction and `spim_utils`'s breakpoint list has no entry for
  that address: `spim_utils.delete_breakpoint` reports "No breakpoint to delete", the
  function calls itself on the same word, and Python ends it with `RecursionError`. It
  takes a direct call to `instruction.set_breakpoint` to get there;
  `spim_utils.add_breakpoint`, which the REPL uses, keeps the list in step. Whether the
  C engine does the same was not checked.
- The instruction compilers in `run.py` bind their fields by tuple unpacking with no
  annotation (`destination_register, source_register, target_register = (...)`), which
  the annotation check accepts and the shared standard's "annotate every binding" rule
  does not.
