# Teaching mode: anchor the narration in C, and teach the learner what to ignore

**Status:** proposed — needs go-ahead (open questions below)

**Priority:** 3

**Difficulty:** 4

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Next:** `tasks/explain-levels-redesign.md` (implements the design this task amends)

## BLUF

A review of the teaching mode (`-explain`) on 2026-12-19, against the learner the
maintainer described that day, found that the draft redesign fixes the levels' wording
and order but leaves two things out. The narration never connects an instruction to the
C the learner already knows, and nothing in it trains the learner to tell the line that
matters from the lines that can be skipped. This task is design only: decide the
proposals below, then amend `tasks/reference/teaching-mode-learner-model.md` and the
plan in `tasks/explain-levels-redesign.md`, so the redesign builds the amended design in
one pass over `src/explain.c`. Done means the open questions are answered, both
documents are amended, and the mock-ups below are replaced by the accepted ones in the
reference doc. No file under `src/` changes here.

## Context (read first)

1. **The learner** (the maintainer, William Emerison Six <billsix@gmail.com>,
   2026-12-19): a college sophomore who knows a little C and no assembly. The goal is to
   teach them to program in assembly at different levels of detail, to let them focus,
   and to bring them to the point where they know what to ignore even when shown too
   much information.
2. `tasks/reference/teaching-mode-learner-model.md`: the draft target design (knowledge
   states K0 to K5, narration levels 1 to 3, a separate encoding view). Not implemented.
3. `tasks/explain-levels-redesign.md`: the proposed task that implements that draft. Its
   four open questions are unanswered, and it has not started, so amending the design
   now costs no rework.
4. The code: `src/explain.c` (`explain_after` prints a step; `render_dispatch` and the
   `template_*` functions print "What it did", inputs and writes;
   `emit_category_preamble`; `say_try_finish`), the level flag in `src/spim.c`, the REPL
   command table `spim_commands[]` in `src/spim.c`.
5. What students are told: `pgu/docs/source/examplesap.rst` ("Reading -explain output"),
   `examples/TEACHING-ASSEMBLER-INTERNALS.md`, `examples/READING-ORDER.md`.
6. The demos' own structure, which the proposals reuse:
   `tasks/reference/mips-asm-teaching-style.md`. Each `.asm` demo heads a group of
   instructions with the C statement it implements (`# i++;`), and 86 of the 92 demos
   carry a SYMBOL TABLE comment block that maps each C variable to its stack slot
   (`i | -8($fp)`).
7. History read for this review: `tasks/archive/2026/05/23/teaching-mode.md`,
   `tasks/archive/2026/05/23/explain-mode-consistency-audit.md`,
   `tasks/archive/2026/07/07/explanation-levels-and-completion.md`,
   `tasks/archive/2026/07/07/explanation-level-4-decoding.md`,
   `tasks/archive/2026/07/07/post-execute-narration.md`,
   `tasks/archive/2026/11/11/explain-mode-correctness-bugs.md`,
   `tasks/archive/2026/12/10/explain-more-indirect-references.md`; and the open
   `tasks/engine-ports-teaching-mode.md`, `tasks/gui-and-cli-parity-investigation.md`
   and `tasks/timing-model.md`, which each consume the narration.

## What the review found

Measured on `examples/src/intro/print1through10/print1through10.asm` (the C is an
eight-line `while` loop) with
`tasks/adhoc/explain-teach-focus-and-c-anchor/measure-levels.sh`, in the project image.

01. **Volume.** Levels 1 to 4 print 1,292 / 4,607 / 6,752 / 8,715 lines, and 88 lines
    (the full listing and a legend) come before the first step. Level 2 is 28 lines for
    each instruction.
02. **Repetition.** The run is 165 steps over 32 distinct instructions: 13 of them run
    11 or 12 times, and each run is narrated in full. Level 2 prints 164 "Try it
    yourself" blocks, 163 category blocks, 141 textbook citations and 80 modifier
    glossaries. The draft redesign already shortens categories and modifiers after first
    use; it does not shorten a repeated instruction.
