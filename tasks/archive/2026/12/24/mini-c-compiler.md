# A mini C compiler for the examples, in C and in MIPS assembly

**Status:** done 2026-12-24 (go-ahead: William Emerison Six <billsix@gmail.com>,
2026-12-22 and 2026-12-23)

**Created:** 2026-07-07

`spimcc` compiles the example programs, as the end of the students' course: one pass, no
syntax tree, about 2,400 lines. It exists twice in `examples/src/lang/spimcc/`:
`spimcc.c`, written in SpimC, the part of C that it compiles
(`tasks/reference/spimc-subset.md`), and `spimcc.asm`, the same program translated to
MIPS by hand. `port/spimcc-haskell/` defines the language.

## Request (William Emerison Six <billsix@gmail.com>, 2026-07-07)

A small C compiler for our own example C, as "the culmination of the student's work", in
SPIM assembly and in C, such that the assembly one can compile the C one. Not full C, no
standard library, no `free`. The first priority was that an undergraduate can understand
it, before generality, speed or faithfulness to C: syntax-directed translation,
declarations at the top of each function, and an example C rewritten to fit the subset.

**The order was turned round** (decision 0): the compiler was written in SpimC first and
checked natively, then translated by hand, as every demo before it was. Writing a lexer,
parser and code generator in assembly first would have had nothing to be compared with.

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
  `examples/src/lang/spimcc/test-spimcc.sh` (now `test_spimcc.py`).
- **Demos compiled**, each matching its hand-written asm's output and exit status under
  spimulator: `exit`, `helloworld`, `print1through10`, `clear`, `tr`, `rot13`,
  `commaAndPeriodCounter`, `print-out-ascii`. `increment-ints` is refused with a
  line-numbered error.
- **It compiles itself.** `spimcc` compiles `spimcc.c`; that output, run under
  spimulator (`-ldata 8000000`, with `lib/libstr/libstr.asm` loaded first), compiles
  each demo above and `spimcc.c` itself to the same assembly as the native build: a
  fixed point (`test_spimcc.py ... --self-host`, about two minutes). This is the
  "compile it with itself" route of stage 2, reached early because the compiler was
  written in SpimC from the start; the hand translation that decision 0 chose came last,
  below.
- **Found on the way:** spimulator assembles `.asciiz "\\n"` as a backslash and a
  newline (`tasks/asciiz-backslash-escape.md`, proposed); `spimcc` writes a string
  holding a backslash as a `.byte` list, which works either way.

## Every demo inside SpimC (2026-12-23)

The compiler was widened to every demo inside SpimC, the `argv` ones included, and the
conformance pass finished (`tasks/archive/2026/12/23/spimcc-against-every-example.md`).
It was then corrected in eight places where it differed from the Haskell definition
(`tasks/archive/2026/12/24/spimcc-differs-from-its-definition.md`) and given the sized
integer types (`tasks/archive/2026/12/24/precise-integer-types.md`), so that it would be
translated once.

## The hand translation (2026-12-24)

- **`spimcc.asm`** has one procedure for each of the 82 C functions, in the C's order,
  in the teaching style of `tasks/reference/mips-asm-teaching-style.md`: every parameter
  and local in a frame slot, a SYMBOL TABLE for each procedure, a bracket for each C
  statement.
- **How it was made:** for each function the agent chose the instructions, registers and
  branches, in a shorthand (`f(a, b)` for loading the arguments and `jal`,
  `? a == b else .label` for a compare and branch). A script then did the clerical work:
  the frame offsets, the tables, the prologues and epilogues, the brackets, and the
  labels of the string literals. The script and the shorthand were removed when this was
  archived; **`spimcc.asm` is the source now, edited by hand**, and a change to
  `spimcc.c` is made there too.
- **What it is checked against:** the native `spimcc`, byte for byte, exit status
  included. `test_spimcc.py` does so for all 78 demos, those that must be refused
  included, and `compare_compilers.py` for its 67 cases at the edges of the language;
  both are in `make image`. With `--self-host` it also compiles `spimcc.c` itself, which
  takes about a minute on the simulator, against three for the assembly that `spimcc`
  writes for itself.
- **So the second stage holds:** the assembly compiler compiles the C compiler, and the
  result is the assembly that the native build writes, which in turn compiles every demo
  to the same text.
- **Found on the way:** spimulator takes a named constant equal to 0 for an undefined
  one (`tasks/named-constant-equal-to-zero.md`), so `spimcc.asm` writes three of the C's
  `#define`s as 0. `tools/check_asm_canonical.py` now accepts simulator flags (`flags:`)
  and expected lines that start with blanks.

Left undone, and optional: making the output of `spimcc` shorter, with no push and pop
around a constant operand. It would change the text of every compiled demo and not what
it does.
