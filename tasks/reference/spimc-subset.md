# SpimC: the C subset the mini C compiler accepts

**Reference document.** Read before writing or changing an example program's C under
`examples/src/`, or the mini C compiler in `examples/src/lang/spimcc/`
(`tasks/archive/2026/12/24/mini-c-compiler.md`). It explains SpimC, the subset of C that
the compiler accepts. **The definition is the Haskell program `port/spimcc-haskell/`**:
`src/Syntax.hs` and `src/Parser.hs` for the syntax, `src/Generate.hs` for the meaning.
This document records each way the example C is written so the compiler stays small.
Defined 2026-12-22 under that task's decisions (William Emerison Six
<billsix@gmail.com>, 2026-12-22), from a clang-AST inventory of the 77 teaching demos
(the table in `tasks/archive/2026/12/24/mini-c-compiler.md`, "Construct inventory").

## Compared with what you know

SpimC is to C what the example asm is to MIPS: the plain part a student has already read
in every demo, and nothing else. It is close to K&R C without `struct`: words, bytes,
pointers, one-dimensional arrays, functions, and the statements `if`, `while`, `for`,
`break`, `continue` and `return`. Every SpimC program is also a C23 program that gcc and
clang compile unchanged, so a demo's native build is the compiler's oracle.

The software ALU follows a different subset, `tasks/reference/teaching-c-subset.md`
(apue's: declare at first use); SpimC keeps the examples' rule of declaring every local
at the top of its function, because the compiler lays out the stack frame from those
declarations before it reads the first statement.

## The language

**A file** is a sequence of:

- **Preprocessor lines.** The compiler skips every line that starts with `#`, except
  `#define NAME INTEGER`, which names a constant, and `#define NAME EXPRESSION`, whose
  expression is compiled again at each use, as one value: with `#define A 1 + 2`,
  `A * 3` is 9, where C gives 7, so put such an expression in parentheses. Both fit on
  one line; a comment may follow. The compiler does not read the headers, so it knows
  their names itself: the functions below, and the constants `STDIN`, `STDOUT`,
  `STDERR`, `OS_O_RDONLY`, `OS_O_WRONLY`, `OS_O_CREAT`, `OS_O_TRUNC`, `true`, `false`
  and `NULL`.
- **File-scope variables**, optionally `const`, optionally initialized: a scalar with a
  constant, an array with a brace list of constants or of arrays' names (a table of
  addresses, each with an optional cast), a `char` array or `const char *` with a string
  literal. An initialized array may be written `[]`, and takes its length from the
  initializer.
- **Functions.** A definition gives each parameter a type and a name; at most four
  parameters (the four argument registers `$a0`..`$a3`). Every routine in the output is
  file-local except `main`.
- **Names.** A function's or a file-scope variable's name becomes a label in the
  assembly, so it cannot be the name of an instruction (`b`, `add`, `move`): the
  assembler reports it, not the compiler.
- **`static` at file scope** is accepted and changes nothing, for C a student brings;
  the examples do not use the word.
- **Function declarations** (a prototype ending in `;`), so a function can call one
  defined further down; the compiler records the name and emits nothing.

**The entry point** is `void _start(void)` (prefixed by `__attribute__((noreturn))`,
which the compiler accepts and ignores) for a stdin program, or
`int my_main(int argc, char **argv)` for an argv program (v2). Either is emitted as the
routine `main`.

**Types.** The examples use the sized names, which say how many bytes `lw`, `lh` or `lb`
moves; the compiler knows them itself, since it reads no header. The plain names are
accepted for C a student brings: `int` and `long` are `int32_t`, `unsigned int` (or
`unsigned` alone) is `uint32_t`, and `unsigned char` is `uint8_t`.

| SpimC type | bytes | notes |
| -- | -: | -- |
| `int32_t` | 4 | the type of a number, and of most expressions |
| `uint32_t`, `size_t` | 4 | divides, shifts right and compares unsigned (`divu`, `srl`, `sltu`) |
| `int16_t`, `uint16_t` | 2 | loaded with `lh` / `lhu`, stored with `sh` |
| `char` | 1 | text; signed, loaded with `lb` |
| `int8_t`, `uint8_t` | 1 | bytes that are not text; loaded with `lb` / `lbu` |
| `T *`, `T **` | 4 | a pointer to any of the above; `void *` only as a parameter |
| `T[N]` | N × size | one dimension; N an integer or a `#define` constant |

`const` is accepted anywhere a type is and changes nothing. A value narrower than 32
bits is widened when it is loaded, so arithmetic is done on 32 bits, as in C; a cast, an
assignment and a `return` keep the bytes that fit.

**Declarations.** Every local is declared at the top of its function body, before the
first statement, one declarator per declaration (`int i;` then `int j;`, not
`int i, j;`). A local may have an initializer, which the compiler emits as the first
statements of the body, in order.

**Statements:** a block `{ ... }`; `if` / `else`; `while`; `do ... while`;
`for (init; test; step)` with each part optional and no declaration in `init`; `break`;
`continue`; `return` with or without a value; and an expression statement, which is one
of:

- an assignment, `lvalue = expression;`
- a compound assignment, `lvalue op= expression;` for `+ - * / % & | ^ << >>`
- `lvalue++;`, `lvalue--;`, `++lvalue;`, `--lvalue;` (also as a `for` step)
- a call, `f(...)`, its value discarded
- `(void)expression;`, which evaluates nothing when the expression is a name (the demos
  use it to mark `argc` or `argv` unused)

