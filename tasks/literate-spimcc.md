# A literate book of spimcc, in C and in MIPS assembly

**Status:** blocked

**Blocked on:** the maintainer being content with `spimcc` in C, and its MIPS assembly
port existing and being content with that too (`tasks/mini-c-compiler.md`).

**Recheck:** `ls examples/src/lang/spimcc/*.asm` lists the assembly port, and
`tasks/mini-c-compiler.md` is archived. Then ask the maintainer whether both are
settled.

**Priority:** 9

**Difficulty:** 8

**Created:** 2026-12-23

## BLUF

Turn the mini C compiler into a book a student reads from the first page to the last, in
the manner of Knuth's literate programs: the code cut into named pieces, presented in
the order that explains it, with prose between them. One book covers both versions, each
piece in C beside the MIPS assembly that does the same. Done means a chapter-length book
in HTML and PDF that shows every line of both files, and a test that says so.

## Context

- Asked for by William Emerison Six <billsix@gmail.com>, 2026-12-23: code cannot simply
  be read left to right and top to bottom, which makes it hard to teach students to read
  it, and a compiler is a hard program. Knuth's literate programming books are pleasant
  to read, and students should have something like them.
- Read first: `tasks/mini-c-compiler.md`, `tasks/reference/spimc-subset.md`,
  `examples/src/lang/spimcc/spimcc.c` (about 2,400 lines, 76 functions, 2026-12-23), and
  github.com/billsix/runClaudeInContainer `tasks/reference/sphinx-book-conventions.md`
  ("Include code by a named region, never by line number").

## Which tool: Sphinx, over the ordinary source files

The maintainer asked for CWEB if possible, or Sphinx, or something else, and for the
reason. The choice is **Sphinx, with `spimcc.c` and `spimcc.asm` staying ordinary source
files**, cut into named regions. A small Sphinx extension of ours gives the parts of
Knuth's format that Sphinx lacks.

Why not CWEB:

- **CWEB handles only C and C++** (its manual: CTANGLE writes C/C++, CWEAVE writes TeX).
  Half of this book is MIPS assembly, and the two halves belong side by side.
- **The `.w` file would become the source** and `spimcc.c` a generated file. `spimcc.c`
  is itself an example: students build it, debug it and compile it with itself, and the
  compiler accepts only the SpimC subset. CTANGLE's output is not meant for reading.
- It produces TeX, so there would be no HTML book like the others here.

| Option | For | Against |
| -- | -- | -- |
| **Sphinx over named regions (chosen)** | One toolchain with the pgu book, in HTML and PDF. C and assembly on one page. The source files stay readable, testable and debuggable with real line numbers. | The features under "What the extension adds" have to be written. |
| CWEB | The original: beautiful type, an index of every identifier, "used in section" notes. | C only; see above. |
| noweb | Any language; the lcc compiler's book, *A Retargetable C Compiler*, was made with it, which is the closest precedent to this one. | The source files are generated. Separate toolchain, and Fedora 45 has no package for it (`dnf list`, 2026-12-23). |
| `literate-sphinx` (a Sphinx extension) | Real named chunks that contain others, in Sphinx. | Code lives in the `.rst` pages and the source files are generated, with the same cost as CWEB. |

What literate programming needs is the freedom to **present** code in an order the
compiler does not require. Generating the source from the book is one way to get it. C
already lets functions be defined in any order after a prototype, and a page can include
regions in any order, so the book gets that freedom without generating anything.

**What would change the choice:** if the extension grows past a few hundred lines, use
`literate-sphinx` instead and accept generated sources.

## What the extension adds

1. **A piece inside a piece.** Knuth's `⟨Compile a for statement⟩` stands for code shown
   elsewhere. When a region contains another region, the page shows the inner one as its
   name, a link to where it is explained, in place of its lines. This is what makes a
   100-line function readable, and `literalinclude` cannot do it: it would print the
   marker. So this book uses its own directive, and its own check.
2. **Where each piece is used**, under the piece, with links both ways.
3. **An index of identifiers:** where each function and global is defined and used.
4. **Every line is shown.** A test fails if a line of either file belongs to no region,
   or a region is not in the book. CWEB gives this for free, since the program is made
   from the book; here it must be checked.
5. **C beside assembly.** The two files use the same region names for the same work, and
   the page shows the pair (side by side in HTML, one after the other in print).

## Plan

1. Prove the format on one small, complete part, such as the scanner: both languages,
   the extension, the check. Show it to the maintainer before going further.
2. Decide the reading order: one small SpimC program followed through the whole compiler
   before any part is taken in full, then scanner, expressions, statements, functions,
   data, `main`. Order the regions by it, not by file.
3. Mark up both files. Markers are comments, so both programs must still give
   byte-identical output (`examples/src/lang/spimcc/test_spimcc.py`, `--self-host`).
4. Write the prose. Each piece says what problem it solves before showing the code.
5. Read it from start to finish as a student would: no name used before it is explained
   or linked.

## Open questions

They need answers only when the task is unblocked.

1. Should it be a book of its own, or a part of the pgu book? Recommended: its own,
   since it is longer than any pgu chapter and has a different subject.
2. Should the assembly be beside the C throughout, or in a second half? Recommended:
   beside it, since the assembly is a translation and the comparison is the lesson.

## Sources

- CWEB's manual page: https://man.archlinux.org/man/cweb.1.en
- noweb: https://www.cs.tufts.edu/~nr/noweb
- lcc and its book: https://en.wikipedia.org/wiki/LCC_(compiler)
- literate-sphinx: https://pypi.org/project/literate-sphinx
