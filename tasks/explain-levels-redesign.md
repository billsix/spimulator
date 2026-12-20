# Redesign the teaching-mode levels around what the learner knows

**Status:** proposed — needs go-ahead (open questions below)

**Priority:** 4

**Difficulty:** 9

**Created:** 2026-11-05 (William Emerison Six <billsix@gmail.com>)

**Depends on:** `tasks/archive/2026/11/11/explain-mode-correctness-bugs.md` (the bugs,
fixed) and `tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md` (the design
decisions of 2026-12-20, made)

## BLUF

The maintainer felt the four `-explain` levels "weren't done all that well". An audit
(2026-11-05) found why: the levels grow by *amount of output*, not by *what the learner
knows*. A review on 2026-12-19 added that the narration never uses the C the learner
knows and never teaches what to ignore. This task rebuilds the teaching mode to the
target design in `tasks/reference/teaching-mode-learner-model.md`. Done means:

- `-explain=1` is the C view, `2` the instruction view, `3` the machine view, as that
  doc specifies, each step with a C rendering;
- repeated instructions and the startup and exit code are shortened;
- encoding (`-encoding`) and practice (`-practice`) are their own opt-in views;
- the REPL has `explain N` and `more`, and `-explain-only=LABEL` narrows the narration;
- every message passes the "no term above its level" check;
- the goldens and property checks of that doc's testing contract pass;
- the man page, usage text, `CLAUDE.md` and the pgu chapter describe it identically, and
  the chapter teaches the reading method and the skip table;
- that reference doc drops its "target design" status.

## Context (read first)

1. `tasks/reference/teaching-mode-learner-model.md`: the learner, the hide/mark/fade
   principle, knowledge states K0–K6, the views with mock-ups, the C rendering table,
   the wording principles, the testing contract. This task implements that doc.
2. hanoi's model docs, which it copies in approach: github.com/billsix/towersofhanoi
   `tasks/reference/learner-knowledge-states.md` and `ui-design-principles.md`.
3. The code:
   - `src/explain.c`: `explain_before`, which snapshots registers/HI/LO/PC and prints
     the full listing once; and `explain_after`, which prints the step header, the bit
     layout (L3) or decode steps (L4), the pseudo-op header, the category preamble,
     `render_dispatch` → `template_*`/`explain_syscall`, `say_try_finish`, and the PC
     line. Each template writes text as it computes it.
   - Flag parsing in `src/spim.c`: `-explain=N` / `-x=N` with N in 0..4; bare `-explain`
     means 3; `-noexplain`. The REPL command table is `spim_commands[]`.
   - Hooks in `src/run.c` `run_spim`.
   - Tab completion reads the Try-it suggestions through `explain_suggestion*()`.
   - The assembler's per-instruction record: the `expansion_*` fields on
     `mips_instruction`, set when a source line is expanded.
4. The demos' structure the C view reads: `tasks/reference/mips-asm-teaching-style.md`
   (block-level C-statement comments; the SYMBOL TABLE block, in 86 of the 92 demos).
5. Design history: `tasks/archive/2026/05/23/teaching-mode.md` (original);
   `tasks/archive/2026/07/07/explanation-levels-and-completion.md` (L1 was meant to say
   what the instruction did and what changed, but the code drifted to header-only; its
   "GUI compatibility" section plans the struct-and-render change step 02 makes);
   `tasks/archive/2026/07/07/explanation-level-4-decoding.md`;
   `tasks/archive/2026/05/23/explain-mode-consistency-audit.md` (measured line counts
   only).

## What the audit found about the levels (as of 2026-11-05, after the bug list)

**What each level printed** (`print1through10`, 165 steps; L1/L2/L3/L4 printed 1,316 /
4,731 / 6,876 / 8,839 lines then, and 1,292 / 4,607 / 6,752 / 8,715 on 2026-12-19;
`tools/measure_explain_levels.sh`):

- **L1:** only `Stepped at PC`, `memory[pc] = 0xENC → disasm`, `source line N`, and a
  pseudo-op line. It never says what the instruction did or what changed, which is the
  main thing a beginner needs.
- **L2:** adds category + COD citation, modifier glossary, "What it did", inputs,
  "Wrote:", a Try-it block, and the PC line.
- **L3:** L2 plus a hex/binary field box, placed *before* the meaning.
- **L4:** replaces the L3 box with 2–3 decode frames.

**Problems with the progression:**

- Bare `-explain` drops a beginner at L3 bit boxes.
- Categories and modifier glossaries print in full on every step (142 COD citations and
  105 modifier blocks in one run). The code comment says "first-time full, then short",
  which is stale.
- The run is 165 steps over 32 distinct instructions, and every repeat is narrated in
  full.
- The Try-it block is padded to 3 lines with generic
  `print_all_registers`/`step`/`continue`.
- Unchanged writes (`$v0: 0x4 → 0x4`) are flagged only for loads.
- Stack addresses also get a decimal form (2147483596).
- Wrap width varies between about 70 and over 100 columns.
- No line relates an instruction to C, and a pseudo-op's own question is not answered:
  for `bgt $t0, 10, endOfLoop` the narration ends at
  `1 == 0 → false → branch was NOT taken`, which is about `$at`.

**Knowledge used before it is taught:**

- **L1:** hex, PC, machine code, `$r0` (the legend promises ABI names; `$r0`, `$zero`
  and `$0` all appear), `lui 4097` in decimal where the address is 0x1001…, and `$at`.
  The 6 startup instructions before `main` and 4 after it (`__start` in `exceptions.s`)
  are never identified as startup code.
