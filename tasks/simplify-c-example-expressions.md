# Simplify the compound expressions in the C examples for beginners

**Status:** ready — no open questions
**Priority:** 4
**Difficulty:** 5
**Created:** 2026-12-02 (William Emerison Six <billsix@gmail.com>)

## BLUF

Some C examples use expressions too dense for a reader new to C, such as a `!` applied to a
parenthesised `&&`/`||` condition. Rewrite them so each step is one binary operation on two values,
assigned to a named variable, and the condition tests that variable. Done means the compound
conditions in the listed examples are broken into named steps, each example still produces its
`.expected` output, the hand-written `.asm` beside it still matches the C (comments, step order), and
the examples gate passes.

## Context

- Request (William Emerison Six <billsix@gmail.com>, 2026-12-02): the C examples for parsing and
  evaluating algebraic expressions have expressions "way too complicated for a beginning person. For
  instance, nested conditionals with a not outside of it. What we should do instead is make simple
  expressions of two variables assigned to a variable."
- Example of the agreed shape (confirmed 2026-12-02, "yes, absolutely. that's much easier for a
  learner to understand, who may not know C well yet"):

      /* before */  if (!(a < b && c != d)) { ... }
      /* after  */  less = a < b;
                    different = c != d;
                    both = less && different;
                    if (!both) { ... }

  with `int less; int different; int both;` declared at the top of the function: the teaching C
  declares every local at the top, mirroring the stack-frame prologue (`CLAUDE.md`, "Modernization
  scope"; `tasks/reference/example-c-teaching-style.md`).
- Each new C local gets a `-N($fp)` slot in the paired `.asm`, a row in its SYMBOL TABLE, and a
  place in its stack-frame SNAPSHOT (`tasks/reference/mips-asm-teaching-style.md`), checked by
  `tools/check_asm_canonical.py`. The C and the `.asm` change together, one example at a time.
- `&&` and `||` short-circuit. Splitting `x != 0 && y / x > 2` into two assignments would evaluate
  `y / x` when `x` is 0, so a step that is only safe under the left operand stays nested in an `if`
  on that operand instead of being hoisted.
- Each example directory pairs a C file with a hand-written MIPS `.asm` (`examples/src/Makefile`
  header). The `.asm` is written to follow the C, so a changed C step may need its `.asm` comments or
  structure brought in line.
- Discovery (2026-12-02): `git grep -c -E '!\s*\(.*(&&|\|\|)|(&&|\|\|).*(&&|\|\|)' --
  'examples/src/**/*.c'` hits files in `lang/calc/`, `algorithms/rpn/`, `transforms/`, `fileio/` and
  `lib/`. The calculator (`lang/calc/`) and RPN (`algorithms/rpn/`) are the ones the request names
  first.
- The C coding standard (runClaudeInContainer `tasks/reference/c-coding-standard.md`) and this repo's
  `CLAUDE.md` C rules (declare at use, `const` where it holds) apply to the new variables.

## Plan

1. Save the discovery command as `tasks/adhoc/simplify-c-example-expressions/discover.sh` and its
   output in `data/`.
2. Rewrite `lang/calc/` and `algorithms/rpn/` first, then the other hits; a simple two-operand
   condition (`a < b`) stays as it is.
3. Use names that say what the step means (`is_digit`, `at_end_of_line`), not `t1`.
4. Bring each paired `.asm`'s comments in line where they quote the C.
5. Gate: the examples suites (`meson test` examples demos) and `make test`.
