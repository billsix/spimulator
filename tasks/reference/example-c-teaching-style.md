# Example C is written for C→asm legibility, not modern-C style

**Reference document** — read before modernizing, reformatting, or "cleaning up" any C
under `examples/` or `pgu/`, and before writing a new paired demo. States a deliberate
opt-out, not an oversight. Update in place. (Written 2026-10-16 — William Emerison Six
<billsix@gmail.com> — when the simulator-core modernization was scoped to
`src/`+`include/` only.)

## The rule

The teaching C — every `examples/src/**/*.c` and the C under `pgu/` — is a **paired C +
MIPS-asm demo**: a student reads the `.c` next to the compiler's generated assembly (and
next to the hand-written `.asm` port) to learn how a high-level construct becomes
machine code. That purpose, not modern-C style, is the contract. **Do not apply the
shared C coding standard
(`github.com/billsix/runClaudeInContainer:tasks/reference/coding-standards/c-coding-standard.md`)
to this code.** Modernization is scoped to the simulator core (`src/`+`include/`).

The correctness bar here is the examples test suite (`examples/tests/run-demo.sh`, which
diffs both the native C binary and the asm-under-spim against a pinned golden). The
*style* bar is: a student can trace each line of C to the asm it produces.

## Why — "good modern C" and "legible codegen" pull apart

Most idioms the standard calls good actively obscure the C→asm mapping a demo exists to
show:

- **Declare all locals at the top of the function** — do NOT declare-at-first-use here.
  A block of declarations at the top mirrors how the compiler reserves the stack frame
  in the prologue, so a student can line each local up with its frame slot
  (`addi $sp, $sp, -N` and the offsets off `$sp`). Declare-at-first-use scatters the
  frame across the body and breaks that correspondence. That includes a loop variable
  (`int32_t i;` in the top block, then `for (i = 0; …)`, never `for (int32_t i = 0; …)`)
  and a variable declared inside a nested block. This is the canonical case and the
  reason this doc exists. (Loop-variable clause: William Emerison Six
  <billsix@gmail.com>, 2026-12-04; applied to every example by
  `tasks/archive/2026/12/10/examples-declarations-at-top-and-simple-conditions.md`, the
  musl-derived `lib/libstdlib` and `lib/libstr` excepted.)
- **Keep the control flow flat and explicit** — a plain `for`/`while`/`if` maps to
  visible branches and labels. Helper extraction, early-return restructuring, and clever
  expressions move or hide the codegen the demo is tracing.
- **One operation per step in a compound condition.** A condition with more than one
  `&&`/`||`, or a `!` over a parenthesized one, is split into named variables, each one
  comparison or one `&&`/`||` of two values (`is_space = c == ' ';` …
  `is_whitespace = space_or_newline || tab_or_return;`), and the `if`/`while` tests the
  last one. Each line is then one `seq`/`sge`/ `sle`/`and`/`or` in the `.asm`. Where
  `&&` short-circuit guards a read (`argv[1][1]` only once `argv[1][0] == '-'`; `lo`
  only once `parse_range` succeeded), the guarded step stays inside a nested `if` on the
  guard, and a flag (`open_file`, `range_ok`) carries the result. A single comparison or
  one `&&` of two comparisons (`c >= '0' && c <= '9'`) stays as it is. (William Emerison
  Six <billsix@gmail.com>, 2026-12-02; applied to the RPN and calc ladders, `read-int.c`
  and the argv checks of the fileio/transforms demos. The `libstr-demo` assertion lines
  and the musl-derived `libstr` were left as written.) A comparison operand that is a
  computation is split out the same way: the computation goes into a named variable
  first (`remainder = i % 15; if (remainder == 0)`, `next = numbers[j + 1]`), while a
  name, a constant, a plain array element (`numbers[j]`, `argv[1][0]`) or a plain
  dereference (`*string`) stays as an operand (William Emerison Six <billsix@gmail.com>,
  2026-12-04). A bound that is a constant expression (`INPUT_MAX - 1`, a macro cast)
  stays too. When the computation is part of a loop's test (`d * d <= n`, a read in the
  condition), the loop becomes `while (1)` with the computation and an `if (…) break;`
  at the top of its body, the shape the asm already has: input loops read as
  `n = os_read(fd, &c, 1); if (n <= 0) break;`. Record:
  `tasks/archive/2026/12/10/examples-split-computed-comparison-operands.md`.
