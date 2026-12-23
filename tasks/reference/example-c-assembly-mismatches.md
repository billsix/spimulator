# Where the example C says something the paired assembly does not have

**Reference document.** Read before writing an example's C, or before changing one of
the constructs below. Update in place. Made under
`tasks/examples-c-match-the-assembly.md` (William Emerison Six <billsix@gmail.com>,
2026-12-22): "find stuff where the C constructs don't match the assembly constructs, and
make a list".

The rules this list led to are in `tasks/reference/example-c-teaching-style.md`, "Only
what the assembly has"; the compiler's subset, `tasks/reference/spimc-subset.md`, agrees
with them.

**How the list was made.**
`tasks/adhoc/examples-c-match-the-assembly/survey_constructs.py` read every `.c` under
`examples/src` with clang and listed each use of a construct from its syntax tree
(2026-12-23, before any C was changed). Each construct was then read beside the
bracketed assembly of the demos named here. Left out: `lib/libstr`, `lib/libstdlib` and
`lib/libctype`, which come from musl, and `lang/spimcc`, a program with no hand-written
assembly. The counts below are uses, then files.

## To change: the assembly has it in another form

| Construct | Uses, files | What the assembly has | The C to write |
| -- | -- | -- | -- |
| A string literal used in an expression, in a table, or behind a pointer variable | 262, 63 | the bytes under a label in `.data`, and `la` of the label | a file-scope `static const char` array with the label's name, used by name |
| A `static` local | 8, 7 | a label in `.data`, visible to the whole file | the same variable at file scope |
| `?:` | 11, 8 | a branch around one of two assignments or returns | `if` / `else` |
| The value of `++`, `--` or `=` used in a larger expression | 33, 16 | two steps: the store or load, then the `addi` | two statements, in that order |
| `sizeof` of a variable | 29, 16 | the number, as an immediate (`li $a2, 4096`) | the array's `#define`d size, or the number |
| `switch` | 1, 1 | a chain of compare-and-branch, then the last case | an `if` / `else if` / `else` chain in the same order |
| `enum` | 3, 3 | the number, as an immediate | one `#define` per value, and `int` for the type |
| One variable for two loops, where the assembly keeps two slots | 2, 2 | `tee.asm` and `tee-dynamic.asm` give the second loop its own slot, `j` | a second variable, `j` |

Where each is:

- **String literals:** `binary-search.c` (4), `bubble-sort-core-test.c`,
  `bubble-sort-dynamic.c`, `bubble-sort.c`, `fizzbuzz.c` (4), `pascals-triangle.c` (2),
  `rpn-3-float.c` (2), `rpn-eval-test.c` (15), `rpn-eval.c` (4), `rpn.c` (4), `sieve.c`
  (2), `factor.c` (2), `factorial.c`, `gcd.c`, `seq.c`, `tee-dynamic.c`, `tee.c` (2),
  `commaAndPeriodCounter.c` (2), `print-out-ascii.c` (2), `subrountines.c` (2),
  `testStringsForEquality.c` (9), `cat.c` (2), `cksum-core-test.c` (11), `cksum.c` (2),
  `comm.c` (3), `cp.c` (3), `nologin.c`, `touch.c` (2), `clear.c`, `helloworld.c`,
  `increment-ints.c` (4), `print1through10.c`, `yes.c`, `calc-6-float.c` (2),
  `calc-eval-test.c` (10), `calc-eval.c`, `calc-sdt.c`, `calc-tree.c`, `ctype-demo.c`
  (11), `abs-demo.c` (4), `atexit-demo.c` (4), `atoi-demo.c` (14), `bsearch-demo.c` (4),
  `exit-demo.c`, `str-demo.c` (49), `print-double.c` (2), `fibonacci.c` (3),
  `get-char-from-user.c` (3), `hanoi.c` (3), `queens.c` (2), `template.c`, `base64.c`
  (2), `cut.c` (3), `expand.c` (2), `head.c` (5), `nl.c` (2), `od.c` (9), `rev.c` (2),
  `tac.c` (3), `tail-dynamic.c` (8), `tail.c` (8), `uniq.c` (3), `wc.c` (4).
- **`static` locals:** `tee-dynamic.c`, `tee.c`, `cat.c`, `cksum-core.c`, `cksum.c`,
  `cp.c`, `nologin.c` (2).
- **`?:`:** `tee-dynamic.c`, `tee.c`, `cat.c`, `cp.c`, `str-demo.c`, `base64.c` (2),
  `tail-dynamic.c` (2), `tail.c` (2).
- **`++`, `--` or `=` as a value:** `rpn-3-float.c` (4), `rpn-eval-test.c` (4),
  `rpn-eval.c` (5), `rpn.c` (4), `tee-dynamic.c`, `tee.c`, `cksum-core.c`, `comm.c`,
  `increment-ints.c` (2), `calc-eval.c`, `base64.c`, `cut.c` (3), `tac.c`,
  `tail-dynamic.c`, `tail.c`, `uniq.c`.
- **`sizeof`:** `bubble-sort-core-test.c` (2), `rpn-eval-test.c` (2), `tee-dynamic.c`,
  `tee.c`, `cat.c`, `cksum-core-test.c` (2), `cksum.c`, `cp.c`, `nologin.c` (2),
  `calc-eval-test.c` (2), `calc-tree.c`, `abs-demo.c` (2), `atoi-demo.c` (2),
  `bsearch-demo.c` (5), `print-int.c` (2), `print-uint.c` (2).
- **`switch`:** `calc-tree.c`. **`enum`:** `rpn-eval-test.c`, `rpn-eval.c`,
  `calc-tree.c`.

## To keep, as exceptions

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

## Already the same: no change

These looked like candidates and are not, because the assembly does the same thing in
the same order.

| Construct | Uses, files | What the assembly does |
| -- | -- | -- |
| `&&` and `\|\|` in an `if` or `while` | 145, 32 | one branch per operand, left to right, stopping early as C does; in a flag assignment, `and` / `or` of the two flags |
| A local initialized where it is declared | 86, 51 | a store to its slot at the start of the routine |
| A braced initializer at file scope | 25, 13 | `.word` or `.byte` values under a label |
| `static` at file scope | 65, 32 | a label with no `.globl` |
| An array local | 27, 21 | a run of bytes in the frame |
| A call as an argument of a call | 26, 9 | `jal`, then `move $a0, $v0` |
| `continue` | 26, 15 | `j` to the top of the loop |
| `do` ... `while` | 5, 5 | the test and one backward branch at the bottom |

One more difference is by design: `print_string`, `print_char` and the `os_*` calls are
functions in C and system calls in the assembly, and `my_main` or `_start` is `main`.
Every demo's header says so.

`pgu/`'s C is not covered: it is the book's own code, whose assembly is another person's
text ported line by line.