03. **Level 1 shows no values.** It prints the address, the encoding, the disassembly
    and the source line. The loop counter's value never appears, so the learner cannot
    watch `i` count. (The draft redesign's level 1 fixes this.)
04. **No level mentions C.** The source says `# i++;` and the symbol table says
    `-8($fp)` is `i`; the narration says
    `Wrote to memory: 0x7fffffac: 0x00000003 → 0x00000004`. The draft learner model says
    the learner "may know a high-level language (Java, Python, maybe C)" and never uses
    that knowledge.
05. **A pseudo-op's question is never answered.** `bgt $t0, 10, endOfLoop` is the C test
    `i <= 10`. It runs as `slti $at, $t0, 11` and `beq $at, $r0, endOfLoop`, and the
    narration's conclusion is `1 == 0 → false → branch was NOT taken`, which is about
    `$at`. Nothing says "0 > 10 is false, so the loop body runs".
06. **Nothing is marked as the point, and nothing as skippable.** Every section has the
    same weight. The first six steps of every trace are the startup code that builds
    `argc`/`argv`, narrated like the program's own lines; so are the prologue and
    epilogue, the second half of an expansion and every use of `$at`.
07. **Detail is fixed for the whole run.** The level is set on the command line. The
    REPL has no command to change it or to ask for more about the step just shown (a
    runtime toggle was deferred in the 2026-05-23 and 2026-07-07 tasks and never built),
    and nothing limits narration to a routine, a line range or a variable.
08. **Each level is a superset of the one below**, in the code and in the draft. More
    skill means more text. No stage takes the help away, so nothing exercises the skill
    the maintainer wants: reading an unfiltered display.
09. **The student documentation describes the format, not how to read it.** It lists
    what each level adds; it does not say which line to read first or what to skip.
10. **A disassembly defect outside the draft's list:** a zero-extended immediate prints
    as a negative number (`ori $t8, $r0, -12817` for `li $t8, 0xcdef`). The listing
    column is shared with the ports, so the fix is port-visible.

## Design principle: hide, mark, fade

The three goals need three different mechanisms, and the draft has only the first.

- **Hide** what the learner does not need yet (levels, filters). This serves focus
  today.
- **Mark** what matters inside what is shown: one outcome line per step in a fixed
  place, the rest under the same headings in the same order every time, and housekeeping
  labelled as housekeeping with its reason. A reader learns to skip by position and by
  label. This is the signalling principle from the multimedia-learning literature.
- **Fade** the help: finish on a view that shows everything, unmarked, as a debugger
  does. A learner who can read that has the skill; one who cannot goes back a stage.
  This is the fading of worked examples from the cognitive-load literature, which also
  reports that help suited to a novice slows a learner who no longer needs it (the
  expertise-reversal effect), so the help must be removable.

Grouping instructions under the C statement they implement (proposal B) is a
subgoal-labelled worked example, which studies of novice programmers found improves
their problem solving.

## Proposed changes to the target design

**A. State the learner as the maintainer did, and make C the anchor.** Every step
carries a C rendering of the instruction, with registers as variables: `t0 = t0 + 1;`,
`t0 = i;` (or `t0 = *(int *)(fp - 8);` when the slot has no name),
`if (at == 0) goto endOfLoop;`. A pseudo-op is rendered once for the line the student
wrote, with the answer in the student's terms: `if (t0 > 10) goto endOfLoop;` then "0 >
10 is false: the loop body runs".

**B. A lowest level that reads like the C program ("statement view").** Steps are
grouped under the full-line comment that heads them in the source, one line for each
instruction, with the values that changed. Mock-up, one pass of the loop with `i` = 3:

```
pass 4 of the loop at beginningOfLoop
while (i <= 10) {                                            line 87
    lw    $t0, -8($fp)         t0 = i;                       t0 = 3
    bgt   $t0, 10, endOfLoop   if (t0 > 10) goto endOfLoop;  3 > 10 is false: stay
print_int(i);                                                line 91
    lw    $a0, -8($fp)         a0 = i;                       a0 = 3
    li    $v0, 1               v0 = 1;                       v0 = 1
    syscall                    print_int(a0);                printed "3"
i++;                                                         line 101
    lw    $t0, -8($fp)         t0 = i;                       t0 = 3
    addiu $t0, $t0, 1          t0 = t0 + 1;                  t0: 3 -> 4
    sw    $t0, -8($fp)         i = t0;                       i: 3 -> 4
```

(The `print_string` group and the closing `b` are left out here.) A whole pass is about
17 lines; level 2 narrates the same pass in about 390. It needs two things the assembler
does not record today: the heading comment of each instruction (recorded at assembly
time, like the `expansion_*` fields on `mips_instruction`), and the variable names
(question 4).

**C. One outcome line per step, in a fixed place.** At the instruction level every step
starts with the line to read, and the rest follows under fixed labels. Mock-up for the
second half of the `bgt` above, first time through:

```
line 89   bgt $t0, 10, endOfLoop            (2 of 2: beq $at, $zero, endOfLoop)
  => not taken: t0 (0) > 10 is false, so the loop body runs next
     in C      if (at == 0) goto endOfLoop;
     read      $at = 1
     wrote     nothing
     next      line 92
     new here  $at: the assembler's scratch register. You never write to it.
```

**D. Say a thing once, then shorten it.** The second and later runs of an instruction
print the outcome line only, with the new values
(`line 104  addiu $t0, $t0, 1   => t0: 3 -> 4   (pass 4)`). The startup and exit code
print one line each ("startup: 6 instructions set up argc and argv, then call main")
unless asked for. This extends the draft's "taught in full once, shortened afterwards"
from terms to instructions and to housekeeping.

**E. Detail on demand in the REPL.** `explain N` changes the level in mid-session, and
`more` narrates the step just shown one level deeper (again for deeper still, ending at
the encoding view). The learner steps at a terse level and pulls detail for the one
instruction that puzzles them. `more` covers what the redesign's planned
`explain [ADDR]` was for, and adds the semantic levels. It is the command-line form of
the GUI button planned in
`tasks/archive/2026/07/07/explanation-levels-and-completion.md` ("GUI compatibility":
re-render one instruction at a higher level after the fact), and needs the same change:
a step's facts kept in a structure and rendered from it.

**F. Narrate only what the learner chose.** `-explain-only=LABEL[,LABEL]` narrates the
named routines and summarizes the rest in one line each; a REPL `watch $t0` or `watch i`
narrates only the steps that read or write it.

**G. A final, unassisted view.** A practice view prints what a debugger prints (the
instruction and every register after each step), first with the changed values marked,
then with nothing marked. The book chapter sets exercises on it ("which register holds
`i` here?"). This is the stage that shows whether the learner can ignore.

**H. Teach the reading strategy in the book.** "Reading -explain output" gains a short
method: for each step, ask what was written, where control goes next and which C
statement this is part of. It also gains a table of what to skip until which chapter
(the encoding, addresses, `$at`, the startup code).

**I. Fix the negative zero-extended immediate** in the disassembly (finding 10), in the
C engine and each port.

**Amended level ladder** (replacing the draft's levels 1 to 3, encoding view unchanged):

| Level | The learner reads | Adds |
| -- | -- | -- |
| 1 "C view" | their C program running | statement groups, the C rendering, changed values (B) |
| 2 "Instruction view" | one instruction at a time | the outcome line and fixed sections (C), a term explained at first use |
| 3 "Machine view" | the machine's rules | extension, traps, alignment, delay slots, HI/LO, citations |
| encoding (opt-in) | the bits | the field box and decode frames, as in the draft |
| practice (opt-in) | a debugger's display | nothing: marked, then unmarked (G) |

**Additions to the testing contract:** every step has exactly one outcome line; a
repeated instruction prints at most two lines; the level-1 narration of
`print1through10` stays under a fixed line budget; every C rendering in the golden files
is checked against the paired `.c` file's statement by the reviewer once, then pinned.

## Plan

1. Answer the open questions; record each decision here with its date.
2. Amend `tasks/reference/teaching-mode-learner-model.md`: the learner, the principle
   above, the ladder, the accepted mock-ups, the testing additions.
3. Amend the plan and open questions in `tasks/explain-levels-redesign.md` to match, and
   re-rate its difficulty.
4. Note the consequences in `tasks/engine-ports-teaching-mode.md` (more to port) and
   `tasks/gui-and-cli-parity-investigation.md` (the fixed sections are the facts a GUI
   shows).
5. Format gate, then stage.

## Open questions

1. Replace the draft's learner ("may know Java, Python, maybe C") with "a college
   sophomore who knows a little C and no assembly" (yes/no)? Recommendation: yes.
2. Put a C rendering on every step (proposal A) (yes/no)? Recommendation: yes; it is the
   only knowledge the learner brings.
3. Make the statement view (proposal B) the lowest level, with the group headings taken
   from the source's full-line comments (yes/no)? Recommendation: yes. A file without
   such comments falls back to one group per source line.
4. Read variable names from a demo's SYMBOL TABLE comment block, so the narration says
   `i` and not `-8($fp)` (yes/no)? Recommendation: yes, with the slot shown when a file
   has no table. The cost is that a comment block becomes input the tool parses, so
   `tools/check_asm_canonical.py` should then check its format.
5. Shorten repeated instructions and the startup and exit code (proposal D) (yes/no)?
   Recommendation: yes.
6. Add the REPL commands `explain N` and `more` (proposal E) in place of the redesign's
   `explain [ADDR]` (yes/no)? Recommendation: yes.
7. For the focus filters (proposal F): (a) design `-explain-only` now and leave `watch`
   to a later task, (b) design both now, or (c) neither? Recommendation: (a).
8. Add the unassisted practice view (proposal G) (yes/no)? Recommendation: yes; without
   it nothing tests the skill of ignoring.
9. Keep this as a design task that amends the redesign (as written), or fold it into
   `tasks/explain-levels-redesign.md` as one task: (a) separate, or (b) folded?
   Recommendation: (a), so the design can be settled before a difficulty-8 task starts.

Not proposed here, noted for a later decision: a prediction prompt in the REPL ("which
register changes?") before each step's outcome is shown.
