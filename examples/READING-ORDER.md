# Reading order

The recommended order to read the demos for someone learning MIPS assembly who already
knows the algorithms from a high-level language (Java, Python, etc).

**Filesystem layout is by topic, not by reading order.** Demos live in eight topic
folders under `src/`:

| Folder | Contents |
| -- | -- |
| `intro/` | smallest possible programs (Part 0–1 below) |
| `algorithms/` | familiar algorithms in asm (Part 2 + binary-search) |
| `transforms/` | stdin → stdout transforms (Parts 3 + Unix toolchest filters) |
| `fileio/` | open/close/read/write (Part 4 + Unix toolchest file demos) |
| `arguments/` | argv handling, atoi (Part 5 + Unix toolchest argv demos) |
| `recursion/` | per-call stack frames (Part 6) |
| `lang/` | language implementations: the calculators and the Forth ladder (Part 8) |
| `extras/` | off-curriculum demos |

The Parts below give the engagement-first reading sequence across those topics. See
[`tasks/PLAN-curriculum-order.md`](../tasks/archive/2026/05/23/PLAN-curriculum-order.md)
for the rationale.

Once you've worked through enough demos to be comfortable writing MIPS, see
[`TEACHING-ASSEMBLER-INTERNALS.md`](TEACHING-ASSEMBLER-INTERNALS.md) for a tour of
spim's four teaching surfaces (`-print-ast`, `-show-expansion`, `-listing`, `-explain`)
that let you see what each layer of the assembler does.

## How to use this list

Each entry is a `<demo-name>` directory under one of the topic folders. Inside each
you'll find a `<demo-name>.c` (the C version, closer to a Java program with pointers)
and a `<demo-name>.asm` (the MIPS port). Read the C first, then the asm — the asm's
header comment block references the C source line by line.

A few demos that show a bug-and-fix pair (or a longhand / idiomatic pair) have two asm
variants per single C source: `<demo-name>-1.asm` and `<demo-name>-2.asm`.

To run a demo on the asm side (paths relative to /spimulator root):

```sh
spimulator -f examples/src/<topic>/<demo-name>/<demo-name>.asm   # plus any argv it takes
```

To run the C side natively (Linux):

```sh
cd examples/src && meson compile -C builddir
./builddir/<demo-name>                          # plus any argv
```

## Comparing the C compiler's translation

Every demo's C source is also compiled to a clean assembly listing — `<demo>.s` —
sitting **right next to** `<demo>.c` and the hand-written `<demo>.asm`, so you can read
all three vocabularies in one directory:

- `<demo>.c` — the freestanding C.
- `<demo>.asm` — the hand-written MIPS for spim (the lesson).
- `<demo>.s` — the compiler's translation of the C to your **host's native** assembly
  (x86_64, AArch64, …), annotated with C-source line numbers and variable names
  (`-fverbose-asm`).

For example, on an x86_64 host `intro/helloworld/helloworld.s` shows the native x86-64
the compiler generated from `helloworld.c`, while `helloworld.asm` beside it is the
hand-written MIPS that runs on spim.

That same `<demo>.s` is also assembled and linked into a runnable native executable at
`examples/src/bin/<demo>` — so the assembly you just read is literally what runs (the
same `.c -> .s -> executable` flow as /pgu). These are freestanding (`-nostdlib`, own
`_start`, kernel via `os.h`), independent of spim.

In the container all of this is already generated. To (re)generate it yourself:

```
make -C examples/src            # listings (<demo>.s) + executables (bin/<demo>)
make -C examples/src listings   # just the readable .s, beside each .c
make -C examples/src executables# just the runnable bin/<demo>
make -C examples/src clean      # remove all of it
./examples/src/bin/helloworld   # run one
```

(The MIPS side is unchanged: `<demo>.asm` is the hand-written MIPS that runs under spim;
the meson build assembles and golden-tests it.)

## Stepping the C in a debugger

`examples/src/bin-debug/<demo>` is each demo built for a debugger. `make shell` builds
them all; elsewhere, run `make -C examples/src debug`. The build command in a demo's own
header comment works too: it has `-g`.

```
[CONTAINER] gdb examples/src/bin-debug/fibonacci
(gdb) break my_main             # or: break _start
(gdb) run
(gdb) next
(gdb) info locals
```

