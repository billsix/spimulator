# Teaching mode (`-explain`) — the learner model and design principles

**Status:** target design; the code does not follow it yet. Drafted 2026-11-05, amended
2026-12-20 with the maintainer's decisions on the 2026-12-19 review
(`tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`).
`tasks/explain-levels-redesign.md` brings the code into line. Once that is done, this
doc describes the shipped behaviour and this "Status" paragraph goes.

Modelled on hanoi's two UX reference docs (github.com/billsix/towersofhanoi
`tasks/reference/learner-knowledge-states.md` and `ui-design-principles.md`): describe
what the learner **knows**, not what screens exist; teach one thing at a time; never use
a word before it is taught.

## Who the learner is

A college sophomore who knows a little C and no assembly (the maintainer, William
Emerison Six <billsix@gmail.com>, 2026-12-19). They can read a `while` loop, an `if`, a
function call and an `int` variable; pointers are shaky. They don't know how a machine
runs a program. They learn from this project's paired C and assembly demos
(`examples/READING-ORDER.md`) or the MIPS port of *Programming from the Ground Up*
(`pgu/`), running `spimulator -explain FILE.asm` and reading the narration beside the
`.c` and `.asm` files.

The teaching mode has three goals for this learner:

1. teach them to program in assembly, at a level of detail they choose;
2. let them focus on one thing at a time;
3. bring them to the point where they know what to ignore, even when a tool shows them
   too much.

## Why model the learner, not the output

The audit on 2026-11-05 found that the four levels had been designed as *amounts of
output* (L1 a header, L2 more sections, L3 a bit box, L4 decode frames). Each level
therefore used terms it never taught, and the jump between levels mixed two unrelated
subjects: what an instruction *means*, and how it is *encoded*. Starting from what the
learner knows gives a test each message must pass: **no message at level N uses a term
first taught above level N.**

The review on 2026-12-19 added what the learner already brings (C) and the third goal.
On `examples/src/intro/print1through10/print1through10.asm`, levels 1 to 4 printed 1,292
/ 4,607 / 6,752 / 8,715 lines for 165 steps over 32 distinct instructions; no line
related an instruction to C, every repeat was narrated in full, and nothing told the
line that matters from the lines that can be skipped (`tools/measure_explain_levels.sh`
prints these numbers).

## Design principle: hide, mark, fade

The three goals need three mechanisms.

- **Hide** what the learner does not need yet: the levels, the `-explain-only` filter,
  the one-line summaries. This serves focus today.
- **Mark** what matters inside what is shown: one outcome line per step in a fixed
  place, the rest under the same labels in the same order every time, and housekeeping
  labelled as housekeeping with its reason. A reader learns to skip by position and by
  label (the signalling principle from the multimedia-learning literature).
- **Fade** the help: the last stage is a view that shows everything, unmarked, as a
  debugger does. A learner who can read that has the skill; one who cannot goes back a
  stage. Help suited to a novice slows a learner who no longer needs it (the
  expertise-reversal effect in the cognitive-load literature), so every piece of help
  must be removable.

Grouping instructions under the C statement they implement is a subgoal-labelled worked
example, which studies of novice programmers found improves their problem solving.

## Knowledge states

| State | The learner knows | Introduced by |
| -- | -- | -- |
| **K0** | A little C: variables, `if`, `while`, function calls. Nothing about the machine. | — |
| **K1** | One C statement becomes a few instructions that run in order. A register is a variable the machine provides. A C variable lives in memory; an instruction copies it into a register to work on it and copies the result back. | L1 |
| **K2** | The PC says which instruction runs next. Addresses are written in hex. Register roles: `$zero` is always 0; `$v0`/`$a0` carry syscall codes and arguments; `$at` belongs to the assembler; `$ra` holds the return address. A pseudo-instruction is shorthand the assembler expands into real ones. Labels are addresses. A startup stub runs before `main` and after it returns. | L2 (each on first use) |
| **K3** | Base + offset addressing; alignment; word/half/byte sizes; sign vs zero extension; stack frames; HI/LO; overflow traps; branch-and-link. | L2 (effective address) and L3 |
| **K4** | Instruction formats R/I/J, their fields, and the opcode/funct tables. | the encoding view |
| **K5** | Branch delay slots; exceptions and the kernel; coprocessor 0 (`-bare`). | L3 + the encoding view |
| **K6** | How to read a display nobody has filtered: find the instruction, the one value it changed and where control goes, and pass over the rest. | the practice view |

