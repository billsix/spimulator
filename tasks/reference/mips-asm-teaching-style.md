# MIPS assembly teaching style (stack-visible)

Durable style guide for the hand-written MIPS `.asm` teaching demos under
`examples/src/`. States how the demos are written and why. Read it before converting or
reviewing a demo. Companion to `tasks/reference/example-c-teaching-style.md` (the C
side) and an extension of the 4-layer comment system in
`tasks/archive/2026/05/23/PLAN-asm-comments.md`.

Established 2026-10-31 with the maintainer (William Emerison Six <billsix@gmail.com>)
via the pilot in `tasks/archive/2026/10/31/asm-simplification-sweep.md` (the corpus-wide
rollout is complete; that umbrella and its per-topic step docs are archived there).
Worked examples (converted in the pilot): `intro/increment-ints/increment-ints-1.asm`,
`arguments/factorial/factorial.asm`, `arguments/gcd/gcd.asm`, `transforms/wc/wc.asm`.

## The goal: values live on the stack, registers are working copies

A novice reading a demo should see each C variable **living in a named stack slot** and
"forget as much as possible about what C values are stored in which registers." A
scratch register holds a **working copy** of a value only while an instruction needs it;
the result is stored straight back to the variable's stack slot. The symbol table's
`memory addr` column answers "where does this C variable live"; the `register` column
answers "which temporary is holding a copy of it right now".

### This reverses the 2026-05-17 "register-only" decision, on purpose