**Break on `my_main` if the demo defines it, and on `_start` if it does not**
(`helloworld`, for one). A demo with a `my_main` gets its `_start` from `crt0.h`, which
is assembly, so there is no C to step there. In lldb the commands are
`breakpoint set --name my_main`, `run`, `next` and `frame variable`.

## Real-Unix argv convention

The filter demos (`wc`, `head`, `rev`, `expand`, `cat`, `cksum`) follow the standard
Unix argv shape:

```sh
demo                    # reads stdin
demo -                  # reads stdin (explicit dash)
demo FILE               # opens FILE and reads it
```

`head` also accepts `-n N` before any filename. The pure stdin-filter demos `tr` and
`rot13` take no file argument — real `tr` doesn't either.

______________________________________________________________________

## Part 0 — The smallest possible program (1 demo)

0. **`exit`** — set a status code, exit, observe it via `echo $?`. The whole syscall
   mechanism on its smallest working example: `$v0` holds the syscall number, `$a0..$a3`
   hold arguments, `syscall` transfers control to the kernel. Reads as a direct port of
   Programming from the Ground Up's first program, retargeted to MIPS + spim. Also
   doubles as the canonical reference for "why every other demo sets `$v0` before its
   final `jr $ra`" — see the demo's header comment block.

## Part 1 — First contact (5 demos)

The minimum syntax to read any of the rest.

1. **`helloworld`** — the simplest possible program that produces output; one print +
   one exit.
2. **`print1through10`** — `li`, `addi`, a branch loop.
3. **`increment-ints`** — multiple `$t`-regs, integer ops.
4. **`clear`** — ANSI escape bytes; immediate visual reward.
5. **`yes`** — the tightest possible loop.

## Part 2 — Algorithms you already know (4 demos, no argv yet)

Familiar algorithms in asm. Each one introduces a new MIPS concept on territory you walk
in confident about.

6. **`fizzbuzz [N]`** — modulo (`div`/`mfhi`), multi-way branching; N from argv (default
   100), read by `parse_int` from the shared `examples/src/string-to-int.asm`: the first
   demo that loads a second `.asm` with `-f` (`factorial`, 20, walks through the same
   routine as its private `atoi`).
7. **`bubble-sort`** — reads ints from stdin (syscall 5 + `$a3` EOF flag); nested loops,
   in-place swap. *Ladder (tasks/reference/incremental-example-decomposition.md):*
   `bubble-sort-1-fixed` (sort a fixed array — the algorithm alone) → this (add reading
   ints from stdin). *Extra version:* `bubble-sort-dynamic` drops the 256-number cap:
   its array starts at the break and grows by one int per number read (`os_brk` in C,
   syscall 9 `sbrk` in the asm), the growing counterpart of `sieve`'s one-shot `brk`.
   *Unit tests:* `bubble-sort-core-test` drives the already-pure
   `bubble_sort(int32_t*, int32_t)` over a hardcoded array battery (unsorted, sorted,
   reversed, duplicates, single, empty, negatives) with no stdin, printing
   `<input> => <sorted>` (golden-pinned).
8. **`pascals-triangle [N]`** — in-place right-to-left row update; N from argv (default
   10).
9. **`sieve [N]`** — byte-granular `lb`/`sb`; **sbrk (syscall 9)** for the dynamic flag
   array.

## Part 3 — Unix filters (6 demos)

Recognisable command-line tools. Each demo accepts either stdin (bare or `-`) or a
filename, except the pure filter forms (13/14) which take no file arg.

10. **`wc`** — byte + line counters; stdin or file.
11. **`head`** — `-n N` flag + stdin or file (subsumes the old `head-file` variant).
    *Ladder (tasks/reference/incremental-example-decomposition.md):* `head-1-count` (the
    fixed-N stdin filter alone) → this (add argv: the `-n` flag + a FILE).
12. **`rev`** — line buffer + reverse walk; stdin or file.
13. **`tr`** *(sidebar)* — uppercase byte transform; pure stdin filter (matches real
    `tr`).
14. **`rot13`** — byte transform with modular wraparound; pure stdin filter;
    self-inverse.
15. **`expand`** — tab-expansion column counter; stdin or file.

