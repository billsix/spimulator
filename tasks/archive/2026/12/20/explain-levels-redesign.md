# Teaching mode: the `-explain` levels rebuilt for a reader who knows a little C

**Completed:** 2026-12-20, on branch `explain-teach-focus-and-c-anchor`.

**Source:** the 2026-11-05 audit of the levels; the 2026-12-19 review and its nine
decisions (`tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`).

The teaching mode was rebuilt to the design in
`tasks/reference/teaching-mode-learner-model.md`, which now describes the shipped
behaviour: read it for what each view prints and why. This record holds what was done,
the decisions, and what was left.

## Result

On `examples/src/intro/print1through10/print1through10.asm`
(`make shell-exec SCRIPT=tools/measure_explain_levels.sh`):

| Level | Lines before | Lines after |
| -- | -- | -- |
| 1 | 1,292 | 227 |
| 2 | 4,607 | 335 |
| 3 | 6,752 | 747 |
| 4 | 8,715 | 1,003 |

At level 2 the 165 steps became 22 full blocks, 122 one-line repeats and 2 summary lines
(startup and exit code); 9 blocks carry a `new here` section.

## What was built

- **Three narration views.** Level 1 prints one line per source line beside its C,
  grouped under the file's statement comments, with loop passes announced. Level 2 gives
  each instruction an `=>` outcome line and fixed sections (`in C`, `read`, `wrote`,
  `next`, `new here`, `try`). Level 3 adds a `machine` section. Levels 3 and 4 keep the
  field box and the decode frames.
- **Say a thing once.** A repeated instruction prints one line; the startup code, the
  exit code and a run of the exception handler print one summary line each; a term is
  explained on first use only.
- **Flags and commands.** `-encoding[=box|decode|off]`, `-explain-only=LABELS`,
  `-practice[=marked|unmarked]`; REPL `explain [N]` and `more`. Bare `-explain` is level
  1\.
- **Code.** `src/explain-source.c` reads statement comments, labels, routines and SYMBOL
  TABLE names from the source when a file loads. `src/explain-c.c` holds the
  mnemonic-to-C table and parses a source line into a statement. `src/explain-views.c`
  gathers a step's facts into one struct and renders every view from it (which is what
  `more` re-renders, and what a GUI would read). `src/explain.c` keeps the per-opcode
  machine prose, the field box and the decode frames; the listing, the legend, the step
  header and the category preamble it used to print are gone, and it writes `$zero`
  where it wrote `$r0`. `mips_instruction` gained `source_file` and
  `source_line_number`.
- **Tests.** `explain_views` (a golden per view for `tests/tt.explain_views.s`),
  `explain_flags`, and rewritten `explain`, `explain_branch_targets` and
  `explain_pseudo`; `tests/explain-glossary.tsv` is the term-to-level lint. The
  5,564-line `tests/tt.explain.expected` was deleted.
- **Docs.** The man page, the usage text, `CLAUDE.md`,
  `examples/TEACHING-ASSEMBLER-INTERNALS.md`, `examples/src/REFERENCE-encodings.md`, and
  the book's `pgu/docs/source/examplesap.rst` (new traces, and a "How to read it"
  passage with what to skip) and `gdbap.rst`.
- **Ports.** Python, Haskell and Rust print the new usage and help text and refuse the
  new flags and the `explain` and `more` commands, as they refuse `-explain`.

## Decisions

By the maintainer, William Emerison Six <billsix@gmail.com>, 2026-12-20:

- The old levels stay as aliases: `-explain=3` prints the field box and `-explain=4` the
  decode frames.
- Bare `-explain` is level 1.

Made during the work, without asking:

- **The machine view alone is `-explain=3 -encoding=off`.** With level 3 an alias that
  includes the box, the view needed a spelling; a flag value was cheaper than a fifth
  level.
- **`-encoding` below level 2 turns level 2 on**, since the box has to follow a block.
- **The source is scanned in its own pass**, not by the assembler. The plan had the
  assembler record each instruction's heading; a separate scan of the file's text kept
  the parser untouched and needed only a file index and a line number on each
  instruction.
- **A line's place among the instructions it became is counted from its neighbors** (the
  instructions before and after with the same file and line). The assembler's
  `expansion_*` record is not set for every expanded line: `bne $t0, '-', label` became
  two instructions with no record.
- **Only memory locations take a SYMBOL TABLE name.** A variable the table places in a
  register still shows as the register; naming it would hide the register the student
  has to learn to see.
- **A label gets its own line at level 1**, and a `doc-region-` marker or a SYMBOL TABLE
  block is never a heading.
- **Values:** decimal; an address (a value inside a segment in use) is "an address" at
  level 1 and hex from level 2; a value outside -32768..65535 that is not an address is
  shown in hex at every level; hex beside a decimal value only at level 3.
- **`wrote nothing` is printed**, where the design left empty sections out: for a branch
  it is information.
- **The ports answer `explain` and `more` with "The teaching mode is not supported by
  this port"**, so the commands exist in all four engines' help and tab completion.

## Not done

- **Plan step 12, the disassembler's signed zero-extended immediates.** The narration
  prints them correctly; the disassembler (listings, `step`'s echo) still prints
  `andi $t0, $t0, -256`. Fixing it changes output all three ports must match:
  `tasks/archive/2026/12/20/disassembler-zero-extended-immediates.md` (done later that
  day).
- **The old level-2 branches inside `src/explain.c`'s templates** are still there and
  unreached: `tasks/archive/2026/12/20/explain-remove-unreached-template-branches.md`
  (done later that day).
- **Golden files per concept.** One program covers a loop, a call, a store, a syscall
  and a two-instruction line at each view; exceptions and delay slots are covered by
  property checks, not goldens.
- **`tools/check_asm_canonical.py` does not check the SYMBOL TABLE format** the
  narration now parses.
- **The book chapter's exercises on the practice view** are not written; the appendix
  describes the view.
- **Porting the teaching mode** stays in `tasks/engine-ports-teaching-mode.md`.

## Verification

- `meson test`: the `regression` suite (61 cases) and the three port suites (306 cases)
  pass on the final tree; the image build (`make ci-local`) adds the sanitizer and
  software-ALU runs.
- The C renderings at level 1 were read against the paired `.c` files for
  `print1through10` and `fibonacci`.