`tasks/archive/2026/05/23/PLAN-asm-comments.md` records a 2026-05-17 decision to keep
simple demos **register-only** ("Most of those frames were ceremony") and introduce a
stack frame only where it taught something. This style **overturns that** corpus-wide
(maintainer's call, 2026-10-31): the stack-visible view is now the default even for
simple demos, because seeing values on the stack is the lesson. The register-only idiom
is still taught, but only in the exempt deliberate-lesson files (below), as a deliberate
counter-example.

## One procedure per C function, mirroring the C

Every example `.asm` with a C original mirrors that C one-to-one, so a novice can lay
the two files side by side (the maintainer's request, William Emerison Six
<billsix@gmail.com>, 2026-12-21;
`tasks/archive/2026/12/21/asm-procedure-symbol-tables-and-brackets.md`). This holds for
**all** example assembly in this project that has a C original, new demos and the exempt
deliberate-lesson demos below included (their register or `$sp` lesson stays; they get
the procedures, tables and brackets around it). Only the asm-only Forth ladder, with no
C to mirror, is outside it.

- **Each C function is its own procedure with the same name.** `bubble_sort` in the C is
  a `bubble_sort:` label that `main` reaches with `jal bubble_sort`, never code inlined
  into `main`. `my_main` (and `_start` in the `-nostdlib` demos) is `main`. The
  procedure's comment block above its label starts with the C signature, then its SYMBOL
  TABLE.
- **Each procedure has its own SYMBOL TABLE** (`SYMBOL TABLE (routine: NAME)`, below),
  listing that procedure's parameters, locals and frame bookkeeping only.
- **File-scope data has its own table, `SYMBOL TABLE (global)`**, independent of every
  procedure: one row per `.data` object (a C file-scope variable, a string literal the
  asm keeps as a label, a scratch buffer). It comes first of the file's tables, in the
  header. Its rows have the same six columns; `memory addr` is the label
  (`data (.data)`), `register` is `—`. The teaching mode reads `data (.data)` as the
  label `data`, so a load or store of the label is narrated with the row's C name
  (`t0 = count;` for `lw $t0, count_word`). The teaching mode names a load or store of
  such a label in every routine (a routine's own row for the same address wins).

```
#  SYMBOL TABLE (global)
#
#  C variable | memory addr  | register | C type     | bytes | role / notes
#  -----------+--------------+----------+------------+-------+--------------------------
#  data[]     | data (.data) | —        | int32_t[6] |  24   | file-scope array, sorted in place
```

- **The ASCII bracket: one C statement, several instructions.** When a C statement takes
  more than one instruction (`n = 1` is `li` then `sw`), a bracket in the comment column
  joins its instructions, and the statement's comment sits on the **first** one, so the
  novice reads the group as one unit before reading its parts:

  ```
          li   $t0, 1                  # -.  n = 1
          sw   $t0, -8($fp)            # -'

          lw   $t0, -12($fp)           # -.  i++
          addi $t0, $t0, 1             #  |
          sw   $t0, -12($fp)           # -'
  ```

  The first instruction's comment opens with `-.` then the C statement; each middle
  instruction's comment is `|`, and the last one's is `-'`. A middle or last line may
  add a short note after its mark (`#  |  j * 4`, `# -'  (store back)`). A full-line
  comment that continues a note inside a bracket starts with `|` in the same column. The
  marks stay in one column, the file's comment column. A bracket joins consecutive
  instruction lines only: a label, a blank line or a full-line statement comment ends
  it, so a statement that spans a label (a loop's test, reached by a branch) is
  bracketed from the label down. A statement of one instruction keeps a plain comment,
  and the full-line statement comments above a group (which the teaching mode reads as
  headings) stay where they are. The marks are ASCII, like the rest of the code lines.

- **The teaching mode reads the brackets too.** Its L1 view shows a bracket's statement,
  indented, above the bracket's instructions, under the full-line heading
  (`tasks/reference/teaching-mode-learner-model.md`, "L1, the C view"). The narration
  shows the whole text after the `-.`, a short note after the statement included
  (`-.  return 0;  (__start exits with it)`); a longer note reads better on a later line
  after its mark. A statement too long for one line continues after the next marks while
  it has an unclosed parenthesis (`# -.  fd = os_open(argv[1],` then
  `#  |       OS_O_RDONLY, 0);`), and the narration joins the pieces.

Before (the statement's comment on its last instruction, one table for everything):

```
#  SYMBOL TABLE (routine: main)
#  ...
#  n           | -8($fp)     | $t9 (copy) | int32_t   |   4   | element count (6)
#  data[]      | data (.data)| —          | int32_t[6]|  24   | file-scope array
...
main:
        ...
        li   $t0, 6
        sw   $t0, -8($fp)            # n = 6
        ...                          # (the sort, inlined into main)
```

After (`examples/src/algorithms/bubble-sort/bubble-sort-1-fixed.asm`):

```
#  SYMBOL TABLE (global)
#  ...
#  data[]      | data (.data) | —          | int32_t[6]|  24   | file-scope array
...
main:
        ...
        la   $a0, data               # -.  bubble_sort(data, N);
        li   $a1, 6                  #  |
        jal  bubble_sort             # -'
...
# void bubble_sort(int32_t* array, int32_t count)
#
#  SYMBOL TABLE (routine: bubble_sort)
#  ...
bubble_sort:
```

`tools/check_asm_canonical.py --symbol-tables` checks this for every example with a C
original: a label and a SYMBOL TABLE for each C function, a `SYMBOL TABLE (global)`
naming every `.data` label when the file has any, and well-formed brackets (each `-.`
closed by a `-'` on a later consecutive instruction line, with only `|` lines between).

## The stack frame convention

Each routine that has C locals, or makes a `jal`, builds a frame. `$fp` is a **fixed
base** for the whole call, so every local has a constant `-N($fp)` address. Layout, from
the top (highest address) down:

```
   -4($fp)   saved $ra     (ONLY if the routine makes a `jal`)
   -8($fp)   saved $fp     (caller's frame pointer)
  -12($fp)   first C local
  -16($fp)   second C local
   ...
   $sp  = $fp - FRAMESIZE   (bottom of the frame)
```

Prologue / epilogue (FRAMESIZE must be a multiple of 4; the saved-reg offsets are the
top of the just-allocated frame):

```
        addiu $sp, $sp, -FRAMESIZE
        sw $ra, FRAMESIZE-4($sp)     # -> -4($fp)   (omit if no `jal`)
        sw $fp, FRAMESIZE-8($sp)     # -> -8($fp)
        addiu $fp, $sp, FRAMESIZE    # $fp = top of our frame
        ...
        lw $ra, -4($fp)              # (omit if no `jal`)
        lw $fp, -8($fp)              # restore caller's $fp (last use of our $fp)
        addiu $sp, $sp, FRAMESIZE
        jr $ra
```

- **Save `$ra` on the stack only when the routine makes a `jal`.** Syscalls preserve
  `$ra`, so a demo that only makes syscalls (e.g. `increment-ints-1`, `wc`) saves `$fp`
  but not `$ra` and returns on the untouched `$ra`. This keeps the frame honest — no
  ceremony for a `$ra` that was never at risk.
- Saving `$ra` on the stack (rather than parking it in `$s0`, as the pre-sweep demos
  did) is itself part of the lesson: the return address is a value, and the student sees
  which slot holds it.
- A local whose **address is taken** in C must be a real stack slot so the address
  exists — e.g. `wc`'s `char c; os_read(fd, &c, 1)` reads into `-24($fp)` and passes
  that address with `addiu $a1, $fp, -24`.

## How few registers: persistent locals on the stack, transient temporaries in a register

"As few registers as possible" means: **every C local that persists across a statement
or a loop iteration gets a stack home.** A **transient sub-expression temporary that is
produced and consumed immediately** may stay in a scratch register — forcing it to
memory would be noise, and its value lands on the stack as soon as it is assigned to a
real variable.

Worked example (`gcd`): `a` and `b` survive the whole loop, so they get stack slots in
`gcd`'s frame. The loop's `int32_t t = a % b;` is a C local the next two statements read
(`a = b; b = t;`), so it gets a slot too (`-16($fp)`); the remainder in `$t2` before it
is stored is the transient temporary. A value the C never names (`j * 4`, an element's
address) is the kind that stays in a register.

**Named condition steps are transient temporaries too.** When the C splits a compound
condition into named steps (`example-c-teaching-style.md`, "One operation per step"),
each step is made by one `seq`/`sge`/`sle`/`and`/`or` and used by the next line, so the
steps live in `$t` registers and a `bnez`/`beqz` tests the last one; each instruction
carries the C line as its comment, and the routine's SYMBOL TABLE (or header comment)
lists the registers. A flag that only records which way nested tests went (`open_file`
in the fileio/transforms demos) is the branch taken, not a stored value; the table row
says so.

**Shared leaf helpers stay register-based, in shared files.** The routines many demos
call live once each, as the asm half of their C helper: `parse_int` in
`examples/src/string-to-int.asm`, `print_uint` in `print-uint.asm`, `print_double` in
`print-double.asm`, and the musl-derived `lib/libstr.asm` (`strcmp`, …). A demo loads
the file before its own (`spimulator -f ../../string-to-int.asm -f gcd.asm 48 18`) and
`jal`s the routine by its C name; each documented command, `run-demo.sh` case and
`#CANONICAL` `load:` line names the files. The helpers take their argument in `$a0` (or
`$f12`), return in `$v0`, call nothing, and say so in their table header
(`routine: parse_int — leaf helper, register-based`); the teaching focus is the demo's
own procedures. A demo whose lesson is the routine keeps a private copy, recorded in its
header: `arguments/factorial` (its `atoi` walkthrough), `algorithms/rpn/rpn-3-float` and
`lang/calc/calc-6-float` (the rungs that introduce `print_double`), and
`extras/testStringsForEquality` (string equality is its subject). A shared file's
internal labels start with its routine's name (`parse_int_loop`), so they cannot collide
with a demo's labels (William Emerison Six <billsix@gmail.com>, 2026-12-22;
`tasks/archive/2026/12/22/multi-file-load.md`).

## The SYMBOL TABLE (one per routine, plus the global one)

A fixed, aligned, six-column table per routine, placed in the routine's header comment
(this is the 4-layer system's L2, made columnar). Column order groups a variable's
**location** right after its name:

```
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | entry only; tested, then dead
#  argv        | —           | $a1        | char **   |   4   | entry only; argv[1] fetched
#  n           | -12($fp)    | $t0 (copy) | int32_t   |   4   | loop counter; home on stack
#  result      | -16($fp)    | $t1 (copy) | uint32_t  |   4   | running product
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into the runtime
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
```

- **`C variable`** — the C name; machine bookkeeping that isn't a C variable is
  parenthesized (`(saved $ra)`, `(saved $fp)`, `(arg) str`).
- **`memory addr`** — the variable's stack home (`-N($fp)`) or `.data` label; `—` if it
  lives only in a register.
- **`register`** — the register holding it, or a working copy (`$t0 (copy)`); `—` if it
  lives only in memory. A value with BOTH columns filled is "on the stack, currently
  shadowed in a register" — that is the relationship the table is built to show.
- **`C type`** — the C type (`int32_t`, `uint32_t`, `char **`, `char[16]`, …); only what
  C itself fixes is an `int` (`argc`).
- **`bytes`** — width of the storage (pointers are 4 bytes under MIPS32; `char` is 1).
- **`role / notes`** — short; keep it terse.

**The teaching mode reads the table** (`src/explain-source.c`): a load or store whose
operand matches a row's `memory addr` is narrated with the row's `C variable` name
(`t0 = n;`). So the table has a checked format, and
`tools/check_asm_canonical.py --symbol-tables` (meson test `symbol_tables`) fails on a
block that breaks it: the routine in the marker is a label the file declares `.globl` or
calls with `jal` (or the marker is `SYMBOL TABLE (global)`); each row has the header's
columns; `memory addr` is `—`, `-N($fp)`, a label the file defines (`buf`, `buf+4`,
`buf (.data)`), or one of the forms the narration does not name (a group of labels,
`.data` or `line* (.data)`, or an array's slots, `-60..-32($fp)`); a variable that is
only control flow puts `(a branch)` in the `register` column and `—` in `memory addr`;
no routine gives one address twice. A row whose name is empty continues the one above.

When one scratch register is reused for several variables at different times, note it
(see `wc`: `fd`/`byte_count`/`line_count` each use `$t0` at different moments).

## The SNAPSHOT (ascii-art frame with traced values)

Below the symbol tables, an ascii-art diagram of the frame at a chosen point of **one
canonical input**, with **concrete traced values** in the slots and their register
shadows:

```
#  SNAPSHOT (input: factorial 5, at factorial_loop pass 3, ...)
#
#          main's stack frame                 scratch registers
#     +--------------------------+           +----------------------+
#     | -12($fp) n       =   3   | <-------- | $t0 =  3  (copy of n)
#     | -16($fp) result  =  20   | <-------- | $t1 = 20  (copy of result)
#     +--------------------------+           +----------------------+
```

Keep snapshots to a **few key points** (loop top, after a `jal`), not every instruction,
to limit the maintenance surface. State the canonical input in the snapshot header, and
narrate how the run proceeds from the snapshot.

### Traced values are anchored to a real run by the checker

Hand-traced values can rot, and the stdout golden tests cannot catch a wrong value in a
comment. So every annotated demo carries a machine-readable `#CANONICAL` block naming
one invocation and its exact stdout, and `tools/check_asm_canonical.py` runs the demo
under spim and fails on a mismatch:

```
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  args: 5
#  stdout:
#  | 120
```

`flags: -ldata 8000000` gives spimulator's own flags; `load: ../../string-to-int.asm …`
names the shared files to load first (paths relative to the demo's folder),
`stdin: <path rel to examples/src>` replaces `args:` for stdin-driven demos, and
`status: N` pins a canonical run that exits nonzero (the error-path runs of `cp.asm` and
`touch.asm`; the default is 0). The checker compares stdout and the exit status, and
fails when it finds no block. It guarantees the canonical run's **final output** — the
anchor the snapshot values are derived from. The intermediate slot/register values in
the diagram remain **human-traced from that same canonical run** and human-reviewed; the
checker does not single-step them. Run it with
`SPIM=builddir/spimulator python3 tools/check_asm_canonical.py <files>` (or `--all`). It
is not wired into the meson/CI gate (proposed, not auto-added).

## Comment-block width

SYMBOL TABLE and SNAPSHOT blocks are **tables and diagrams**, exempt from the 80-column
guideline (like `-fverbose-asm` output and the "never reflow tables/ASCII diagrams"
carve-out in the global style rules). **Instruction lines stay within 80 columns**; the
inline `#` mechanic comment on an instruction is trimmed, not the table.

## Exempt deliberate-lesson files (do NOT convert to this style)

These teach the register / idiomatic / bug lesson on purpose; converting them would
destroy the lesson. Leave them register-based and reference them here as the intentional
counter-examples:

- `extras/subrountines/subrountines-1.asm` (longhand stack) vs `-2.asm` (idiomatic
  register calling convention) — the register-vs-stack contrast IS the demo.
- `recursion/get-char-from-user/get-char-from-user-1.asm` vs `-2.asm` — a deliberate
  bug/fix pair.
- `algorithms/rpn/rpn.asm`, `rpn-1-stack.asm`, `rpn-2-ops.asm`, `rpn-3-float.asm` — the
  whole RPN ladder uses `$sp` AS the operand stack on purpose (push = `addiu $sp,-N` +
  store, pop = load + `addiu $sp,N`); Shape B is incompatible with that lesson.
  (Confirmed/expanded from the original rpn.asm + rpn-1-stack.asm pair during the
  2026-10-31 algorithms rollout; the `rpn-eval`/`rpn-eval-test` siblings instead use a
  `.data` operand array and ARE converted.)
- `intro/exit/exit.asm` — the `set $v0 before jr $ra` exit lesson.
- `lang/forth/forth-*.asm` — the nine-rung Forth ladder (a jonesforth port) keeps its
  machine state in fixed registers on purpose: IP in `$s7`, the return stack in `$s6`,
  the data stack on `$sp`, W in `$t0`. It has no C locals to give stack slots, so each
  file's header has a REGISTER MAP in place of the SYMBOL TABLE and SNAPSHOT (William
  Emerison Six <billsix@gmail.com>, 2026-11-21;
  `tasks/reference/forth-incremental-versions.md`).

(The rollout is complete; the exempt set was confirmed with the maintainer (William
Emerison Six <billsix@gmail.com>) at the close of the 2026-10-31 sweep, and the Forth
ladder was added to it on 2026-11-21.)

## Verifying a conversion (the rollout method)

The sweep CHANGES INSTRUCTIONS, so behavior must be preserved. Most demos have **no
golden test** (only ~a third do), so the primary gate is **before/after output
equivalence**:

1. Before editing, capture the demo's stdout under spim for a range of inputs (including
   edge and error cases) — e.g. `spim -f demo.asm <args>` and piped stdin.
2. Convert.
3. Re-run the same inputs and `diff` against the captured baseline — it must be
   **identical**.

Plus, where they exist, the `run-demo.sh` goldens (`meson test --suite examples`), and
the `#CANONICAL` checker on every annotated file. The containerized `make image` gate is
the project's "done" bar.
