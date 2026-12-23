# spimcc against every example: fix the compiler, or the example

**Status:** in progress on branch `spimcc-against-every-example`

**Priority:** 2

**Difficulty:** 5

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

## BLUF

The maintainer thought `spimcc`, the mini C compiler for the examples, does not work for
all of them, and asked whether the compiler or an example needs to change. It does not:
its test covered nine demos. Done means the test runs every demo the way its header
documents, each one either gives the output of its hand-written assembly or is refused
for a recorded reason, and each difference is fixed on the right side.

## Findings (2026-12-23)

`spimcc` was run on all 91 C files of `examples/src`; it accepted 36. Accepting is not
enough: some of the 36 compile to assembly that is wrong.

**The compiler is at fault:**

- `STDIN`, `STDOUT`, `STDERR`, the `OS_O_*` flags, `true` and `false` are unknown to it,
  because it skips `#include`. This alone stops about 25 demos.
- `read_int_from_stdin` becomes a call to a routine no assembly file has.
- An array of addresses (`const char* cases[] = {in0, in1}`) is refused.
- A `#define` of an expression, such as the `sizeof` counts, is refused.
- A function's name used as a value (`atexit(h1)`) loads the function's first
  instruction instead of its address: wrong code, no error.
- `pointer += n` and `n + pointer` do not scale by the element size, and
  `pointer - pointer` does not divide by it: wrong code, no error.
- Some errors name line 0, and "undeclared name" does not say which name.

**The example is at fault,** by the rules already in `tasks/reference/spimc-subset.md`
and `tasks/reference/example-c-teaching-style.md`:

- Two names in one declaration: `binary-search`, `seq`, `fibonacci`.
- An array of two dimensions: `tail`. Its assembly has one block of bytes and multiplies
  the slot by 1024.
- An array length that is a sum: `pascals-triangle`.
- A `#define` whose comment runs over two lines: `cksum-core`.
- Local arrays with initializers: `str-demo`. Its assembly has them in `.data`.

**Refused on purpose:** `increment-ints` (its lesson is `++a` as a value), the nine
demos that use `double`, and `bsearch-demo` (a call with five arguments).

## Plan

- [ ] Make the test cover every demo, from the commands in its header.
- [ ] Fix the compiler, then the examples with their assembly comments.
- [ ] Update `tasks/reference/spimc-subset.md` and `tasks/mini-c-compiler.md`.
- [ ] Run the self-compile check, the examples suite and `make ci-local`.
