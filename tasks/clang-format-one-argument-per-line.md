# clang-format: one argument per line when a call does not fit

**Status:** proposed — needs go-ahead (open questions below)

**Priority:** 4

**Difficulty:** 3

**Created:** 2026-12-03 (William Emerison Six <billsix@gmail.com>)

**Next:** github.com/billsix/runClaudeInContainer
`tasks/clang-format-one-argument-per-line-default.md` (blocked until the maintainer is
happy with this style; then it becomes the fleet default).

## BLUF

Today `.clang-format` is Google style with `SortIncludes: Never`, which bin-packs a long
call's arguments (3 on one line, 4 on the next, 2 on the next). The maintainer wants
Lisp-like layout: if the arguments do not fit on one line, **each goes on its own line,
aligned under the first**. Done = the new `.clang-format` is committed, the tree is
reformatted in one commit listed in `.git-blame-ignore-revs`, and the build and tests
pass.

## Context

- Current file: `.clang-format` (`BasedOnStyle: google`, `SortIncludes: Never`).
  `pgu/.clang-format` is a separate file for the book's code (indent 4); leave it alone
  unless the maintainer says otherwise.

- clang-format in the image: Fedora 45, 23.1.6. In 23 the options are spelled
  `PackArguments: {BinPack: OnePerLine}` / `PackParameters: {BinPack: OnePerLine}`; the
  older `BinPackArguments: false` / `BinPackParameters: false` still work and are
  understood by older clang-format too (e.g. a Mac's Homebrew copy). Tested 2026-12-03
  with the proposal below:

  ```c
  some_function_name(first_argument,
                     second_argument,
                     third_argument,
                     fourth_argument,
                     fifth_argument);
  short_call(a, b);
  ```

## Proposal

```yaml
BasedOnStyle: google
SortIncludes: Never
# A call or declaration that does not fit on one line gets one argument per line,
# aligned under the first (Lisp style).
BinPackArguments: false
BinPackParameters: false
AllowAllArgumentsOnNextLine: false
AllowAllParametersOfDeclarationOnNextLine: false
AlignAfterOpenBracket: Align
```

Other recommendations to consider, in the same Lisp spirit (each is a question below
only if it changes much):

- `BinPackLongBracedList: false` so long brace initialisers also go one element per line
  (the designated-initialiser checker, `tools/c_designated_init_check.py`, already
  pushes toward one field per line).
- `AlignConsecutiveMacros`, `AlignConsecutiveAssignments` (`Consecutive`) for table-like
  blocks, the way Lisp `let` bindings line up. These cause wide diffs when one name
  changes length; measure the churn before adopting.
- Keep Google's 80 columns and 2-space indent.

## Plan

1. Write the file, run `make format` (or the repo's clang-format step) on a scratch
   branch, review a sample of the diff for surprises (macros, the opcode tables, nested
   calls), measure the line-count churn.
2. Build and test in the container; reformat commit; add its SHA to
   `.git-blame-ignore-revs`.

## Open questions

1. Declarations too: put every **parameter** of a long function declaration on its own
   line the same way (`BinPackParameters: false`)? Recommendation: yes.
2. Brace initialiser lists one element per line (`BinPackLongBracedList: false`)?
   Recommendation: yes, after looking at the churn on the opcode tables.
3. Aligning consecutive assignments and macros: recommendation no for now (wide diffs);
   adopt later if you want the `let`-style look.
