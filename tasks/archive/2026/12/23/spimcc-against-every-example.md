# spimcc against every example: fix the compiler, or the example

**Status:** done 2026-12-23 (asked for by William Emerison Six <billsix@gmail.com>)

`spimcc`, the mini C compiler for the examples, did not work for all of them, and its
test hid that: it covered nine demos. Run on all 91 C files of `examples/src`, the
compiler accepted 36, and some of those compiled to wrong assembly without an error.

It now compiles 66 of the 77 demos, and each gives the same output, exit status and
files as its hand-written assembly. The other 11 are refused on purpose. It still
compiles itself to the same assembly it is built from.

## What was at fault, and why it was fixed there

The rule: when the C was ordinary for these examples, the compiler changed; when it used
something its own assembly does not have, or broke a rule already written in
`tasks/reference/spimc-subset.md`, the example changed.

**The compiler:**

- It did not know `STDIN`, `STDOUT`, `STDERR`, the `OS_O_*` flags, `true`, `false` or
  `NULL`, because it does not read headers. This alone stopped about 25 demos. The names
  are now built in, as the `io.h` functions already were; reading headers would need a
  preprocessor.
- `read_int_from_stdin` and `os_brk` became calls to routines that no assembly file has.
  Each is now its system call.
- Refused, now accepted: a table of addresses (`const char* cases[] = {in0, in1}`), and
  a `#define` of an expression, which is compiled again at each use.
- Wrong code with no error: a function's name as a value loaded its first instruction,
  not its address; `pointer += n` and `n + pointer` did not scale by the element size;
  `pointer - pointer` was in bytes; whether a division, shift or comparison was unsigned
  was kept in one global that an operand's own operators overwrote.
- A comment that began on a directive's line and ended on a later one was compiled as
  code, and a `#define` straight after a function was forgotten.
- "undeclared name" now says which name.

**The examples:**

- `binary-search`, `seq`, `fibonacci`: one name per declaration (rule 3).
- `tail`: its two-dimensional ring is one block of bytes, as its assembly has it.
- `str-demo`: its buffers are file-scope, as its assembly has them, so the C and the
  assembly now share the names `mm_fwd`, `mm_bwd` and `mm_dst`.
- `cksum-core`, `pascals-triangle`: a plain `#define` on one line.

**Refused on purpose:** `increment-ints` (its lesson is `++a` as a value), the nine
demos that use `double`, and `bsearch-demo` (a call with five arguments).

## The test

`examples/src/lang/spimcc/test_spimcc.py` replaced `test-spimcc.sh`. It finds the demos
itself and runs each by the command in its header, so a new demo is checked without a
change. `expressions.c` beside it covers the wrong code that no demo would show; it is
compared with the native build. So are `get-char-from-user` and
`testStringsForEquality`, whose assembly differs from their C by design.

## Checked

The test passed 79 of 79, and 80 of 80 with `--self-host`; the examples suite 49 of 49;
the SYMBOL TABLE check found no problem in 228 files. The book's line ranges for
`binary-search.c` and `seq.c` were moved with the code; the first had been one line off.

What is left of the compiler, its translation to assembly by hand, is in
`tasks/mini-c-compiler.md`.
