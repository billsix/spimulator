# The C spimcc now compiles the language its definition describes

**Status:** done 2026-12-24 (go-ahead: William Emerison Six <billsix@gmail.com>,
2026-12-24)

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

`port/spimcc-haskell/` defines SpimC, and `examples/src/lang/spimcc/spimcc.c` differed
from it in eight ways, found while the Haskell compiler was written. The maintainer
decided that all eight be corrected in `spimcc.c`, before its hand translation to
assembly. They are, and `KNOWN` in `port/spimcc-haskell/tests/compare_compilers.py` is
empty.

## What the C compiler did before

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

## Also corrected on the way

- `#define N 8 / 2` was read as the number 8, because a `/` after the number was taken
  for a comment.
- `2[a]`, which C and the Haskell compiler accept as `a[2]`, gave wrong code.

Both have a case in `compare_compilers.py`, as have the refusal of `*` and `[]` on a
value that is no pointer.
