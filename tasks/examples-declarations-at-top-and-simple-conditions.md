# Examples: declarations at the top of each function, and simple conditions

**Status:** proposed — needs go-ahead (one open question)

**Priority:** 3

**Difficulty:** 4

**Created:** 2026-12-04 (William Emerison Six <billsix@gmail.com>)

## BLUF

The teaching C under `examples/src` breaks two rules of
`tasks/reference/example-c-teaching-style.md` in many places: locals declared after the
top block (325 declarations in 62 files: 173 after the first statement, 84 in a nested
block, 68 in a `for` initializer) and one test with more than one `&&`/`||`. Done means
the scan below reports nothing outside the documented exceptions, every changed demo's
`.asm` still matches its C, and the examples suite passes.

## Context

- The rules already existed (William Emerison Six <billsix@gmail.com>, 2026-10-16 and
  2026-12-02): declare all locals at the top (it mirrors the stack frame the prologue
  reserves), and one operation per step in a compound condition. On 2026-12-04 the
  maintainer asked for both again; the first rule now says outright that a loop variable
  (`for (int i = 0; …)`) and a variable in a nested block count as late.
- Scan: `python3 tasks/adhoc/examples-declarations-at-top-and-simple-conditions/scan.py`
  (run after `make shell` has configured `builddir`) walks clang's JSON AST of every
  example in `builddir/compile_commands.json`. Its 2026-12-04 output is
  `tasks/adhoc/examples-declarations-at-top-and-simple-conditions/data/findings.txt`
  (471 lines; by directory: algorithms 155, transforms 104, lang 100, fileio 48, lib 22,
  arguments 21, recursion 11, extras 4, top level 6).
- It also reports, as `expression-operand`, 145 tests in 57 files whose comparison has
  an operand that is not a name or constant (`*string >= '0'`,
  `numbers[j] > numbers[j + 1]`, `i % 15 == 0`). The current rule allows these; see the
  question.
- Exceptions already written down: the musl-derived `lib/libstr` (its one compound
  condition, `libstr.c:54`) and the `libstr-demo` assertion lines stay as written.
- Each change touches the paired `.asm` too when a declaration moves (the frame slot
  layout follows the C): `tasks/reference/mips-asm-teaching-style.md`. Gate:
  `meson test -C builddir --suite examples` (golden `.expected` per demo).

## Open questions

1. "Two-argument inputs, with variable names": should a comparison whose operand is an
   expression be split too
   (`digit_value = *string; is_digit_low = digit_value >= '0';`), or does the current
   rule stand, under which one comparison of any two values stays? The scan counts 145
   such tests in 57 files. Recommendation: split where the operand is a computation
   (`i % 15`, `a[j + 1]`), keep a plain array element or dereference.