**Expressions**, loosest to tightest binding:

| level | operators |
| -- | -- |
| logical or / and | `\|\|`, `&&` (short-circuit) |
| bitwise | `\|`, `^`, `&` |
| equality, relational | `==`, `!=`, `<`, `<=`, `>`, `>=` |
| shift | `<<`, `>>` |
| additive, multiplicative | `+`, `-`, `*`, `/`, `%` |
| unary | `-`, `!`, `~`, `*p`, `&lvalue`, `(type) e`, `sizeof name`, `sizeof name[0]`, `sizeof(type)` |
| postfix | `a[i]`, `f(args)` |
| primary | a name, an integer, a character, a string literal, `( e )` |

Integer literals are decimal, hexadecimal or octal, and always `int32_t`, whatever their
suffix. Character and string literals take C's one-letter escapes and octal ones (`\0`).
Pointer arithmetic scales by the pointed-to size, as in C, and the difference of two
pointers is a count of elements. A function's name on its own is its address. `sizeof`
is folded to a constant by the compiler, and is a `size_t`.

**Builtins.** The `io.h` and `os.h` functions (`print_string`, `print_int`,
`print_char`, `read_char`, `read_int_from_stdin`, `os_brk`, `os_read`, `os_write`,
`os_open`, `os_close`, `os_exit`) are not compiled from C: each call becomes the syscall
the hand-written demos use for it (`print_string` is syscall 4), so the compiler's
output reads like a demo's asm. Other shared routines (`parse_int`, `strcmp`, …) are
called with `jal`, and the output is run with their shared `.asm` loaded first with
`-f`, as the hand-written demos are.

## What SpimC leaves out

Each exclusion is a construct the compiler would need a new mechanism for, and that the
demos can say another way (or that only a few demos use, listed in "Demos outside
SpimC").

- `struct`, `union`, `typedef`, `enum`, `switch`, `goto`, the conditional operator `?:`
  and the comma operator.
- `float` and `double`.
- Calling through a function pointer (a function's address can be passed, as
  `atexit-demo` does).
- `static` locals (a function's persistent buffer is a file-scope variable).
- Arrays of more than one dimension; initialized local arrays.
- `++` / `--` and `=` used as a value inside a larger expression (decision 1 of
  `tasks/archive/2026/12/24/mini-c-compiler.md`); a statement is the only place they
  appear.
- More than one declarator per declaration; a declaration after a statement, in a nested
  block or in a `for`.
- More than four parameters, or arguments in a call; variadic functions; inline asm; any
  `__attribute__` other than `((noreturn))` on `_start`; `#if`; a `#define` with
  parameters or over several lines.

## How the example C is written for the compiler (the conformance rules)

Where a demo strayed from SpimC, the subset-conformance pass of
`tasks/archive/2026/12/24/mini-c-compiler.md` rewrote it, one demo per commit, with its
asm updated so it still mirrors the C and the goldens proving its behaviour unchanged.
The rules, each chosen to save the compiler a mechanism:

1. **`?:` becomes `if` / `else`** assigning a local. Saves the compiler a third kind of
   branch join inside an expression.

2. **`stack[sp++] = v;` becomes `stack[sp] = v;` then `sp++;`** (and the same for `--`
   and for a pre-increment). Saves keeping an old value in a temporary across the rest
   of the expression; the asm already did the two steps.

3. **One declarator per declaration.** The parser reads a type, then one name; the
   SYMBOL TABLE has one row per declaration.

4. **A `static` local becomes a file-scope variable** next to the function that uses it.
   The compiler then puts every local in the stack frame and every file-scope variable
   in `.data`; the asm already placed those buffers in `.data`.

5. **`#define` names an integer**, on one line. A computed count is a variable set from
   the calculation: `case_count = (int)(sizeof(cases) / sizeof(cases[0]));`. The library
   demos put theirs in a `#define`, which the compiler also accepts.

6. **A string is a named file-scope `char` array** (2026-12-23), as the assembly has it.
   The compiler still accepts a string literal in an expression, for programs a student
   writes; the demos do not use one. The reason and the full list of such rules are in
   `tasks/reference/example-c-assembly-mismatches.md`.

`do` ... `while` stays in SpimC: `extras/print-out-ascii` is about the loop that tests
at the bottom, and the construct is the easiest loop to translate (a label, the body,
one conditional branch back).

## Demos outside SpimC (kept as they are, on purpose)

- `intro/increment-ints`: its lesson is the value of `++a` and `b++` inside an
  expression, so rewriting it would remove the lesson. The compiler rejects it with a
  line-numbered error.
- The floating-point rungs and their successors (`rpn-3-float`, `rpn`, `rpn-eval`,
  `rpn-eval-test`, `calc-6-float`, `calc-sdt`, `calc-tree`, `calc-eval`,
  `calc-eval-test`): `double` is outside SpimC.
- `bsearch-demo`: it calls `bsearch` with five arguments, one more than the argument
  registers hold.

`examples/src/lang/spimcc/test_spimcc.py` (the meson test `spimcc`) checks this list: it
compiles every other demo, runs it as the demo's header documents, and compares it with
the hand-written assembly. A new demo is checked without a change to the test.
