# Reviewed the teaching mode against the learner; amended its target design

**Created:** 2026-12-19 (William Emerison Six <billsix@gmail.com>)

**Completed:** 2026-12-20

## Summary

The maintainer asked for a review of the teaching mode (`-explain`, four levels) for one
learner: a college sophomore who knows a little C and no assembly, who should be able to
focus and should end up knowing what to ignore even when shown too much. The review read
the target design (`tasks/reference/teaching-mode-learner-model.md`), the proposed
redesign (`tasks/archive/2026/12/20/explain-levels-redesign.md`), the archived
teaching-mode tasks, the student documentation and `src/explain.c`, and ran a demo at
every level. It found that the draft design fixed the levels' wording and order but
never used the learner's C and never taught what to ignore. Nine proposals followed; the
maintainer accepted all nine, and the target design and the redesign's plan were
amended. This was design work: no file under `src/` changed.

## What the review found

Measured on `examples/src/intro/print1through10/print1through10.asm` (the C is an
eight-line `while` loop) with `tools/measure_explain_levels.sh`, in the project image.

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

## What was proposed, and where it now lives

All of it is specified in `tasks/reference/teaching-mode-learner-model.md` and built by
`tasks/archive/2026/12/20/explain-levels-redesign.md`.

- **Hide, mark, fade:** three mechanisms for the three goals (levels and filters; one
  outcome line in a fixed place with housekeeping labelled; a last view with no help).
- **A.** A C rendering on every step (`t0 = i;`, `if (t0 > 10) goto endOfLoop;`).
- **B.** A lowest level, the C view, grouped under the source's C-statement comments:
  about 17 lines for a loop pass that level 2 narrated in about 390.
- **C.** One outcome line per step, then fixed sections.
- **D.** Repeated instructions and the startup and exit code shortened to one line.
- **E.** REPL commands `explain N` and `more`.
- **F.** `-explain-only=LABEL`; a REPL `watch` left for later.
- **G.** A practice view: a debugger's display, marked, then unmarked.
- **H.** A reading method and a skip table for the book chapter.
- **I.** The disassembler's negative zero-extended immediates fixed.

## Decisions

The maintainer (William Emerison Six <billsix@gmail.com>, 2026-12-20) accepted the
recommendation on each of the nine questions:

1. **The learner** is "a college sophomore who knows a little C and no assembly",
   replacing the draft's "may know Java, Python, maybe C".
2. **Every step carries a C rendering** (proposal A).
3. **The statement view is the lowest level** (proposal B), its group headings taken
   from the source's full-line comments; a file without them gets one group per source
   line.
4. **Variable names come from a demo's SYMBOL TABLE comment block**, with the slot shown
   when a file has no table. The block becomes input the tool parses, so
   `tools/check_asm_canonical.py` is to check its format.
5. **Repeated instructions and the startup and exit code are shortened** (proposal D).
6. **The REPL gains `explain N` and `more`** (proposal E), in place of the redesign's
   planned `explain [ADDR]`.
7. **`-explain-only` is designed now; the REPL `watch` is left to a later task**
   (proposal F, option (a)).
8. **The unassisted practice view is added** (proposal G).
9. **This stays a separate design task** ahead of
   `tasks/archive/2026/12/20/explain-levels-redesign.md` (option (a)).

Not proposed here, noted for a later decision: a prediction prompt in the REPL ("which
register changes?") before each step's outcome is shown.

## What changed

- `tasks/reference/teaching-mode-learner-model.md`: rewritten to the accepted design
  (the learner, the principle, knowledge states K0–K6, the five views with mock-ups, the
  C rendering table, the shortening rules, the REPL commands and filter, the skip table,
  the extended testing contract).
- `tasks/archive/2026/12/20/explain-levels-redesign.md`: its BLUF and plan rebuilt for
  that design (16 steps, with a suggested split into four step-tasks), difficulty raised
  from 8 to 9, its former questions 1 and 4 recorded as settled. Its questions on the
  old `-explain=3`/`4` flags and on the default level are still the maintainer's to
  answer.
- `tasks/engine-ports-teaching-mode.md`: what the amended design adds to each port; its
  stale line count for `src/explain.c` corrected.
- `tasks/archive/2026/12/22/gui-and-cli-parity-investigation.md`: the step-facts
  structure a GUI can read.
- `tools/measure_explain_levels.sh`: the review's measurement script, promoted from
  `tasks/adhoc/` because the redesign's line budgets are set from it. It is a report; no
  gate runs it.

Taken by the agent during the work (logged for review):

- **Flag names** `-practice`, `-practice=unmarked` and `-explain-only=LABEL` were chosen
  in the reference doc; the proposals had not named the practice flag.
- **A routine's extent** for `-explain-only` was defined as "from its label to the next
  label that is `.globl` or a `jal` target", so loop labels stay inside their routine.
- **K1 was rewritten around C** (a statement becomes a few instructions; a variable
  lives in memory and is copied through a register), the PC and hex moved to K2, and a
  state K6 (reading an unfiltered display) was added for the practice view.
- **The views were tied to the demos' comment layers**
  (`tasks/archive/2026/05/23/PLAN-asm-comments.md`): the C view reads like the
  block-level C-statement comments and the SYMBOL TABLE, the instruction view like the
  per-instruction comments.

## Verification

The lean image was built nested (`make image MINIMAL_IMAGE=1`, every suite and the
sanitizer gate passing at build time), and the measurements were taken in it with
`make shell-exec`. `entrypoint/format.sh` was clean before each commit, and
`tools/measure_explain_levels.sh` passed shellcheck and `shfmt -d` (the sandbox's
copies; the lean image has neither).