## The views

**Narration depth** (`-explain=1..3`; bare `-explain` means 1) answers "what happened
and why". **The encoding view** (`-encoding`, `-encoding=decode`) answers "how are these
bits laid out". **The practice view** (`-practice`, `-practice=unmarked`) takes the help
away. Encoding and practice are opt-in.

| View | The learner reads | Moves the learner | Shows |
| -- | -- | -- | -- |
| **L1 "C view"** | their C program running | K0 → K1 | Statement groups; for each instruction the source text, its C rendering and the values that changed. |
| **L2 "Instruction view"** | one instruction at a time | K1 → K2, the start of K3 | The outcome line, then fixed sections: the C rendering, what was read, what was written, what runs next, and a term explained the first time it appears. |
| **L3 "Machine view"** | the machine's rules | K3 → K5 | Everything in L2, plus extension, trap, alignment and delay-slot details, HI/LO, stack-frame notes and textbook (COD) citations. |
| **Encoding** (opt-in) | the bits | K4 | The field box (`-encoding`) or the decode frames (`-encoding=decode`). |
| **Practice** (opt-in) | a debugger's display | K6 | The instruction and every register after each step: changed values marked (`-practice`), then nothing marked (`-practice=unmarked`). |

L2 and L3 are supersets of the level below. L1 is a different layout of the same facts,
not a subset: it is the only view grouped by statement.

The views follow the demos' comment layers
(`tasks/archive/2026/05/23/PLAN-asm-comments.md`,
`tasks/reference/mips-asm-teaching-style.md`): L1 reads like the block-level C-statement
comments and the SYMBOL TABLE, L2 like the per-instruction comments.

### The C rendering

Every step carries the instruction written as C, because C is the knowledge the learner
brings. Registers are variables named without the `$` (`t0`); `$zero` is written `0`.

| Instruction | C rendering |
| -- | -- |
| `addu $t2, $t0, $t1` | `t2 = t0 + t1;` |
| `addiu $t0, $t0, 1` | `t0 = t0 + 1;` |
| `sll $t4, $t2, 2` | `t4 = t2 << 2;` |
| `slt $t3, $t0, $t1` | `t3 = (t0 < t1);` |
| `lw $t0, -8($fp)` | `t0 = i;` with a name, else `t0 = *(int *)(fp - 8);` |
| `sw $t0, -8($fp)` | `i = t0;` with a name, else `*(int *)(fp - 8) = t0;` |
| `lb` / `lbu` | the same with `signed char` / `unsigned char` |
| `beq $at, $zero, done` | `if (at == 0) goto done;` |
| `j loop` | `goto loop;` |
| `jal square` | `square();` |
| `jr $ra` | `return;` |
| `syscall` with `$v0` = 1 | `print_int(a0);` (the names in `examples/src/io.h` and `os.h`) |
| `li $t0, 5` | `t0 = 5;` |
| `la $a0, nl` | `a0 = nl;` (the address of `nl`) |
| `move $a0, $v0` | `a0 = v0;` |
| `bgt $t0, 10, endOfLoop` | `if (t0 > 10) goto endOfLoop;` |

- **A pseudo-instruction is rendered once, for the line the student wrote**, and its
  outcome is stated in the student's terms: `if (t0 > 10) goto endOfLoop;` then "3 > 10
  is false: stay in the loop". At L2 the real instructions it became are listed under
  it; their own renderings (`at = (t0 < 11);`) appear there.