- **An integer type says its size** (William Emerison Six <billsix@gmail.com>,
  2026-12-24): `int32_t`, `uint32_t`, `uint8_t`, and so on, because `lw`, `lh` and `lb`
  move 32, 16 and 8 bits, and `sltu` or `srl` depends on the sign. `io.h` and `os.h`
  bring in `<stdint.h>`. The rules:
  - Text is `char`, the type of a string literal; `uint8_t` is for bytes that are not
    text (`cksum`'s buffer, `sieve`'s flags).
  - A counter or an index is `int32_t`, not `size_t`: a loop that counts down to 0 needs
    a number that can go below it. `size_t` is for a length passed to `os_read`,
    `os_write` or `os_brk`.
  - What C fixes stays: `int my_main(int argc, char **argv)`, the standard functions in
    `lib/`, and a function passed to one of them (`int (*compare)(const void *, …)`).
  - `os.h` keeps `long` inside each wrapper for a value that fills a register of the
    machine it is built for; what the wrapper takes and returns is sized.
- **Avoid idioms with no obvious asm shadow** — heavy `const`, designated /
  compound-literal initializers, `typeof`/`auto`, and `_Generic` either compile away or
  complicate the mapping without teaching anything about the machine. Leave them out.
- **Match the asm port and the native build.** The `.c` and its `.asm` sibling are meant
  to read as one lesson, and the C is also compiled freestanding (`-nostdlib`, `-O0`,
  own `_start`); keep the C simple enough that `-O0` output stays a faithful
  line-by-line image of the source.
- **Keep it inside the subset the course's own compiler parses.** The example C is the
  input of `tasks/archive/2026/12/24/mini-c-compiler.md`, a small C compiler the
  students write that targets spim, which only has to accept the constructs the examples
  use. Every construct a demo adds is one more the compiler must parse, so a new demo
  uses only what the others already use (today: no `struct`, `typedef`, `enum` or
  `goto`; declarations first). (William Emerison Six <billsix@gmail.com>, 2026-11-14.)

## Only what the assembly has

A demo's C uses a construct only if its assembly has the same thing in the same form
(William Emerison Six <billsix@gmail.com>, 2026-12-22). What was found, where, and the
exceptions: `tasks/reference/example-c-assembly-mismatches.md`.

- **A string is a named array at file scope,** never a literal in an expression:
  `const char usageMsg[] = "usage: tee FILE...\n";`, then `print_string(usageMsg);`. The
  assembly puts the bytes under a label in `.data` and loads the address. **Use the
  assembly's label as the name**, its spelling included, so that one search finds both.
- **Never write `static`.** The keyword will only confuse a new reader (William Emerison
  Six <billsix@gmail.com>, 2026-12-23). A buffer that must be in `.data` is declared at
  file scope, where the assembly has its label; a local would be on the stack. Two files
  linked into one program then need different names. The one exception is `os.h`'s
  `static inline` wrappers, which every file of a program includes.
- **No `?:`;** write the `if` and `else` the assembly branches to.
- **`++`, `--` and `=` are statements,** not values: `stack[depth] = value;` then
  `depth++;`.
- **`sizeof` is the exception: keep the calculation.** Write `sizeof(buf)` and
  `sizeof(cases) / sizeof(cases[0])`, not the number they come to. The assembly has only
  the number, so its comment shows the calculation beside it (William Emerison Six
  <billsix@gmail.com>, 2026-12-23).
