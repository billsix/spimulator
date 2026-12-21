# Port the teaching mode (`-explain`) to the Python, Haskell and Rust engines

**Status:** in progress (go-ahead 2026-12-20; started 2026-12-21 on branch
`engine-ports-teaching-mode`, after an earlier attempt's uncommitted partial work was
discarded)

**Depends on:** the C teaching mode's correctness fixes and redesign, both done:
`tasks/archive/2026/11/11/explain-mode-correctness-bugs.md` and
`tasks/archive/2026/12/20/explain-levels-redesign.md` (2026-12-20).

**Priority:** 8

**Difficulty:** 7

**Created:** 2026-11-10 (William Emerison Six <billsix@gmail.com>)

**Follows:** `tasks/archive/2026/11/10/engine-ports.md`

## BLUF

The three ports (`port/python/`, `port/haskell/`, `port/rust/`) implement everything the
C engine does except the teaching mode: given `-explain`, `-encoding`, `-practice` or
`-explain-only`, each says the teaching mode is not supported and exits 2, and the REPL
commands `explain`, `more` and `watch` say the same. The C teaching mode was rebuilt on
2026-12-20 and its output is now stable enough to port. Done means each port produces
narration byte-identical to C in every view (levels 1 to 4, both encoding views, both
practice views, `-explain-only`, `explain N`, `more` and `watch`), the six teaching-mode
cases leave `port_skipped_tests` in `port/meson.build`, and `make ci-local` passes.

## Context

Read first:

- `tasks/reference/teaching-mode-learner-model.md`: what each view prints and why (the
  specification; the goldens are its examples).
- `tasks/archive/2026/12/20/explain-levels-redesign.md`: what was built in C and the
  decisions made on the way.
- `port/README.md` and `tasks/reference/engine-ports-design.md`: the ports' rules (C is
  the standard; same stdout, stderr and exit status) and how a port is tested.

The C implementation, by file (line counts on 2026-12-20):

| File | Lines | What a port mirrors |
| -- | -- | -- |
| `src/explain-source.c` | about 460 | The scan of each loaded file's text: statement-comment headings, labels, routines (`.globl` names and `jal` targets), SYMBOL TABLE rows; one record per source line. Called from the loader (`src/spim-utils.c`: `read_assembly_file`, the embedded and the `-exception_file` handler, with the startup flag). |
| `src/explain-c.c` | about 950 | `forms`, the mnemonic-to-C table (hand-written, not generated from `include/opcodes.tsv`); `explain_parse_statement` (a source line to mnemonic and operands); `explain_render_c`, `explain_render_memory`, `explain_branch_condition`. |
| `src/explain-views.c` | about 2,000 | `gather` (a step's facts: source statement, real statement rebuilt from the instruction's fields, reads, writes, memory, outcome), the C, instruction and machine views, the practice view, the glossary, `more`, and the session state: terms explained, a run count per instruction address, loop passes, the run of skipped steps. |
| `src/explain.c` | about 2,300 | `explain_before` (the snapshot, including the old value of the memory a store replaces), the per-opcode machine prose (`render_dispatch` and the `template_*` functions), the field box and the decode frames, category and modifier descriptions, pseudo-instruction descriptions, the tab-completion suggestions. |

Other places the C engine changed for it, which each port has in its own form:

- `mips_instruction` carries `source_file` (an index into the scanned files) and
  `source_line_number` (set in `store_instruction` from the line the emitter is on).
- `src/run.c` calls `explain_before` and `explain_after` around each instruction, saves
  and restores the snapshot around a delay slot, and calls `explain_program_exit` from
  the exit system call.
- `src/spim.c` parses the flags and has the `explain` and `more` commands. Each port
  already parses the flags and commands (to refuse them) and prints the C usage and help
  text, so the port work starts behind those refusals.

Facts a porter will trip on:

- **The narration goes to stderr through `message_out`**, interleaved with the engine's
  own messages (`Exception occurred at ...`); the order must match C.
- **Stack addresses appear in levels 2 and up and in the practice view**, and depend on
  the environment's size and the program path, so every comparison runs under `env -i`
  with the same path (see the `explain_views` case in `tests/run-test.sh`).
- **An instruction's place in its source line is counted from its neighbors in memory**
  (same file and line), not from the assembler's `expansion_*` record, which is not set
  for every expanded line.