- **Where C has no honest equivalent** (an overflow trap, HI/LO, a delay slot,
  `lwl`/`lwr`), the rendering is the nearest C and L3 says where the machine differs. A
  rendering never claims more than the instruction did.
- **Variable names come from the demo's SYMBOL TABLE comment block**
  (`tasks/reference/mips-asm-teaching-style.md`, "The SYMBOL TABLE"): inside the routine
  the table names, an operand that matches a row's `memory addr` column (`-8($fp)`, a
  `.data` label) is written with the row's `C variable` name. Parenthesized bookkeeping
  rows (`(saved $fp)`) keep their text. A file without a table, or an operand without a
  row, shows the slot (`*(int *)(fp - 8)`). The table is therefore input the simulator
  parses, and `tools/check_asm_canonical.py` must check its format.

### L1, the C view

Steps are grouped under the full-line comment that heads them in the source (in the
demos, the C statement they implement). One line for each instruction the student wrote:
the source text, the C rendering, the values that changed in decimal.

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

- **A group's heading** is the run of full-line comments directly above its first
  instruction; the group ends at the next such run. A file without them gets one group
  per source line. The assembler records each instruction's heading when it assembles
  the file, as it records the `expansion_*` fields on `mips_instruction`.
- **A backward branch to a label starts a new pass**, announced with its count.
- **No addresses, encodings or hex** at this level, and no `$at`: a pseudo-instruction
  is one line.

### L2, the instruction view

Every step starts with the outcome line. The sections under it have fixed labels in a
fixed order, and a section with nothing to say is left out.

```
line 89   bgt $t0, 10, endOfLoop            (2 of 2: beq $at, $zero, endOfLoop)
  => not taken: t0 (0) > 10 is false, so the loop body runs next
     in C      if (at == 0) goto endOfLoop;
     read      $at = 1
     wrote     nothing
     next      line 92
     new here  $at: the assembler's scratch register. You never write to it.
```

- **`=>`** the outcome, in the student's terms. This is the line to read.
- **`in C`** the rendering of the real instruction.
- **`read`** / **`wrote`** registers and memory, decimal with hex beside it for values
  and hex for addresses; a load or store shows the effective-address sum.