- **No `switch` and no `enum`:** an `if` / `else if` chain in the assembly's order, and
  a `#define` for each constant.
- **One variable per slot.** Two loops share a variable only if the assembly's loops
  share a slot.

This is the `c-modernization-sweep.md` principle ("opt out in place where the obvious
fix destroys something valuable") applied at the whole-subtree level: the valuable thing
is the C→asm pedagogy.

## What still applies

Legibility is not an excuse for defects. Real bugs, UB the sanitizer gate would catch,
and comment/code drift are still worth fixing — but behavior- and shape-preservingly,
the same way `c-modernization-sweep.md` treats a deliberate teaching artifact. The
inherited-idiosyncrasies audit already found the demo/book layers clean
(`tasks/reference/inherited-idiosyncrasies.md`: argc/argv legitimate, byte buffers
already unsigned, no K&R residue), so there is little to do here anyway.

## Every demo documents how to build and run it

Each teaching `.c` under `examples/src/` (not the IO helpers, the three library sources
or the template) carries a BUILD AND RUN comment block just before its first `#include`:

```c
/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o echo echo.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./echo hello world
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f echo.asm hello world
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f echo.asm hello world
 */
/* clang-format on */
```

- The compile line is **one self-contained command**: no Makefile, no environment
  variable; it names exactly the helper and library sources the demo links (its
  undefined symbols, followed transitively), the `-I` directories it needs, `-g`,
  `-std=gnu23` and `-nostdlib` (each demo has its own `_start`). `-g` is there so that
  the program it makes can be stepped in gdb or lldb;
  `examples/tests/check-debugging.sh` tests that.
- A demo whose assembly comes in numbered versions (`NAME-1.asm`, `NAME-2.asm`) lists
  one spimulator line per version; library demos load the library `.asm` files first, in
  the order `examples/tests/run-demo.sh` uses, and so does a demo that calls a shared
  helper (`-f ../../string-to-int.asm` for `parse_int`; the asm style guide's "Shared
  leaf helpers"). A version whose run is not meant to match the C says why in a note
  under its line.
- After the spimulator line(s), each finished port of the engine (`port/README.md`)
  repeats them with its own command (`spimulator-python`), under "the same assembly, in
  the Python port:" ("the same assembly versions" when there are several); a new port
  adds its block when its task reaches the examples step
  (`tasks/reference/engine-ports-design.md`).
- The `clang-format off/on` guards are required: `format.sh` reformats every `.c` on
  shell exit, and clang-format's comment reflow would split the one-line command.
- `tools/check_example_commands.py` runs the documented lines verbatim from each demo's
  directory (in a scratch copy) and requires the compile to succeed and every spimulator
  run to print the same stdout and exit status as the native run; a `spimulator-NAME`
  line runs the port named by `--port NAME=PATH`, and is skipped (with a count in the
  summary) without it. Versions that differ on purpose are listed, with the reason, in
  its `DIFFERS_ON_PURPOSE`. It runs as the `documented-commands` test of the examples
  meson suite (about a second), and with `--port` as each port's `<name>-documented`
  test (`port/meson.build`). A new demo needs the block, or the test fails to find it.

## Cross-links

- `github.com/billsix/runClaudeInContainer:tasks/reference/coding-standards/c-coding-standard.md`
  — the standard this subtree is exempt from (applies to `src/`+`include/`).
- `github.com/billsix/runClaudeInContainer:tasks/reference/c-modernization-sweep.md` —
  the opt-out-in-place principle this specializes.
- `tasks/reference/mips-fpu-and-float-demos.md` — how to author a floating-point demo
  (the C↔asm byte-matching technique).
- `examples/READING-ORDER.md`, `examples/TEACHING-ASSEMBLER-INTERNALS.md` — the
  student-facing curriculum and the assembler-internals tour.
