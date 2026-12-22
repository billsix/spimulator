# Example asm that disagrees with its C original

**Status:** in progress (go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-22,
away batch)

**Priority:** 5

**Difficulty:** 3

**Source:** found while converting the examples,
`tasks/archive/2026/12/21/asm-procedure-symbol-tables-and-brackets.md` ("Pre-existing
C/asm mismatches"). That conversion had to keep every program's output unchanged, so
none was fixed there.

## BLUF

Seven example programs behave or are structured differently from the C they mirror. Done
means each is either made to match the C (output and exit status) with its `*.expected`
files updated, or its difference written down as deliberate in the file's header
comment.

## The list

1. `rev`: when the last line has no `\n`, the C prints one after it; the asm does not.
2. `queens`: with too many arguments, the usage text differs.
3. `cat`, `cp`: on a read error the asm exits 0; the C exits 1.
4. `cksum`: the asm closes the file before printing; the C prints first.
5. `tail`: `cur_line_len`, file-scope in the C, lives in main's frame.
6. `strings`: `pending`, a C local, lives in `.data`.
7. `binary-search`: reads its array from stdin; the C has a static array.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-22)

1. Yes for items 1–6: the asm is made to match the C, and the `*.expected` files change
   where the output does. Item 7 (binary-search) goes the other way: the maintainer
   moved the examples to reading stdin on purpose (commit `28b31e36`, 2026-05-18,
   "updated examples to read from stdinput or file") and `binary-search.c` was never
   updated, so the C is changed to read its array from stdin like the asm.
