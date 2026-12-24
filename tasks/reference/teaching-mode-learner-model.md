# Teaching mode (`-explain`) — the learner model and design principles

**Status:** shipped 2026-12-20 (`tasks/archive/2026/12/20/explain-levels-redesign.md`);
this doc describes what `-explain` does and why. Drafted 2026-11-05, amended 2026-12-20
with the maintainer's decisions on the 2026-12-19 review
(`tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`). Where the code stops
short of the design, "Not built" at the end says so.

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
away. Encoding and practice are opt-in, with one exception kept for people who know the
old levels: `-explain=3` shows the field box and `-explain=4` the decode frames unless
`-encoding=off` says otherwise, so the machine view alone is `-explain=3 -encoding=off`
(William Emerison Six <billsix@gmail.com>, 2026-12-20: the old levels stay as aliases).
`-encoding` with a level below 2 turns level 2 on.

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
| `lw $t0, -8($fp)` | `t0 = i;` with a name, else `t0 = *(int32_t *)(fp - 8);` |
| `sw $t0, -8($fp)` | `i = t0;` with a name, else `*(int32_t *)(fp - 8) = t0;` |
| `lb` / `lbu` | the same with `int8_t` / `uint8_t` |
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
  is false: go on". At L2 each real instruction it became has its own block, headed by
  the source line and its place (`1 of 2: slti $at, $t0, 11`), with its own rendering
  (`at = (t0 < 11);`); the last one leads with the source line's outcome.
- **An integer type is written with its size** (`int32_t`, `(uint32_t)t0`), because the
  size and the sign are what tell `lw`, `lhu` and `lb` apart (William Emerison Six
  <billsix@gmail.com>, 2026-12-24). The learner knows `int`, so L1's opening text and
  L2's first `new here` say that `int32_t` is the same type.
- **Where C has no honest equivalent** (an overflow trap, HI/LO, a delay slot,
  `lwl`/`lwr`), the rendering is the nearest C and L3 says where the machine differs. A
  rendering never claims more than the instruction did.
- **Variable names come from the demo's SYMBOL TABLE comment block**
  (`tasks/reference/mips-asm-teaching-style.md`, "The SYMBOL TABLE"): inside the routine
  the table names, an operand that matches a row's `memory addr` column (`-8($fp)`, a
  `.data` label) is written with the row's `C variable` name. Parenthesized bookkeeping
  rows (`(saved $fp)`) keep their text. A file without a table, or an operand without a
  row, shows the slot (`*(int32_t *)(fp - 8)`). The table is therefore input the
  simulator parses (`src/explain-source.c`: a comment line containing
  `SYMBOL TABLE (routine:` opens it (`SYMBOL TABLE (global)` opens the file-scope data's
  table, whose rows are named in every routine after the routine's own rows; golden
  `tests/tt.explain_views.global.expected`), each `|`-separated row gives the name in
  its first column and the location in its second, a blank line or a full-width rule
  closes it). Only memory locations are named: a variable the table says lives in a
  register (`n` in `$a0`) still shows as the register.

### L1, the C view

Steps are grouped under the full-line comment that heads them in the source (in the
demos, the C statement they implement). One line for each line the student wrote: its
line number, the source text, the C rendering, and what changed.

```
pass 3 of the loop at beginningOfLoop
beginningOfLoop:
while (i <= 10) { ...
   88  lw $t0, -8($fp)            t0 = i;                        t0 = 2
   89  bgt $t0, 10, endOfLoop     if (t0 > 10) goto endOfLoop;   2 > 10 is false: go on
print_int(i);
   92  lw $a0, -8($fp)            a0 = i;                        a0 = 2
   93  li $v0, 1                  v0 = 1;                        v0 = 1
   94  syscall                    print_int(a0);                 printed "2"
i++;
  102  lw $t0, -8($fp)            t0 = i;                        t0 = 2
  103  addiu $t0, $t0, 1          t0 = t0 + 1;                   t0: 2 -> 3
  104  sw $t0, -8($fp)            i = t0;                        i: 2 -> 3
  105  b beginningOfLoop          goto beginningOfLoop;          go to beginningOfLoop (line 88)
```