- **The legend** teaches `$rs/$rt/$rd/shamt` at L1, where they are never used.
- **L2** assumes sign/zero extension, overflow traps, effective address, alignment,
  HI/LO, "kernel", the COD textbook, and delay slots (`jal` is glossed "PC+8 with
  delayed branches").

**A disassembly defect** (found 2026-12-19): a zero-extended immediate prints as a
negative number (`ori $t8, $r0, -12817` for `li $t8, 0xcdef`).

## Plan

01. **Glossary first.** Add a term → introducing-level table (in the reference doc and
    as data the tests read). Inventory every term the templates use, assign each to a
    K-state, and write each term's one- or two-line "new here" explanation.

02. **Facts before text.** Change `explain_after` and the `template_*` functions to fill
    one structure for the step (the instruction, its source line and expansion, the C
    rendering, what was read and written, the outcome, the next line, the terms it
    uses), and render that structure in each view. `more`, the shortened repeat and a
    GUI all need the facts apart from the text. Keep the output byte-identical through
    this step (the existing golden is the check), so the views change in later steps
    only.

03. **What the assembler must record**, beside the `expansion_*` fields:

    - each instruction's group heading (the run of full-line comments above its group);
    - the routine each instruction belongs to (from its label to the next label that is
      `.globl` or a `jal` target);
    - the SYMBOL TABLE rows of each routine (`C variable`, `memory addr`), with
      `tools/check_asm_canonical.py` extended to check the block's format in every demo
      that has one.

04. **The C rendering**: one rendering per instruction and per pseudo-instruction, as
    the reference doc's table, with variable names from step 03. Decide where the
    templates live (a column in `include/opcodes.tsv` or `src/explain.c`); a tsv column
    goes through `make generate` and reaches the ports' tables.

05. **Split the views.**

    - `-explain=1..3` is narration depth; bare `-explain` means 1 (open question 2).
    - `-encoding` / `-encoding=decode` carry today's L3 box and L4 frames unchanged.
    - `-practice` / `-practice=unmarked`.
    - Map the old flags as in open question 1.

06. **Build L1, the C view**: statement groups, one line per source instruction, changed
    values, loop passes counted, no addresses or `$at`.

07. **Build L2, the instruction view**: the outcome line, then `in C`, `read`, `wrote`,
    `next`, `new here`, `try`; a term explained on first use only; Try-it only when one
    fits.

08. **Shorten what was already said**: a repeated instruction prints its outcome line;
    startup and exit code print one line each; exceptions and the exit status are
    narrated in plain words in every view.

09. **Move the K3–K5 material to L3 ("Machine")**: extension, traps, alignment, delay
    slots, HI/LO, frame notes, COD citations.

10. **Detail on demand and narrowing**: the REPL commands `explain N` and `more` (add
    both to `spim_commands[]` and the help text), and `-explain-only=LABEL[,LABEL]` with
    its one-line summary of a call into an unlisted routine.

11. **The practice view.**

12. **Apply the wording principles throughout**, and fix the disassembler's negative
    zero-extended immediates (the listing column is shared with the ports, so this part
    is port-visible at once).

13. **Tests**, per the reference doc's testing contract: the per-view, per-concept
    goldens under `env -i`; the property checks; the line budget for `print1through10`;
    replace the single 4,716-line L2 golden with the small ones.

14. **Docs:**

    - `Documentation/spimulator.1`, the usage text, `CLAUDE.md` (its teaching-mode
      bullet);
    - `pgu/docs/source/examplesap.rst` ("Reading -explain output": the views, the
      three-question reading method, the skip table, practice-view questions),
      `examples/TEACHING-ASSEMBLER-INTERNALS.md`, `examples/READING-ORDER.md`;
    - a `ChangeLog` entry, since the flags change.

    Then drop the reference doc's "target design" status.

15. **Ports:** the new flags and REPL commands are part of the surface every port
    mirrors; add them to each port, or make each port reject them the way C rejects an
    unknown flag, until `tasks/engine-ports-teaching-mode.md` ports the narration
    (`CLAUDE.md`: "A C behavior change must be followed in every port"; the port suites
    fail until each port matches). The disassembler fix in step 12 is ported here.

16. **Gates:** `meson test` (line editing enabled and disabled), a nested `make image`
    (including the sanitizer gate), and `BUILD_TREE_SITTER=1` if any `opcodes.tsv`
    column is touched.

Steps 02 to 04 change no output and can each be committed and gated alone. If the task
is split into step-tasks, split there: (a) 01–04, (b) 05–09, (c) 10–11, (d) 12–16.

## Settled (2026-12-20, by the decisions in `tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`)

- The learner model and the split of narration from encoding are adopted, as amended
  (this task's former question 1).
- The REPL command is `more`, with `explain N`, not `explain [ADDR]`, and it is built in
  this task (former question 4).

## Open questions

1. How should the old `-explain=3`/`-explain=4` behave once encoding is separate: (a)
   keep them as aliases for `-explain=3 -encoding` and `-explain=3 -encoding=decode`, or
   (b) make them an error that names the new flags? Recommendation: (a), so existing pgu
   chapters and scripts keep working. Under (a), `-explain=3` alone still prints the
   field box, and the machine view without it needs another spelling, which this
   question's answer must also give.
2. Should the default level for bare `-explain` change from 3 to 1 (yes/no)? This
   changes what existing users see. Recommendation: yes, because a beginner is the
   target.
