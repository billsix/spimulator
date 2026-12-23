# A short spimcc in Haskell, the definition of the language

**Status:** done 2026-12-23 (asked for by William Emerison Six <billsix@gmail.com>, the
same day)

**Priority:** 4

**Difficulty:** 6

**Next:** `tasks/spimcc-v2-closer-to-c.md`

## What was asked

"For spimcc, I like what we're doing with the example program to teach, but I also want
a more canonical, concise version for me. So, make a haskell version of it that is part
of the ports. This will serve as the canonical source for how the spimcc language is
defined, for our purposes, but not for the students' purposes. It should use parsec for
the parsing, even though the C version doesn't." (William Emerison Six
<billsix@gmail.com>, 2026-12-23)

## What was done

- `port/spimcc-haskell/`, about 1,000 lines against the C version's 2,400: `Syntax.hs`
  (one constructor for each construct), `Parser.hs` (Parsec), `Generate.hs` (MIPS),
  `Main.hs`. It builds with plain `ghc --make`, offline, in the image's port layer.
- Four meson tests in the `port-haskell` suite: every demo (`test_spimcc.py`, given this
  compiler), the edges of the language through both compilers
  (`tests/compare_compilers.py`, 54 programs), the written types, and the examples in
  the comments. The engine port's scripts for the last two take a directory now.
- `port/README.md`, `CLAUDE.md` and `tasks/reference/spimc-subset.md` say that this
  program defines the language.

## Decisions

1. **Same behaviour, not the same text** as the C compiler's assembly, and a syntax tree
   is allowed (William Emerison Six <billsix@gmail.com>, 2026-12-23).
2. **Where the two disagree, the maintainer decides.** Eight such places were found:
   `tasks/spimcc-differs-from-its-definition.md`. The Haskell compiler does what C does
   in each.
3. **`#define` is handled in the parser:** each use holds the expression it stands for,
   so the code generator never sees text. A local variable of the same name hides it.
4. **No type checking beyond what code generation needs.** A program that C itself
   rejects may still compile.
5. **`a[i]` is `*(a + i)`** in the syntax, as C defines it, so there is one rule for
   addresses.

## Verification

- All 79 demo checks pass with it, `REFUSED` ones refused.
- `spimcc.c` compiled by it, run on spimulator, compiles `helloworld.c` to the native
  build's assembly; `compare_compilers.py` checks this each time.