- **`next`** the source line that runs next (and the PC once K2's PC has been taught).
- **`new here`** a term, register role, category or mnemonic letter explained in one or
  two lines the first time it appears in the session, and never again.
- **`try`** a REPL command to try, only when one fits the step.

### Say a thing once, then shorten it

- **A repeated instruction** prints its outcome line only, with the new values:
  `line 104  addiu $t0, $t0, 1   => t0: 3 -> 4   (pass 4)`. The full block is one `more`
  away (below).
- **Startup and exit code** (`__start` in `src/exceptions.s`) print one line each:
  "startup: 6 instructions set up argc and argv, then call main", and the exit status in
  plain words. `-explain-only=__start` narrates them in full.
- **Housekeeping is labelled with its reason**, not hidden: a prologue or epilogue group
  keeps its heading from the source ("prologue: build an 8-byte frame"), and the second
  real instruction of an expansion says which source line it belongs to.

### Detail on demand, and narrowing

- **`explain N`** (REPL) changes the level in mid-session.
- **`more`** (REPL) narrates the step just shown one view deeper: L1 → L2 → L3 → the
  field box → the decode frames. The learner steps at a terse level and pulls detail for
  the one instruction that puzzles them. It needs a step's facts kept in a structure and
  rendered from it, which is also what a GUI needs
  (`tasks/gui-and-cli-parity-investigation.md`).
- **`-explain-only=LABEL[,LABEL]`** narrates only the named routines and prints one line
  for each call into any other ("print_int ran 37 instructions and returned"). A routine
  runs from its label to the next label that is `.globl` or the target of a `jal`.
- A REPL `watch $t0` / `watch i`, narrating only the steps that read or write it, is not
  designed yet (left to a later task, 2026-12-20).

### The practice view

`-practice` prints, after each step, what a debugger prints: the source line, the real
instruction, and every register, with the values that changed marked and the startup
code labelled. `-practice=unmarked` prints the same with nothing marked. The book
chapter sets questions on it ("which register holds `i` here?", "which line ran next?").
It is the test of the third goal, and it is where the learner meets the display of
`print_all_regs`, gdb and lldb.

## Wording principles

1. **One spelling per thing.** Registers use ABI names (`$zero`, never `$r0`/`$0`); one
   word per concept across all levels and docs.
2. **Decimal for values, with hex beside it from L2; hex for addresses.** An immediate
   that the machine zero-extends is never printed as a negative number.
3. **The outcome first, in the student's terms; mechanism after; encoding only when
   asked for.**
4. **Fixed places.** The same section has the same label in the same position on every
   step, so the eye can skip to it or past it.
5. **Say what really happened.** A pseudo-instruction's description comes from the
   assembler's record of its expansion, not a fixed table that can disagree with it. A
   branch's narrated target equals the PC that actually comes next.
6. **Never go quiet on failure.** An exception and the program's exit status are always
   narrated, in every view. A view must never change the program's output or exit
   status.
7. **A glossary of term → introducing level**, checked automatically against the message
   templates (see Testing).
8. **One wrap width** for every message.

## What the learner may skip, and until when

The book's "Reading -explain output" section (`pgu/docs/source/examplesap.rst`) teaches
the reading method: for each step ask *what was written*, *where does control go next*,
and *which C statement is this part of*. It also carries this table.

| Skip this | Until |
| -- | -- |
| the startup and exit code | the chapter on program startup and `argv` |
| addresses and the PC | branches and function calls are understood as "go to a line" |
| `$at` and the second half of an expansion | pseudo-instructions are taught |
| hex beside a decimal value | bitwise operations and addresses |
| sign extension, traps, alignment | L3 |
| the encoding | the instruction-format chapter |
| the registers that did not change | never needed; in the practice view, learning to pass over them is the exercise |

## Testing contract

- **Short golden files per view and per concept:** pseudo-op expansion, load/store,
  branch taken and not taken, a loop's second pass, syscall, exception, exit. Run under
  `env -i` so the environment can't leak in.
- **Property checks across all views:**
  - stdout (minus narration) and exit status are identical in every view;
  - a taken branch's narrated target equals the next PC;
  - the narrated expansion equals the emitted instructions;
  - L3's sections contain L2's;
  - no template uses a glossary term above its level;
  - every L2 step has exactly one outcome line;
  - a repeated instruction prints at most two lines;
  - the L1 narration of `print1through10` stays under a line budget fixed when the view
    is built (the mock-up implies about 200 lines, against 1,292 today).
- **Each C rendering in a golden file is read once against the paired `.c` file**, then
  pinned.

## Related

- `src/explain.c` (`explain_before`, `explain_after`, `render_dispatch`, the
  `template_*` functions, `emit_category_preamble`, `say_try*`); hooks in `src/run.c`
  `run_spim`; flag parsing and the REPL command table `spim_commands[]` in `src/spim.c`.
- History: `tasks/archive/2026/05/23/teaching-mode.md`,
  `tasks/archive/2026/07/07/explanation-levels-and-completion.md`,
  `tasks/archive/2026/07/07/explanation-level-4-decoding.md`,
  `tasks/archive/2026/05/23/explain-mode-consistency-audit.md`,
  `tasks/archive/2026/11/11/explain-mode-correctness-bugs.md`,
  `tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`.
- The other teaching surfaces (`-print-ast`, `-show-expansion`, `-listing`):
  `examples/TEACHING-ASSEMBLER-INTERNALS.md`.