## Part 4 — Files (3 demos)

16. **`cat`** — block I/O via syscall 14/15; stdin or file (subsumes the old `cat-file`
    variant).
17. **`nologin`** — first `open`/`close`; hardcoded path (`/etc/nologin.txt`) — the
    demo's lesson is the open/close pattern, not argv parsing.
18. **`cksum`** — `$s*` save discipline, 256-entry lookup table, bitwise ops, the shared
    `print_uint` (`examples/src/print-uint.asm`, loaded with `-f`); stdin or file
    (prints filename column in file mode, like real `cksum`). *Ladder
    (tasks/reference/incremental-example-decomposition.md):* `cksum-1-stdin` (the CRC32
    algorithm over stdin alone) → this (add reading from a named FILE + the filename
    output column). *I/O-separated variant:* `cksum-core` factors the CRC into a pure
    `unsigned int cksum_of(const unsigned char*, unsigned int)` (my_main slurps stdin,
    shares cksum's golden), and `cksum-core-test` runs it over a hardcoded battery of
    byte buffers with no stdin, printing `<label> => <crc> <count>` (golden-pinned,
    oracle = system `cksum`) — the same algorithm/I/O split as `calc-eval`/`rpn-eval`.

## Part 5 — argv: taking inputs from the command line (5 demos)

19. **`echo`** — argv walk; no atoi. Just establishes the crt0.h shim and `$a0=argc`,
    `$a1=argv` at entry.
20. **`factorial`** — argv + `atoi` as a private subroutine.
21. **`gcd`** — two `parse_int` calls back-to-back, into the shared
    `examples/src/string-to-int.asm`; argv parked in a stack slot across them.
22. **`binary-search TARGET`** — linear + binary search variants; target from argv,
    sorted ints from stdin.
23. **`tee`** — variable argc, fd array in the stack frame, per-block fan-out write.
    *Extra version:* `tee-dynamic` drops the 8-file cap: one sbrk of `argc - 1` ints
    holds the fd list.

## Part 6 — Stack frames and recursion (4 demos)

The deepest material. State that can't live in `$s*` because each recursive invocation
would overwrite the same register.

24. **`get-char-from-user`** — read both variants:
    - **`-1.asm`** is intentionally misaligned (the bug);
    - **`-2.asm`** is the fix (word-aligned frame). Both share the same C source.
25. **`fibonacci`** — first per-call stack frame; iter vs rec in one demo.
26. **`hanoi`** — per-call frame with FOUR saved args.
27. **`queens [N]`** — N-queens via backtracking; `col` loop counter is stack-resident
    because each recursive call has its own. Default N=8 (92 solutions); cap N=12.

## Part 7 — Unix toolchest (12 demos)

A wider practice set, inspired by sbase/ubase. Read any of these after Part 6 in any
order — none introduces a brand-new register-class concept, but each takes a real Unix
tool's job and forces you to think about a specific asm pattern.

28. **`seq M N`** — two atois, signed-aware ascending or descending walk. Print-uint vs.
    print-int distinction.
29. **`touch FILE`** — `os_open` with `O_CREAT|O_WRONLY`; the demo whose body is
    essentially just the syscall.
30. **`factor N`** — trial division up to √N (well, up to `i*i <= n`); print_uint
    sequence with space-separated output.
31. **`cp SRC DST`** — two fds open simultaneously (read + write); block-loop copy via
    syscall 14/15.
32. **`uniq`** — adjacent-duplicate filter; needs a persistent "previous line" buffer in
    `.data`.
33. **`nl`** — per-line counter; print_uint + tab + line.
34. **`cut -c N-M`** — column extractor; `-c` flag parse
    - the substring offsets into each line.
35. **`od -c`** — 16-byte rows with leading 7-digit octal offset; per-byte
    printable/escape/octal dispatch.
36. **`tac`** — **incremental sbrk** for an unbounded input buffer; reverse-walk on the
    saved bytes. The curriculum's first taste of "grow the heap as you go".
37. **`tail -n N`** — ring buffer of the last N lines; end-relative output. *Extra
    version:* `tail-dynamic` drops the 64-line cap: it allocates the ring with one sbrk
    once N is known, and finds slot s at `ring + s * LINEMAX`.
38. **`comm A B`** — two files open for reading simultaneously; line-by-line merge.
39. **`base64`** — bit-twiddling across three-byte input triples to produce four 6-bit
    indices; column wrap.
40. **`strings`** — two-phase run detector: hold back the first 4 bytes of a candidate
    printable run, then stream once it qualifies. Unbounded runs, no line buffer.

## Part 8 — The FPU: floating point, the operand stack, and a parser (3 demos)

The first demos to compute with **real numbers** rather than integers. They introduce
the floating-point coprocessor — the `$f0..$f31` register file, `cvt.d.w` (int →
double), `add.d`/`sub.d`/`mul.d`/ `div.d`, and `trunc.w.d` (double → integer digits).
Read them after Part 6: rpn's evaluation stack is the real `$sp` stack, and calc-sdt's
recursive-descent parser leans on the push/pop frame discipline the recursion demos
taught.

41. **`rpn`** — a `dc`-flavored floating-point reverse-Polish calculator.
    Whitespace-separated tokens on stdin: a number is pushed, an operator (`+ - * /`)
    pops two and pushes the result, and EOF prints the top of stack. The operand stack
    IS the MIPS `$sp` stack (push = `addi $sp,-8` + `sdc1`; pop = `ldc1` +
    `addi $sp,8`), and an `atof`-style tokenizer builds each double from its digits. The
    gentle (postfix, no precedence) step before the infix calculator.

    **Incremental ladder — read these FIRST if rpn is your first stack machine.** rpn
    stacks several ideas at once, so a gentler on-ramp builds it one concept per step;
    each rung is a runnable, golden-tested demo beside this one (the ladder method is in
    `../tasks/reference/incremental-example-decomposition.md`):

    - 41a. **`rpn-1-stack`** — push whitespace-separated integers, print the top.
    - 41b. **`rpn-2-ops`** — the four operators (pop two, apply, push), integer.
    - 41c. **`rpn-3-float`** — the FPU: doubles + decimals (so `/` yields `0.333333`).

    rpn-3-float plus error handling (under/overflow, bad input, empty) IS this rpn — the
    destination of the ladder.

    **I/O-separated variant: `rpn-eval`** — the same calculator and output, but the
    algorithm is split from the I/O: the core is a pure `double eval(const char* expr)`
    over an input buffer (it reports an error in a `status` instead of printing one),
    and `my_main` slurps stdin, calls it, and prints. Shares rpn's golden; shows the
    evaluator as a reusable, testable pure function. **Its unit tests are
    `rpn-eval-test`** — it drives `eval()` over a hardcoded battery of RPN expressions
    with no stdin, printing `<expr> => <result>` (golden-pinned): the payoff of making
    the evaluator depend on a character array instead of I/O. The infix calculator has
    the same pair (`calc-eval` / `calc-eval-test`, #42).

42. **`calc-sdt`** — a TI-83-style **infix** calculator by syntax-directed translation:
    a recursive-descent parser that *evaluates while parsing* (no tree), one expression
    per line. `expr → term → factor → ( expr )` is **mutually recursive**, so the asm
    holds each operand on the stack across a recursive call — the recursion chapter's
    frame discipline with a real payload. Precedence and associativity fall out of the
    grammar layering; unary minus, parentheses, and per-line error recovery are handled.
    This is the SDT technique the mini C compiler will use; the tree-building companion
    is calc-tree (#43).

    **Incremental ladder — read these FIRST if calc-sdt is your first parser.** calc-sdt
    stacks several ideas at once, so a gentler on-ramp builds it one concept per step;
    each rung is a runnable, golden-tested demo beside this one (see
    `../tasks/reference/calc-incremental-versions.md`):

    - 42a. **`calc-1-numbers`** — read & print one whole integer per line.
    - 42b. **`calc-2-addsub`** — integer `+`/`-`, left to right.
    - 42c. **`calc-3-muldiv`** — integer `*`/`/`, precedence by grammar layering.
    - 42d. **`calc-4-parens`** — parentheses (mutual recursion `expr`↔`factor`).
    - 42e. **`calc-5-neg`** — unary minus / negative integers.
    - 42f. **`calc-6-float`** — the FPU: doubles + decimals (so `/` yields `2.5`).

    calc-6-float plus intra-line whitespace and per-line error recovery IS this calc-sdt
    — the destination of the ladder.

    **I/O-separated variant: `calc-eval`** — the same calculator and output, but the
    algorithm is split from the I/O: the core is a pure `double eval(const char* expr)`
    over a line buffer, and `my_main` does the reading/printing. Shares calc-sdt's
    golden; shows the parser as a reusable, testable pure function (the shape the mini C
    compiler's front end needs). **Its unit tests are `calc-eval-test`** — it drives
    `eval()` over a hardcoded battery of expressions with no stdin, printing
    `<expr> => <result>` (golden- pinned): the direct payoff of making
    `parse_factor`/`parse_term`/`parse_sum_of_terms` depend on a character array instead
    of I/O.

43. **`calc-tree`** — the SAME language and grammar as calc-sdt, but the parser *builds
    an abstract syntax tree* and a SEPARATE recursive walker (`eval`) evaluates it — so
    nothing is computed until the whole line is parsed. It shares calc-sdt's golden,
    proving the two architectures produce byte-identical output; the student diffs the
    sources to see exactly what a tree buys (a second pass, a reusable structure) and
    costs (node allocation). Nodes (NUM / BINOP / NEG — unary minus is its own node) are
    **bump-allocated off the program break** with `sbrk` (syscall 9) and never freed:
    the "allocate, never free" heap lesson the mini C compiler will reuse. The C side
    mirrors the asm's manual bump allocator (`os_brk`), and `eval` recurses with the
    same $ra/frame discipline, saving the left operand across the right subtree's
    evaluation.

    **The Forth ladder — read it after calc-tree.** A Forth interpreter in spim
    assembly, porting the design of Richard W.M. Jones's public-domain jonesforth, built
    in nine rungs under `src/lang/forth/`, one idea each. Unlike the rest of the
    curriculum these are **asm only** (there is no C twin: a threaded interpreter has no
    natural C shape), and they are exempt from the stack-visible style: each file's
    header gives a register map (IP `$s7`, return stack `$s6`, data stack `$sp`, W
    `$t0`) instead. Every rung is golden-tested; rungs 4 on read Forth from stdin
    (`spimulator -f forth-N-....asm < forth-N-....input`). Spec:
    `../tasks/reference/forth-incremental-versions.md`.

    - 43a. **`forth-1-next`** — threaded code and the inner interpreter, NEXT.
    - 43b. **`forth-2-docol`** — words written in Forth: DOCOL, EXIT, the return stack.
    - 43c. **`forth-3-primitives`** — the primitive set, and BRANCH/0BRANCH loops.
    - 43d. **`forth-4-dictionary`** — headers, FIND, and an outer interpreter.
    - 43e. **`forth-5-numbers`** — NUMBER and BASE: an extensible RPN calculator.
    - 43f. **`forth-6-compiling`** — `:` `;` STATE, IMMEDIATE: user-defined words.
    - 43g. **`forth-7-quit`** — jonesforth's QUIT/INTERPRET, PARSE ERROR.
    - 43h. **`forth-8-control`** — IF/ELSE/THEN and loops written in Forth
      (jonesforth.f).
    - 43i. **`forth-9-prelude`** — strings, VARIABLE/CONSTANT/VALUE, CASE, WORDS, SEE.

## Part 9 — Teaching libraries (multi-file linking)

These live under `src/lib/` as `libNAME/` (the library) paired with a `libNAME-demo/` (a
golden-tested exercise of it), adapted from musl libc. Unlike the single-file demos
above, each is *linked* from more than one file: the C demo links the library's `.o`,
and the spim side loads both `.asm` files together
(`spimulator -f libNAME.asm -f NAME-demo.asm`) — the cross-file symbol references
resolve because spim's symbol table accumulates across `-f` files. Read them as "a
library is a bundle of callable leaf/near-leaf functions" once the calling convention
from Parts 5–6 is comfortable.

- **`libctype`** — ASCII classification + case conversion (`isdigit`, `isalpha`,
  `toupper`, …). Every function is a one-line range check; the simplest library, all
  leaves.

44. **`libstr`** — naive `<string.h>` primitives: `strlen`, `strcmp`, `strncmp`,
    `strcpy`, `strncpy`, `strchr`, `memchr`, `memcpy`, `memset`, `memmove`. The payoff
    is seeing the two core shapes side by side: the **NUL-sentinel byte loop**
    (strlen/strcmp/strcpy/strchr are variations on it) and the **count-driven memory
    loop** (memcpy/memset). `memmove`'s copy-direction check (`bltu` on the two
    pointers) is the real bug it exists to prevent — get it wrong and overlapping copies
    scramble bytes. The demo (`str-demo`) runs ~24 hardcoded subcases and prints
    `name=PASS` per line.

- **`libstdlib`** — `atoi`, `abs`/`labs`, `bsearch`, `exit`/ `atexit`. The first library
  with a non-leaf function: `atoi` calls into libctype in a loop, so it saves `$ra` and
  keeps state in `$s*` across the calls.

______________________________________________________________________

## Extras (not in the main reading order)

These exist on disk but the curriculum doesn't include them in the main path. See
`../tasks/archive/2026/05/23/PLAN-curriculum-order.md` for the reasoning.

- **`print-out-ascii`** — signed -128..127 walk. Useful for sign-extension intuition;
  not on the main path because the *task* isn't pedagogically compelling on its own.
- **`commaAndPeriodCounter`** — redundant with `wc` (same multi-counter byte loop shape,
  less recognisable framing).
- **`subrountines`** — longhand and idiomatic stack-based calling convention around
  `mxPlusB`. Subroutine linkage is taught instead via algorithms the student already
  cares about (factorial's own `atoi` in 20, then the shared `parse_int`, `print_uint`
  and `strcmp` the later demos load with `-f`).
- **`testStringsForEquality`** — `str1`/`str2`/`str3` comparison with no recognisable
  hook. The `str_eq` concept reappears in `head` with a real purpose (parsing the `-n`
  flag).

## Quick concept index

Where each MIPS idea first lands in this order:

| MIPS concept | First demo |
| -- | -- |
| `syscall` mechanism + `$v0`/`$a0..$a3` convention | exit |
| exit status + `$?` | exit |
| `.asciiz`, syscall 4 | helloworld |
| `li`, `addi`, branches | print1through10 |
| ANSI escape bytes | clear |
| modulo via `div`/`mfhi` | fizzbuzz |
| nested loops + array swap | bubble-sort |
| right-to-left in-place update | pascals-triangle |
| sbrk (syscall 9) for dynamic memory | sieve |
| `lb`/`sb` byte-granularity access | sieve |
| read_int (syscall 5) + `$a3` EOF flag | bubble-sort |
| argv-with-dash convention | wc |
| stdin byte loop on chosen fd | wc |
| `-n N` flag parsing | head |
| byte-conditional transform | tr / rot13 |
| stream-state counter | expand |
| block I/O (syscall 14/15) | cat |
| open/close (syscall 13/16) | nologin |
| `$s*` callee-save discipline | cksum |
| 256-entry lookup table + bitwise ops | cksum |
| `crt0.h` shim for `my_main(argc, argv)` | echo |
| `atoi` + private subroutine | factorial |
| a shared routine in a second `-f` file | fizzbuzz |
| cross-call `$s*` saves start to matter | gcd |
| `.word` arrays + strided index | binary-search |
| variable argc + fd array + fan-out | tee |
| stack frame + word alignment | get-char-from-user |
| per-call stack frame for recursion | fibonacci |
| per-call frame with multiple args | hanoi |
| backtracking | queens |
| signed print_int vs unsigned print_uint | seq |
| open with O_CREAT | touch |
| two fds open simultaneously | cp |
| persistent "previous" buffer in `.data` | uniq |
| flag parsing + ranged extract | cut |
| row-oriented output + per-byte dispatch | od |
| incremental sbrk for unbounded buffer | tac |
| ring buffer over a stream | tail |
| bit-pack across input bytes | base64 |
| hold-back-then-stream run detection | strings |
| FPU + operand stack (`cvt.d.w`, `sdc1`/`ldc1`) | rpn |
| multi-file library linking (`-f` symbol accumulation) | libctype / libstr |
| NUL-sentinel byte loop (strlen/strcmp/strcpy/strchr) | libstr |
| count-driven memory loop + overlap-aware copy (memcpy/memmove) | libstr |
