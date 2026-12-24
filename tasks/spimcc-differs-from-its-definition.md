# Eight places where the C spimcc is not the language its definition describes

**Status:** in progress (go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-24)

**Priority:** 2

**Difficulty:** 2

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

**Next:** the hand translation in `tasks/mini-c-compiler.md`, which would copy these

## BLUF

`port/spimcc-haskell/` defines SpimC, and `examples/src/lang/spimcc/spimcc.c` compiles
the programs below differently. In each, clang agrees with the Haskell compiler. Done
means each is decided, and `KNOWN` in `port/spimcc-haskell/tests/compare_compilers.py`
is empty or holds only what is meant to stay.

## Context

The rule is that a difference between the two compilers goes to the maintainer, and
neither is changed to match without that
(`tasks/archive/2026/12/23/spimcc-haskell-definition.md`). These were found while
writing the Haskell one. All but the last have a case in `compare_compilers.py`.

## The differences

| # | Program | The C compiler | Where it matters |
| -- | -- | -- | -- |
| 1 | `0644` | reads decimal 644 | `cp`, `tee`, `tee-dynamic` and `touch` create files with the wrong permissions when compiled by it |
| 2 | `'\b'`, `'\f'`, `'\v'`, `'\a'` | reads the letter after the backslash | `od`, compiled by it, shows the letter `b` as `\b` |
| 3 | `'\377'` | gives 255, not -1 | a comparison with a `char` holding that byte fails |
| 4 | `char s[8] = "ab";` | leaves room for 3 bytes | writing `s[4]` changes the next variable |
| 5 | `#define N 0x10`, then `char a[N];` | refuses it |  |
| 6 | `p + 1` where `p` is `void *` | adds 4 | GNU C adds 1 |
| 7 | `int f(int a[4])` | accepts it, and gives `a` the pointer as its first element | the Haskell one refuses it |
| 8 | `*f(x)` where `f` is a library function returning `char *` that the file does not declare | loads a word, taking the result for an `int` | the Haskell one refuses it |

The demos' tests did not catch the first two, because they compare output and file
contents, not permissions, and `od`'s input has no such letters.

## Plan

1. Correct 1 to 7 in `spimcc.c`: octal in `next()` and `read_define()`; the four escapes
   in `escape()`; a sign extension for characters; `.space` after a short string; hex in
   `read_define()`; size 1 for `void`; an error for an array parameter.
2. For 8, refuse `*` on a value that is not a pointer.
3. Take each from `KNOWN`, and update `tasks/reference/spimc-subset.md`.

## Decided (William Emerison Six <billsix@gmail.com>, 2026-12-24)

All eight are corrected in `spimcc.c`, before the hand translation to assembly.
