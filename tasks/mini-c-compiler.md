# Mini C compiler for the example programs (capstone)

**Status:** in progress (go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-22,
overnight batch); stopped after the 2026-12-22 night, see "Stopped here, and the next
step"

**Priority:** 6

**Difficulty:** 9

**Created:** 2026-07-07

## BLUF

A small C compiler for the example programs, as the students' capstone: first written in
SPIM assembly, then in C, compiled by the asm version (self-hosting on spim). Done means
the C compiler, running on spim, compiles the example programs and their outputs match
the demo goldens.

## Context

- The request, design principles and questions for the maintainer are below.
- It builds on the shared asm library work in
  `tasks/archive/2026/12/22/multi-file-load.md`.

## Request (William Emerison Six <billsix@gmail.com>, 2026-07-07)

A small, simple C compiler for our example source code, as the **culmination of the
student's work**. Two stages:

1. **Stage 1 — compiler in SPIM assembly.** A `.asm` program (running under spimulator)
   that "compiles" C source to SPIM assembly.
2. **Stage 2 — self-host.** Convert the compiler to C (keeping the original asm source),
   such that the asm compiler can compile the C compiler — ending with a C compiler,
   written in C, running on spim.

Explicit non-goals, per the maintainer:

- **Not full C** — it only has to handle our C example programs.
- **No library requirement** — the stdlib doesn't have to work through it.
- **No real malloc/free** — the compiler may allocate via the break/sbrk syscall (spim
  syscall 9) and simply **leak**; reclamation is optional forever.

## Design principles (William Emerison Six <billsix@gmail.com>, 2026-07-07 — these override everything below)

**The #1 priority is understandability for an undergraduate.** Simplicity beats
generality, performance, and even C fidelity. Concretely authorized:

- **Syntax-directed translation** — emit MIPS as you parse, no AST, no IR, no passes.
  (Pedagogically resonant here: spimulator's own assembler parser was SDT for years, and
  the archived Phase-5 docs describe that style. The compiler becomes the same shape the
  student has already seen.)
- **Declarations up front, old-style** — every variable declared at the top of its
  function (C89/K&R discipline, no mid-block declarations). This makes the stack-frame
  layout computable the moment the body starts — the frame diagram in the demo headers
  *is* the symbol table the compiler builds.
- **Define the subset, then make the examples conform.** We control both sides: specify
  a simple C subset ("SpimC") that is sufficient for the example programs, accept
  **only** that subset in the compiler (anything else is a clean, line-numbered error),
  and **rewrite the example C to the subset style** where it currently strays (mid-block
  declarations, `for`-loop initializers with declarations, etc.). The paired-golden test
  harness proves each rewrite preserves behavior before the compiler ever sees it.
- Any other simplification that buys clarity is on the table: restricting expression
  forms, requiring braces, one function per `.text` block — "we can do anything."

This principle also settles the Route A/B question's spirit: whichever route, the
artifact students read must be small enough to read whole.

## Construct inventory (2026-12-22)

`tasks/adhoc/mini-c-compiler/inventory.py` walks clang's JSON AST of each of the 77
teaching demos (each `examples/src` `.c` with a BUILD AND RUN block) and counts every
construct the demo's own file uses (not its headers). Run it in the project container:
`python3 tasks/adhoc/mini-c-compiler/inventory.py`. The rows outside SpimC
(`tasks/reference/spimc-subset.md`), with the demos that use them:

| Construct | Uses | Demos |
| -- | -: | -- |
| `++` / `--` as a value | 38 | 19: the rpn ladder (`stack[sp++]`), bubble-sort, increment-ints and others |
| `?:` | 11 | 8: tee, tee-dynamic, cat, cp, str-demo, base64 and two more |
| several declarators in one declaration | 4 | binary-search, seq, increment-ints, fibonacci |
| `static` local | 8 | 7: tee, tee-dynamic, cat, cksum, cksum-core, cp and one more |
| `=` as a value | 1 | increment-ints |
| `switch`, `struct`, `typedef` | 1 each | calc-tree |
| `enum` | 3 | rpn-eval, rpn-eval-test, calc-tree |
| floating literal, `double` | 59 | 9 floating-point rungs |
| function with 4 parameters (the most) | 2 | hanoi, uniq |
| two-dimensional array | 1 | tail |
| `#define` other than an integer | 5 | the `*-test` demos (`sizeof` counts), and two continued lines |