- **A group's heading** is the first line of the run of full-line comments directly
  above its first instruction (leading `#`, spaces and dashes dropped). A label starts a
  new group; a comment between the label and the code replaces one above the label. A
  SYMBOL TABLE block and a `doc-region-` marker are never headings. A file without such
  comments gets no headings. `src/explain-source.c` reads all this from the source text
  when a file is loaded; the assembler only records each instruction's file and line
  (`source_file`, `source_line_number` on `mips_instruction`).
- **A bracket's C statement is a second, smaller heading** (the maintainer's decision,
  William Emerison Six <billsix@gmail.com>, 2026-12-22;
  `tasks/archive/2026/12/22/explain-l1-headings-from-brackets.md`). The example asm
  marks a C statement of several instructions with a bracket in the comment column
  (`# -.  n = 1` on the first, `#  |` on the middle ones, `# -'` on the last;
  `tasks/reference/mips-asm-teaching-style.md`, "One procedure per C function"). L1
  prints the statement indented two spaces above the bracket's first instruction to run,
  under the full-line heading, which stays the larger step. It is left out when it says
  the same as the heading. While the statement has an unclosed parenthesis (outside
  quotes), the text after each later mark continues it, joined with one space, so
  `fd = os_open(argv[1],` / `|  OS_O_RDONLY, 0);` reads as one statement. A blank line,
  a full-line comment, a label, a directive or an unmarked instruction ends a bracket;
  an instruction after one, with no mark, is shown with no statement above it. The
  statement is shown again after the heading is (a new group, a loop pass, another
  routine). Golden: `tests/tt.explain_views.brackets.expected`
  (`tests/tt.explain_brackets.s`).

```
for (i = 1; i <= 2; i++)
  i = 1;
   43  li $t0, 1                  t0 = 1;                        t0 = 1
   44  sw $t0, -12($fp)           i = t0;                        i: 0 -> 1
loop:
  i <= 2
   46  lw $t0, -12($fp)           t0 = i;                        t0 = 1
```

- **A label is printed on its own line** (`beginningOfLoop:`), so a `goto` has somewhere
  to land, and `in ROUTINE:` is printed when control enters another routine.
- **A backward branch or jump to a label starts a new pass**, announced with its count.
- **No addresses, encodings or hex** at this level, and no `$at`: a line the assembler
  wrote as several instructions is one line. An address is called "an address"; a value
  outside -32768..65535 that is not an address is a bit pattern and is shown in hex.

### L2, the instruction view

Every step starts with the outcome line. The sections under it have fixed labels in a
fixed order. `read` is left out when the instruction read nothing; `wrote` says
`nothing` when it wrote nothing, since that is itself worth knowing about a branch.

```
line 89   bgt $t0, 10, endOfLoop       (2 of 2: beq $at, $zero, endOfLoop)
  => not taken: t0 (0) > 10 is false, so line 92 runs next
     in C      if (at == 0) goto endOfLoop;
     read      $at = 1
     wrote     nothing
     next      line 92 (PC 0x00400048)
     new here  label: a name for an address: a place in the program to go to, or
               a piece of data.
```

- **The header** is the source line; `(1 of 2: ...)` gives the real instruction when the
  line became several, `(assembled as: ...)` when it became one under another name.
- **`=>`** the outcome, in the student's terms. This is the line to read. On the last
  instruction of a line it is the source line's outcome.
- **`in C`** the rendering of the real instruction when the line became several, of the
  source line otherwise.
- **`read`** / **`wrote`** registers and memory: decimal for values, hex for addresses
  and bit patterns; a load or store shows the address and the sum that gives it
  (`i, the word at 0x7ffffea0 ($fp - 8)`). L3 adds the hex beside each decimal value.
- **`next`** the source line that runs next, and the PC. After an exception it says "the
  exception handler"; in a delay slot it says the branch before it decides.
