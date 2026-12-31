# The teaching C subset for the software ALU

**Reference document.** Read before writing or changing the software ALU (`src/alu.c`:
the gate-level `alu_*` functions and the `arithmetic_*` functions run.c calls) or its
declarations in `include/alu.h`. It states the plain subset of C the maintainer prefers
for code a student reads, as found in github.com/billsix/apue, and how this repo applies
it. Scope: the software ALU only, not upstream SPIM's `src/` code (William Emerison Six
<billsix@gmail.com>, 2026-12-11).

## Compared with what you know

The simulator core follows the shared C coding standard
(github.com/billsix/runClaudeInContainer
`tasks/reference/coding-standards/c-coding-standard.md`), which favors dense,
expression-oriented C. This subset keeps that standard's modern C and spreads the
expressions out: one idea per statement, each step named. The examples in `examples/`
and `pgu/` take the other direction, declaring every local at the top of its function to
mirror the stack frame (`tasks/reference/example-c-teaching-style.md`); the ALU does
not.

## The rules, and where each comes from

1. **Modern C (C23) per the shared standard:** fixed-width types where width matters,
   `bool`, `const` on every binding that does not change, `nullptr`, designated
   initializers. Source: apue's `CLAUDE.md`, "Modernize to modern C (C23)".
2. **Declare a local where it is first used**, initialized, not at the top of the
   function. Source: the shared standard, "Scope and initialization"; apue's `CLAUDE.md`
   names it, and `apue.3e/intro/shell1.c` declares `pid` and `status` mid-function.
   Decision 1 of `tasks/archive/2026/12/11/apue-c-subset-reference-for-the-alu.md` (the
   maintainer, 2026-12-11) chose this over the examples' top-of-function rule.
3. **A nested expression is pulled apart into named locals**, each declared at first
   use: a gate's inputs, a sum's carry, a magnitude. A call is not an argument to
   another call when its result has a name worth reading. Source: apue
   `tasks/reference/teaching-flatten-expressions.md` ("give a deeply nested
   sub-expression a named intermediate"); decision 2.
4. **No assignment inside a test.** Assign, then test the variable. Source: the same
   apue reference doc (the `getc` loop); `apue.3e/intro/mycat.c` is the loop-and-a-half
   form.
5. **Every `if`, `else` and loop body is in braces**, even a single statement. Source:
   no `if` without a brace in `apue.3e/intro/`, `fileio/` or `stdio/` (`git grep` for an
   `if (...)` line with no `{` finds none, 2026-12-11).
6. **A test compares a non-`bool` value explicitly** (`n <= 0`, `!= nullptr`, `== -1`),
   and tests a `bool` directly. Source: `apue.3e/intro/mycat.c`, `intro/shell1.c` and
   `fileio/seek.c`; no `if (!x)` on a non-`bool` in those directories.
7. **A conditional expression (`?:`) only as the whole value of a declaration or
   argument, choosing between two plain values**, never nested inside another
   expression; a choice between two results to return is an `if`. Source:
   `apue.3e/proc/pracct.c`, whose four `?:` each pick a character for one `printf`
   argument, the only ones in `intro/`, `fileio/`, `stdio/` and `proc/`.
8. **Each `#include` says what it is for**, in a comment on its line. Source: apue's
   `CLAUDE.md` ("Keep each file's includes explicit and commented");
   `apue.3e/intro/mycat.c`.
9. **Function pointers are fine** (the ALU's `bitwise` takes the gate to apply).
   Decision 3; whether the ALU keeps such helpers to match the books' diagrams is
   `tasks/software-alu-closer-to-book-diagrams.md`'s question.

## Where it differs from apue

- apue indents four spaces; this repo's `.clang-format` (Google style, two spaces)
  formats the ALU like the rest of `src/`.
- The `#ifdef SPIM_SOFTWARE_ALU` inside each `arithmetic_*` function's body follows the
  shared standard's rule for an `#ifdef` that selects an implementation; apue has no
  such switch.
