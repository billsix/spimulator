# Python port: docstrings and doctests everywhere feasible

**Status:** in progress (overnight batch, authorized to commit unsigned on the branch
`port-docstrings-and-doctests`; William Emerison Six <billsix@gmail.com>, 2026-12-19)

**Priority:** 4

**Difficulty:** 5

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Next:** `tasks/port-rust-docstrings-and-doctests.md`, then
`tasks/port-haskell-docstrings-and-doctests.md`.

## BLUF

Give every module, class and function of the Python engine port (`port/python/`) a
Google-style docstring, and a doctest wherever one is feasible, as the shared Python
standard asks. Done = the annotation, ruff, ty and doctest steps of
`port/python/lint.sh` pass, every `def` has a docstring, each function without a doctest
has a reason from the list below, and the `port-python` meson suite still passes (the
port's behaviour is unchanged).

## The request (2026-12-19, the maintainer's words)

> spimulator - Make a task for the Python port, to add in docstrings and doctests
> everywhere feasible, per our python standard convention. As a follow-up task, do the
> equivalent for Rust, with their equivalent for docstrings, per our rust standard. As a
> follow-up task, do the same thing for Haskell, look up online how to do the equivalent
> of doctests.m, as a last step for this, update runClaude/runCrush language standards
> for haskell to use whatever package and style for doctests for haskell.

## Context

- Read first: `port/README.md`, `tasks/reference/engine-ports-design.md`, and from
  github.com/billsix/runClaudeInContainer the reference docs
  `tasks/reference/python-coding-standard.md` (the docstring standard, annotate every
  binding) and `tasks/reference/doctests-by-default.md` (when a test is a doctest, and
  the traps: raw docstrings for backslashes, repr-stable output, annotated bindings
  inside the example).
- The port: `port/python/spimulator_py/`, 25 modules, about 12,400 lines. Today 6
  modules hold doctests (38 `>>>` lines, 27 of them in `machine.py`).
- The doctests already run in the gate: `port/python/run_doctests.py` imports every
  module of the package and runs `doctest.testmod`; `port/python/lint.sh` calls it, and
  the meson test `port-python-lint` runs `lint.sh`.
- **`opcode_table.py` is generated** by `tools/gen_opcodes.py` from
  `include/opcodes.tsv` (`make generate`). Its docstrings change in the generator's
  Python emitter, never by hand.
- The port must stay byte-for-byte equal to the C engine in behaviour; this task adds
  documentation and examples and changes no behaviour. `meson test --suite port-python`
  is the check.
- `tools/check_local_annotations.py` checks the annotate-every-binding rule on the
  package; whether it reads doctest lines is to be found out.

## What "feasible" means here

A function gets a doctest unless one of these holds, and then its docstring still says
what it does:

- it needs a whole machine state that takes more than a few lines to build (a short one
  built with the module's own constructor is fine);
- it reads the terminal, a file or the clock, or exits the process;
- its result is a long table or a float whose text can differ by platform;
- it is a trivial accessor whose example would repeat its one line.

## Plan

1. Inventory: list every module, class and function with whether it has a docstring and
   a doctest (a script under `tasks/adhoc/port-docstrings-and-doctests/`).
2. Leaf modules first (`cformat`, `opcodes`, `registers`, `memory_layout`, `inst`,
   `display`, `spim_utils`, `symbol_table`, `scanner`), then `memory`, `data`,
   `pseudo_op`, `instruction`, `parser`, `machine`, `run`, `syscall`, `console`, `spim`.
3. The generated `opcode_table.py`: module docstring and the docstrings of what it
   defines, through `tools/gen_opcodes.py`; regenerate and confirm the other emitters'
   output is unchanged.
4. Run `port/python/lint.sh` and `meson test --suite port-python`; re-run the inventory
   and record the counts and the functions left without a doctest, by reason.
5. Docs: `port/README.md` and `tasks/reference/engine-ports-design.md` where they
   describe the port's tests.

## Open questions

Answered by the agent on 2026-12-19, under the maintainer's instruction for this batch
to use discretion and log the decisions here (William Emerison Six <billsix@gmail.com>
was away).

1. Should a missing docstring fail the gate from now on? **Decision: yes.** Ruff's `D`
   rules with the Google convention go on in `port/python/pyproject.toml`, so
   `port/python/lint.sh` fails on a module, class or function with no docstring. A sweep
   with no gate behind it decays with the next function added. The generated
   `opcode_table.py` is held to the same rules through its generator.
2. Should doctest lines be held to "annotate every binding" by a checker, or by review
   only? **Decision: by the checker if `tools/check_local_annotations.py` already reads
   doctest lines, otherwise by review in this task.** That tool is a vendored copy of a
   shared one, so teaching it doctests is a change to make in
   github.com/billsix/runClaudeInContainer, not here; if it is needed, the done-record
   says so.
3. May a plain test under `port/` that a new doctest duplicates be deleted? **Decision:
   no.** The port's tests are comparisons with the C engine, not unit tests of one
   function, and the float-format checks run against glibc. A doctest documents; those
   stay.