- **"An address"** is a value inside a segment in use (`text_top`, `data_top`,
  `stack_bottom`, the kernel's), so a port needs those bounds as C has them at that
  moment.
- **Text is wrapped at 80 columns by `say_wrapped`**, counting bytes, not characters:
  the machine prose holds multi-byte characters (an em dash), and a port must wrap the
  same way.
- **The machine prose is captured** from the templates' output and its `What it did:`
  heading dropped; a port can produce the sentences directly, as long as the text is the
  same.

## Decisions

- **The mnemonic-to-C table is written in each port by hand**, not generated from
  `include/opcodes.tsv` (William Emerison Six <billsix@gmail.com>, 2026-12-20): it is
  keyed by mnemonic and operand count and includes pseudo-instructions, which that file
  does not list. The harness catches a copy that differs.
- **All three engines get the teaching mode** (William Emerison Six <billsix@gmail.com>,
  2026-12-20).
- **One task, steps inside it** (the agent, 2026-12-20): the work is the same four files
  three times, so it is ordered by port, with the Python port first as the reference
  translation the other two follow.
- **Byte-identical narration is the bar** (`port/README.md`); the float-digits exemption
  does not arise, since the narration prints no floats.

## Plan

1. **Cases first.** Add narration cases to `port/harness/corpus.txt` (small programs
   only: `tests/tt.explain_views.s`, `tests/tt.explain_pseudo.s`,
   `tests/tt.explain_branches.s` in both branch modes, `tests/tt.explain_parity.s`, and
   `tests/tt.explain.s` at each level), each under `env -i`, and a REPL session using
   `explain` and `more` to `port/harness/repl_corpus/`. They fail for every port until
   it is done.
2. **Python** (`port/python/spimulator_py/`): new modules mirroring the four C files,
   one to one, so the sources can be read side by side; hooks in the run loop, the
   loader, the instruction store, the flag parser and the REPL. Follow the shared Python
   standard (annotated bindings, doctests). Gate: the `python-*` suite with the six
   cases unskipped for Python.
3. **Haskell** (`port/haskell/src/`): the same modules; the session state is the only
   new mutable state (an `IORef` record). Gate: `haskell-*`, plus `haskell-annotations`
   and `haskell-examples`.
4. **Rust** (`port/rust/src/`): the same modules; the session state lives on the
   machine. Gate: `rust-*`, clippy and `cargo fmt`.
5. **Unskip for all** (`port_skipped_tests` in `port/meson.build` becomes empty of the
   teaching-mode cases), remove the refusal messages and their mentions
   (`port/README.md`, each port's README and module header, the man page's two
   sentences, `tasks/reference/engine-ports-design.md`), and update `CLAUDE.md`'s
   `port/` paragraph.
6. `make ci-local`.

## Progress

- **Step 1 done (2026-12-21).** `port/meson.build` now gives each port its own skip
  list (the third element of its `ports` entry; `teaching_tests` names the six cases),
  so a port is unskipped when it is done. `port/harness/corpus.txt` has 28
  `explain_*` cases (`tests/tt.explain.s` at each level, encoding and practice view;
  `tests/tt.explain_views.s` at each level and with `-explain-only`; the parity,
  branch (both modes) and pseudo programs; the built-in handler; the three usage
  errors). `port/harness/repl_corpus/explain.in` and `explain_watch.in` drive
  `explain`, `more` and `watch`. `compare_engines.py` already runs every case with an
  empty environment, so no `env -i` was needed. These cases fail for each port until
  it is done, so the port suites are red on the branch until step 5.
- **Steps 2 to 4** were given to one agent per port, in parallel, each touching only
  its own port's files (the agent, 2026-12-21: the three ports share no source, and
  porting 5,700 lines three times in one context does not fit).
- **Python done (2026-12-21, `a9fc3030`).** `port/python/spimulator_py/explain_source.py`,
  `explain_c.py`, `explain.py` and `explain_views.py` mirror the C files. Text C
  writes as UTF-8 goes through `utf8()` into the port's one-character-per-byte strings,
  so widths and the 80-column wrap count bytes; C's pointer comparisons of routine
  names are a `str` subclass compared with `is`; C's `snprintf` cuts are `fit(text,
  size)` at C's buffer sizes. Gates: `port-python` 107 tests pass with the teaching
  cases unskipped (compare 66 cases, REPL 29 sessions), `lint.sh` clean (2074
  doctests).
- **Rust done (2026-12-21, `37e392a0`).** `port/rust/src/explain_source.rs`,
  `explain_c.rs`, `explain.rs` and `explain_views.rs`; the session is
  `Machine::explain`. C's pointer comparisons of routine names are one shared
  `Rc<[u8]>` per name compared with `Rc::ptr_eq`; categories and the `u`/`i` modifiers
  compare by content (clang merges C's identical literals, so content is what C
  compares in effect). Gates: `port-rust` 107 tests pass with the teaching cases
  unskipped; `cargo fmt --check` and clippy clean; 98 unit and 272 doc tests.
- **C quirks the Rust porter noted, not fixed (none shows in a test):** `count_run` in
  `src/explain-views.c` marks an empty slot with address 0, so address 0 is never
  counted (no instruction is there); a null from `explain_statement_target` is printed
  with `%s` (glibc prints `(null)`; the ports copy that); `preamble_shown` is indexed by
  depth 1 to 3 in an array of 4.