- **`new here`** a term, register role or instruction category (at L3 also a mnemonic's
  letters and the textbook citation) explained the first time it appears in the session,
  and never again. The table is `glossary` in `src/explain-views.c`.
- **`stack`** a picture of the stack, drawn from the step's own values: the first time
  `$sp` moves down (the new words), the first time it moves up (the words given back),
  and the first time `$fp` is set up (the whole frame, each word with its name from the
  routine's SYMBOL TABLE). Afterwards only `more` draws it. High addresses are at the
  top, and the words "top" and "bottom" are not used, because the newest word is the
  lowest one yet is usually called the top. The narration says "the lowest word, which
  is the newest" and "grows downward, toward lower addresses".
- **`fields`** (encoding views) what the layout and each field name mean: `opcode`,
  `rs`, `rt`, `rd`, `shamt`, `funct`, `immediate`, `target`. Each is explained once,
  above the first drawing that has it.
- **`here`** (encoding views) under every drawing, what each register field does in this
  instruction. It is said every time, because `rt` is read by some instructions and
  written by others, and that is what confuses a reader.
- **`try`** a `print` command for the memory a load or store touched; the REPL's tab
  completion offers it.
- **`machine`** (L3) the per-opcode prose from `src/explain.c`: extension, traps,
  alignment, how the address is formed, and for a pseudo-instruction's first part what
  the assembler turns it into.

### Say a thing once, then shorten it

- **A repeated instruction** prints its outcome line only, with the new values:
  `line 103  addiu $t0, $t0, 1            => t0: 2 -> 3   (pass 3)`. A line that became
  several instructions repeats as one line. The full block is one `more` away (below).
- **Startup and exit code** (`__start` in `src/exceptions.s`) print one line each:
  `[startup code: 6 instructions set up argc and argv, then called main]` and
  `[exit code: 4 instructions passed main's return value to the exit system call]`, then
  the exit status in plain words. A run of the exception handler is one line too.
  `-explain-only=__start` narrates the startup code in full.
- **Housekeeping is labelled with its reason**, not hidden: a prologue or epilogue group
  keeps its heading from the source ("prologue: build an 8-byte frame"), and the second
  real instruction of an expansion says which source line it belongs to.

### Detail on demand, and narrowing

- **`explain N`** (REPL) changes the level in mid-session.
- **`more`** (REPL) narrates the step just shown one view deeper: L1 → L2 → L3 → the
  field box → the decode frames. The learner steps at a terse level and pulls detail for
  the one instruction that puzzles them. It needs a step's facts kept in a structure and
  rendered from it, which the graphical teaching modes use too
  (`tasks/reference/explain-gui-design.md`).
- **`-explain-only=LABEL[,LABEL]`** narrates only the named routines and prints one line
  for each run of anything else (`[main ran 9 instructions, not narrated]`). A run is
  one kind of code: the startup code, the exception handler, or one routine, so a
  skipped stretch that crosses from one to the next gets a line for each. A routine runs
  from its label to the next label that is `.globl` or the target of a `jal`.
- **`watch $t0`** / **`watch i`** (REPL) narrates only the steps that read or write the
  register, or whose load or store names the C variable (the name the narration prints
  for the memory: a SYMBOL TABLE row, or a data label); skipped steps are summarized as
  for `-explain-only`, and the two filters combine. `watch` alone narrates every step
  again; one name is watched at a time. `$zero` is refused, since no step writes it. The
  unmarked practice view ignores both filters, as it shows every step.

### The practice view

`-practice` prints, after each step, what a debugger prints: the source line (with the
real instruction when it differs), the PC, HI and LO, and all 32 registers in four
columns, with a `*` before each value the step changed and a `*memory` line for a store;
the startup code is still one summary line. `-practice=unmarked` prints the same with
nothing marked and the startup code shown step by step. The book chapter can set
questions on it ("which register holds `i` here?", "which line ran next?"). It is the
test of the third goal, and it is where the learner meets the display of
`print_all_regs`, gdb and lldb.

## Wording principles

1. **One spelling per thing.** Registers use ABI names (`$zero`, never `$r0`/`$0`); one
   word per concept across all levels and docs.
2. **Decimal for values, with hex beside it at L3; hex for addresses and bit patterns.**
   An immediate that the machine zero-extends is never printed as a negative number.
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
7. **A glossary of term → introducing level** (`tests/explain-glossary.tsv`), checked
   automatically against each level's narration (see Testing).
8. **One wrap width** (80 columns) for prose; the one-line forms (an L1 line, a repeat)
   are not wrapped.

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

What the `regression` suite checks (`tests/run-test.sh`):

- **A golden file per view** (`explain_views`): `tests/tt.explain_views.s`, a small
  program with statement comments, a SYMBOL TABLE, a loop, a call and a two-instruction
  pseudo-instruction, at L1, L2, L3 without encoding, L4 (the decode frames),
  `-explain-only=total`, `-practice` and `-practice=unmarked`; brackets' statements at
  L1 (`tests/tt.explain_brackets.s`); an exception the handler reports
  (`tests/tt.explain_parity.s`) at L1 and L2; and delay slots
  (`tests/tt.explain_branches.s` under `-delayed_branches`) at L2 and L3.
  `tests/explain-views.list` names each view, its program and its flags;
  `tests/gen-explain-goldens.sh` regenerates the goldens (read the diff, since the
  goldens are the views' specification). Run under `env -i` so the environment can't
  leak into stack addresses. Every port's suite runs the same test.
- **Flags and REPL** (`explain_flags`): the level each flag gives, `-encoding` in each
  form, `-explain-only`, both practice views, a bad value, `explain N` and `more`.
- **Properties:**
  - stdout and exit status are identical at every level, and an exception is still
    reported (`explain_parity`);
  - a taken branch's outcome names the line that runs next, with and without
    `-delayed_branches`, and delay slots are marked (`explain_branch_targets`);
  - a line the assembler rewrote names the real instructions, and L1 shows it once
    (`explain_pseudo`);
  - on the every-opcode program `tests/tt.explain.s`: every level ends normally, no
    level writes `$r0`, no level's narration matches a glossary pattern above it, and
    every L2 block leads with its outcome line (`explain`);
  - the L1 narration of `print1through10` stays within 260 lines (it is 227; it was
    1,292).

Not checked by a test: that L3 contains L2's sections (true by construction: one
function prints both), and each C rendering against the paired `.c` file (read once by
hand for `print1through10` and `fibonacci`).

## Not built

- **A register-held variable is not named** (see "The C rendering"). The SYMBOL TABLE
  format the narration parses is checked by
  `tools/check_asm_canonical.py --symbol-tables` (meson `symbol_tables`); a row written
  `buf (.data)` is read as the location `buf(.data)`, which no operand matches, so a
  data label is shown by its own name.
- **`watch`** has no command-line flag, and watches one name at a time.
- **A prediction prompt** in the REPL ("which register changes?") before a step's
  outcome is shown: an idea from the 2026-12-19 review, not designed and not tasked; it
  waits for the maintainer's decision.

## Related

- `src/explain-views.c` (`gather`, `narrate`, the views, the glossary),
  `src/explain-c.c` (the C rendering table `forms`), `src/explain-source.c` (the source
  pre-pass), `src/explain.c` (`explain_before`, the `template_*` machine prose, the
  field box and decode frames); hooks in `src/run.c` `run_spim`; flags and the REPL
  commands in `src/spim.c`.
- History: `tasks/archive/2026/05/23/teaching-mode.md`,
  `tasks/archive/2026/07/07/explanation-levels-and-completion.md`,
  `tasks/archive/2026/07/07/explanation-level-4-decoding.md`,
  `tasks/archive/2026/05/23/explain-mode-consistency-audit.md`,
  `tasks/archive/2026/11/11/explain-mode-correctness-bugs.md`,
  `tasks/archive/2026/12/20/explain-teach-focus-and-c-anchor.md`.
- The other teaching surfaces (`-print-ast`, `-show-expansion`, `-listing`):
  `examples/TEACHING-ASSEMBLER-INTERNALS.md`.