None of the demos declares a local after a statement, in a nested block or in a `for`
(the 2026-07-07 count of 37 `for (int ...)` sites is gone; the one left is in
`lib/libstdlib/libstdlib.c`, which is not a demo). Casts (to `int`, `char`,
`unsigned char`, `void` and pointers), `sizeof`, `&`, `*`, `a[i]`, `&&`/`||`, the
bitwise operators, compound assignment, `break`/`continue`, file-scope initializers and
`long` locals are all common and all in SpimC.

## Research findings (2026-07-07)

### Prior art worth stealing from

- **Crenshaw, "Let's Build a Compiler"** — THE undergrad-facing reference: SDT recursive
  descent emitting assembly directly, one tiny chapter per construct, no AST, no theory
  prerequisite. Our structure should mirror it (targeting MIPS instead of 68000). This
  is the strongest match to the maintainer's design principles.
- **c4 (rswier)** — self-hosting C subset in ~500 lines; proof of how small self-hosting
  can be, but it compiles to a VM and its style is deliberately cryptic — the *opposite*
  of our readability goal. Steal the subset choice, not the style.
- **chibicc / SmallerC** — staged-commits pedagogy (chibicc) and a real self-hosting
  subset compiler with an asm stage (SmallerC); both far bigger than we need but good
  subset sanity checks.

### Route A vs Route B, with numbers

The SpimC compiler (lexer + recursive-descent SDT + naive stack codegen, readable style)
is realistically **1,500–2,500 lines of SpimC**. That's 5–10× larger than the biggest
current demo.

- **Route A (write it in MIPS asm first):** hand-writing a lexer, parser, and code
  generator directly in asm is a **multi-month** artifact and extremely hard to keep
  correct without the C reference existing first. High risk of stalling.
- **Route B (write SpimC-in-SpimC first, verify with clang natively, then produce the
  asm):** the C version is 2–4 weeks of steady work with the golden harness as the gate.
  The asm version then comes either by **hand-translating function-by-function** — which
  IS the capstone narrative: "we translated our largest C program the same way every
  demo before was translated," and can proceed incrementally with the C version as the
  oracle — or, once the C version compiles itself, by **self-compilation** (generated
  asm kept alongside; hand-annotated).
- Recommendation: **Route B with hand translation**, Crenshaw-shaped. Same deliverables
  as Route A (asm compiler exists, original kept), a fraction of the risk.

### Questions for the maintainer (answers shape the SpimC spec)

1. `++`/`--` in statement position only — OK? (Full expression semantics costs real SDT
   complexity for 83 mostly-statement uses.)
2. Compound assignment: support (`+=` family, cheap) but rewrite ternaries to if/else —
   OK?
