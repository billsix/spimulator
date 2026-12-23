# A short spimcc in Haskell, the definition of the language

**Status:** proposed — needs go-ahead

**Priority:** 4

**Difficulty:** 6

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

**Next:** `tasks/spimcc-v2-closer-to-c.md`

## BLUF

Write a second `spimcc` in Haskell, with Parsec, among the ports in `port/`. It is short
and is for the maintainer: it defines what the spimcc language (SpimC) is. The C
`spimcc` stays the one students read. Done means the Haskell one accepts and refuses the
same programs as the C one, its compiled demos behave the same, and the image build
checks that.

## Context

- **The request (William Emerison Six <billsix@gmail.com>, 2026-12-23):** "For spimcc, I
  like what we're doing with the example program to teach, but I also want a more
  canonical, concise version for me. So, make a haskell version of it that is part of
  the ports. This will serve as the canonical source for how the spimcc language is
  defined, for our purposes, but not for the students' purposes. It should use parsec
  for the parsing, even though the C version doesn't."
- **Read first:**
  - `tasks/reference/spimc-subset.md`: SpimC in prose, with its conformance rules and
    the demos outside it.
  - `examples/src/lang/spimcc/spimcc.c`: the C compiler, about 2,400 lines, one pass, no
    syntax tree. `tasks/mini-c-compiler.md` has its decisions.
  - `examples/src/lang/spimcc/test_spimcc.py`: compiles every demo and compares its run
    with the hand-written assembly's. Its `REFUSED` list holds the demos the compiler
    must reject with an error that names a line.
  - `port/README.md` and `port/haskell/`: how the Haskell engine port is built
    (`build.sh`, plain `ghc --make`, offline) and gated.
  - github.com/billsix/runClaudeInContainer
    `tasks/reference/haskell-coding-standard.md`.
- **Parsec needs no new package.** It ships with GHC (3.1.18.0 with Fedora 45's), and
  `entrypoint/05-install-ports.sh` already installs `ghc`.
- **This port has the opposite rule from the others.** In `port/`, the C engine is the
  standard. For the spimcc language, the Haskell program is. `port/README.md` has to say
  so, or a reader will apply the wrong rule.

## Decisions

1. Parsec does the parsing (the request).
2. The Haskell program defines the language; `tasks/reference/spimc-subset.md` becomes
   its explanation in prose. Where the two compilers disagree, the difference goes to
   the maintainer; neither is changed to match without that.
3. Every later version of the language is defined the same way, by its own Haskell
   program (the request; `tasks/spimcc-v2-closer-to-c.md`).

## Plan

1. Put it in a directory of its own, `port/spimcc-haskell/`, since it is not a port of
   the engine. Reuse the engine port's build, lint, annotation and doctest scripts by
   giving them a directory argument.
2. Write the syntax as data types first. That file, with the parser, is the definition,
   so it should read as one: one constructor for each construct in `spimc-subset.md`.
3. Write the parser, then the checks that are not syntax (at most four parameters,
   declarations first, names declared), each with a line-numbered error.
4. Write the code generator, in the form open question 1 settles.
5. Give `test_spimcc.py` the compiler to test as an argument, and register it a second
   time in meson for the Haskell one.
6. Add a comparison of the two compilers on programs that are not demos: small programs
   at the edges of the language, each accepted or refused by both. The demos alone do
   not test what is refused.
7. Update `port/README.md`, `CLAUDE.md` and `spimc-subset.md` to say which source
   defines the language.

## Verification

- `make image` passes, with the new tests in it.
- Every demo that the C `spimcc` compiles gives the same output and exit status when
  compiled by the Haskell one; every demo in `REFUSED` is refused by both.
- `spimcc.c` itself compiles with the Haskell one, and the result compiles
  `helloworld.c` to the same assembly as the native `spimcc`.

## Open questions

1. Must the Haskell version write the same assembly text as the C one, or only assembly
   that behaves the same? (a) Same behaviour: plain assembly, without the SYMBOL TABLE
   comments and the brackets, and free to use a syntax tree. (b) Same text, byte for
   byte: the strictest check, but much of the program would then be about laying out
   comments. Recommended: (a), because you asked for a concise one.
