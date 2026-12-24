# Where the example C says something the paired assembly does not have

**Reference document.** Read before writing an example's C, or before changing one of
the constructs below. Update in place. Made under
`tasks/archive/2026/12/23/examples-c-match-the-assembly.md` (William Emerison Six
<billsix@gmail.com>, 2026-12-22): "find stuff where the C constructs don't match the
assembly constructs, and make a list".

The rules this list led to are in `tasks/reference/example-c-teaching-style.md`, "Only
what the assembly has"; the compiler's subset, `tasks/reference/spimc-subset.md`, agrees
with them.

**How the list was made.** A script read every `.c` under `examples/src` with clang and
listed each use of a construct from its syntax tree; each construct was then read beside
the bracketed assembly. The counts below are uses, then files, as they were before the C
was changed on 2026-12-23. Left out: `lib/libstr`, `lib/libstdlib` and `lib/libctype`,
which come from musl, and `lang/spimcc`, a program with no hand-written assembly. The
script, the file lists and the edits are in
`tasks/archive/2026/12/23/examples-c-match-the-assembly.md` and its commits.

## Changed: the assembly has it in another form

A survey after the change found none of these outside the exceptions below.

| Construct | Uses, files | What the assembly has | The C now |
| -- | -- | -- | -- |
| A string literal used in an expression, in a table, or behind a pointer variable | 262, 63 | the bytes under a label in `.data`, and `la` of the label | a file-scope `const char` array with the label's name, used by name |
| A `static` local | 8, 7 | a label in `.data`, visible to the whole file | the same variable at file scope |
| `?:` | 11, 8 | a branch around one of two assignments or returns | `if` / `else` |
| The value of `++`, `--` or `=` used in a larger expression | 33, 16 | two steps: the store or load, then the `addi` | two statements, in that order |
| `switch` | 1, 1 | a chain of compare-and-branch, then the last case | an `if` / `else if` / `else` chain in the same order |
| `enum` | 3, 3 | the number, as an immediate | one `#define` per value, and `int32_t` for the type |
| One variable for two loops, where the assembly keeps two slots | 2, 2 | `tee.asm` and `tee-dynamic.asm` give the second loop its own slot, `j` | a second variable, `j` |

Later the same day the word `static` was removed from file scope as well (William
Emerison Six <billsix@gmail.com>, 2026-12-23): "that keyword will only confuse the new
people". It says only that other files cannot use the name, which no demo depends on.
The matching assembly labels still have no `.globl`.

## To keep, as exceptions

- **`static inline` in `examples/src/os.h`.** Several files of one program include that
  header. Without `static`, each would define `os_write` and the others, and the program
  would not link. A demo's own C never says `static`.

- **`intro/increment-ints`: `++a`, `b++` and `a = b = 5` as values.** What those mean is
  the demo's subject.

- **`lang/calc/calc-tree`: `struct` and `typedef`.** The demo is about a tree of nodes.
  The assembly has the fields as fixed offsets from the node's address, which its header
  tables. `sizeof(Node)` stays with it.

- **`algorithms/rpn/`: an array and an index for the operand stack.** The assembly
  pushes on the machine's own stack and counts the depth. C cannot say that. The
  assembly's brackets show which push is which `stack[depth] = value;`.

- **`lib/libstr-demo/str-demo.c`: a table of assertions.** Its literals become names
  like the others, but the checks stay calls inside calls, one line per check.

- **`sizeof`** (29 uses in 16 files, and `bsearch-demo`'s `sizeof(int32_t)`). The
  assembly has the number, as an immediate (`li $a2, 4096`); the C keeps the calculation
  the number comes from, and the assembly's comment quotes it. It was written as a
  number for part of 2026-12-23 and put back at the maintainer's request
  (`tasks/archive/2026/12/23/examples-c-sizeof-and-no-static.md`).

## Already the same: no change

These looked like candidates and are not, because the assembly does the same thing in
the same order.

| Construct | Uses, files | What the assembly does |
| -- | -- | -- |
| `&&` and `\|\|` in an `if` or `while` | 145, 32 | one branch per operand, left to right, stopping early as C does; in a flag assignment, `and` / `or` of the two flags |
| A local initialized where it is declared | 86, 51 | a store to its slot at the start of the routine |
| A braced initializer at file scope | 25, 13 | `.word` or `.byte` values under a label |
| An array local | 27, 21 | a run of bytes in the frame |
| A call as an argument of a call | 26, 9 | `jal`, then `move $a0, $v0` |
| `continue` | 26, 15 | `j` to the top of the loop |
| `do` ... `while` | 5, 5 | the test and one backward branch at the bottom |

One more difference is by design: `print_string`, `print_char` and the `os_*` calls are
functions in C and system calls in the assembly, and `my_main` or `_start` is `main`.
Every demo's header says so.

`pgu/`'s C is not covered: it is the book's own code, whose assembly is another person's
text ported line by line.