3. `unsigned int` in SpimC (needed for cksum's CRC), or drop cksum from the compilable
   set?
4. v1 target set: stdin-only demos first (no argv, ~20 demos), argv demos in v2? Or
   all-at-once?
5. Where does it live: `examples/src/lang/spimcc/` next to the calculator demos (rpn →
   calc-sdt/calc-tree → spimcc arc)?
6. Confirm codegen style: everything on the stack, no register allocation, one construct
   = one fixed template (the output should look like the hand-written demos' longhand
   style, diffable against them).

## Investigation step 2: how big is this, really?

A recursive-descent compiler for the subset above (ints/chars/pointers/ arrays, full
statement set, precedence climbing for expressions, no optimizer, everything on the
stack, spill-everywhere codegen) is roughly a **few-thousand-line C program** —
c4/chibicc-subset territory. Writing that *directly in MIPS assembly* is the multi-month
version. So evaluate two routes in the plan phase:

- **Route A (as requested, literal):** write the compiler in SPIM asm first, then port
  to C.
- **Route B (same endpoint, curriculum-consistent):** write the compiler in the C subset
  first (it must be written in the subset it compiles — that's the self-hosting
  constraint either way), verify it with clang natively, then produce the asm version —
  either by hand-translating it (the curriculum's own C→asm methodology, applied to the
  biggest program in the tree) or, cutely, by compiling it with itself once a native
  build exists. The "original asm source" the maintainer wants still exists and is kept;
  it's just written second, from a known-good reference.

Route B is dramatically lower-risk for the same deliverables; the plan phase should put
effort estimates on both and let the maintainer pick.

## Compiler design constraints (v1)

- Single pass, syntax-directed translation to asm text (per the design principles above
  — no AST/IR), writable in the subset itself (self-hosting rules out anything fancy
  anyway).
- Memory: bump allocator over sbrk (syscall 9); no free, leaks by design.
- Codegen: naive and readable — every local on the stack frame, load/operate/ store per
  expression node; correctness and legibility over quality. The output should look like
  the hand-written demos, not like `-O2`.
- Diagnostics: line-numbered error + exit nonzero is enough.
- I/O: read source via spim syscalls (13/14), write the `.s` to stdout or a file — the
  compiler is itself just another demo program, the biggest one.

## Acceptance / testing

The existing harness is the perfect gate: for each in-scope demo, compile `<demo>.c`
with the mini compiler → run the produced asm under spimulator → **diff against the same
goldens** `examples/tests/run-demo.sh` already pins. Start with helloworld →
print1through10 → the loop demos → recursion demos, growing the construct coverage demo
by demo in curriculum order.

Self-hosting acceptance (stage 2): asm-compiler compiles the C compiler; the resulting
compiler compiles the demo set with identical output to stage 1.

## Order of work

1. Investigate: precise construct inventory of `examples/src/**/*.c` (incl. naming the
   one `switch` and one `float` file), pick Route A or B, and **write the SpimC subset
   definition** (grammar + the declarations-first rule + what's excluded), sized against
   the inventory. Write it up here for a go-ahead.
2. **Subset-conformance pass over the example C**: rewrite the demos into SpimC style
   (declarations hoisted to function tops, excluded constructs replaced), one demo per
   commit, goldens proving behavior unchanged. This lands value even before the compiler
   exists — the C reads more uniformly against its asm — and every rewritten demo is a
   ready-made compiler test case.
3. Build the compiler to pass helloworld end-to-end through the golden harness; then
   widen construct-by-construct in curriculum order.
4. Stage-2 self-host per the chosen route (the compiler source itself must be SpimC from
   day one).

## Relation to other tasks

- `tasks/archive/2026/12/22/multi-file-load.md` / `tasks/archive/2026/09/02/libstr.md` —
  provides the runtime-library linking model the compiler's output relies on.
- [`timing-model.md`](timing-model.md) — a compiled-vs-hand-written demo comparison
  becomes a nice performance lesson once both exist.
- `pgu/` — the book builds up exactly the C→asm mental model the student needs before
  attempting this; this task is the capstone after it.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-22)

The construct inventory above is from 2026-07-07 and is stale (for example,
`for (int …)` declarations are down from 37 sites to 1); it is refreshed first.

0. Route B: the compiler is written in SpimC first, verified natively with clang, then
   hand-translated to asm.
1. `++`/`--` in statement position only.
2. Compound assignment (`+=` family) is supported; ternaries are rewritten to if/else.
3. `unsigned int` is supported (cksum's CRC): one flag on the symbol choosing
   `srl`/`sltu`.
4. v1 compiles the stdin demos; the `argv` demos come in v2.
5. It lives in `examples/src/lang/spimcc/`, next to `calc` and `forth`.
6. Codegen: everything on the stack, one fixed template per construct, no register
   allocation.
7. The compiler's output follows the teaching style of
   `tasks/reference/mips-asm-teaching-style.md`: a SYMBOL TABLE per procedure, the
   SYMBOL TABLE (global) block, and a `-.`/`|`/`-'` bracket around each C statement's
   instructions, so it can be compared line by line with the hand-written demos.
8. Tonight's scope: refresh the inventory, write the SpimC subset definition, the
   subset-conformance pass over the example C (one demo per commit, goldens proving
   behaviour unchanged), then build the compiler through as many demos as the night
   allows, in curriculum order. Stage 2 (self-hosting) is a later session.
9. The maintainer's note: while working, look at all of the examples to decide on ways
   of writing the example C that make the compiler easier to write; the conformance pass
   is where those choices are applied, each recorded in the SpimC definition.

## Progress (2026-12-22 overnight batch)

- **Inventory and SpimC.** The construct inventory above was refreshed from clang's AST
  (`tasks/adhoc/mini-c-compiler/inventory.py`), and SpimC is defined in
  `tasks/reference/spimc-subset.md`: the language, what it leaves out, five conformance
  rules for the example C, and the demos kept outside it on purpose (`increment-ints`,
  the floating-point rungs, the function-pointer library demos). Two choices went
  against the 2026-07-07 plan, each recorded there: `do ... while` stays in SpimC
  (`print-out-ascii` is about that loop, and it is the easiest loop to translate), and
  function prototypes are allowed (the compiler's own source needs forward calls).
- **Conformance pass, started.** `bubble-sort`, `rpn-1-stack` and `rpn-2-ops` were
  rewritten to rule 2 (`++`/`--` as statements), one commit each, asm brackets split to
  match; goldens, canonical runs and documented commands unchanged.
- **The compiler**, `examples/src/lang/spimcc/spimcc.c` (about 2,200 lines after
  clang-format), written in SpimC: a one-pass recursive-descent translator in Crenshaw's
  style. Every expression leaves its value in `$t0`, a binary operator pushes its left
  operand, every local has a `-N($fp)` slot laid out from the declarations, and a `for`
  step is compiled after the body by moving the lexer back to it. The output has a
  SYMBOL TABLE per routine, the global table, and a `-.`/`|`/`-'` bracket around each C
  statement's instructions, with the statement's source text on the first line. The
  `io.h`/`os.h` calls become the demos' syscalls; other calls are `jal`. meson builds it
  (`spimcc`, not installed) and the meson test `spimcc` runs
  `examples/src/lang/spimcc/test-spimcc.sh`.
- **Demos compiled**, each matching its hand-written asm's output and exit status under
  spimulator: `exit`, `helloworld`, `print1through10`, `clear`, `tr`, `rot13`,
  `commaAndPeriodCounter`, `print-out-ascii`. `increment-ints` is refused with a
  line-numbered error.
- **It compiles itself.** `spimcc` compiles `spimcc.c`; that output, run under
  spimulator (`-ldata 8000000`, with `lib/libstr/libstr.asm` loaded first), compiles
  each demo above and `spimcc.c` itself to the same assembly as the native build: a
  fixed point (`test-spimcc.sh ... --self-host`, about two minutes). This is the
  "compile it with itself" route of stage 2, reached early because the compiler was
  written in SpimC from the start; the hand translation that decision 0 chose for the
  asm original is still to do.
- **Found on the way:** spimulator assembles `.asciiz "\\n"` as a backslash and a
  newline (`tasks/asciiz-backslash-escape.md`, proposed); `spimcc` writes a string
  holding a backslash as a `.byte` list, which works either way.

## Stopped here, and the next step

Stopped after the eight demos above and the self-host check, 2026-12-22. Next, in this
order:

1. **Widen the compiler to the next stdin demos in curriculum order**:
   `bubble-sort-1-fixed` (file-scope `int` array with an initializer, a function with
   parameters, `int *`), `head-1-count`, `rpn-1-stack`, `rpn-2-ops`, `calc-2-addsub`,
   `calc-4-parens`, `calc-5-neg`, `strings`, `get-char-from-user`, `cksum-1-stdin`
   (`unsigned int`, the 256-entry table, shifts), `nologin`. For each: add it to the
   `cases` list in `examples/src/lang/spimcc/test-spimcc.sh`, run
   `meson test -C builddir spimcc` in the container, fix what fails. Untested so far:
   calls to functions with parameters, pointers and arrays in expressions, `unsigned`,
   `%`, shifts, `break`/`continue`, `for`, file-scope initializers,
   `read_int_from_stdin` (not yet a builtin; its syscall is 5 with the status in `$a3`).
2. **Continue the conformance pass** (one demo per commit, goldens unchanged, asm
   brackets updated): rule 2 in `rpn-3-float`, `rpn`, `rpn-eval`, `rpn-eval-test`,
   `calc-eval`, `tee`, `tee-dynamic`, `cksum-core`, `comm`, `base64`, `cut`, `tac`,
   `tail`, `tail-dynamic`, `uniq` (the `x[n++] = c` sites listed by
   `git grep -nE '\[[a-z_]+(\+\+|--)\]'`); rule 1 (`?:`) in `tee`, `tee-dynamic`, `cat`,
   `cp`, `str-demo`, `base64`, `tail`, `tail-dynamic`; rule 3 in `binary-search`, `seq`,
   `fibonacci`; rule 4 (`static` locals) in `tee`, `tee-dynamic`, `cat`, `cksum`,
   `cksum-core`, `cp`; rule 5 in the `*-test` demos' `sizeof` counts.
3. **v2, the argv demos** (decision 4): `int my_main(int argc, char **argv)` and
   `char **` indexing, then the curriculum's argv demos.
4. **Stage 2, the hand translation** of `spimcc.c` to a teaching-style `spimcc.asm`,
   function by function (decision 0), with the self-compiled output as a reference.
   Making the output less verbose (no push/pop around a constant operand) is optional
   and would change every compiled demo's text, not its behaviour.
