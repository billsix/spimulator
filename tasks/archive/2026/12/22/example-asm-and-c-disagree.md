# Example asm that disagrees with its C original

**Completed:** 2026-12-22, on branch `asm-c-agreement-and-l1-headings` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-22, away batch).

**Source:** found while converting the examples,
`tasks/archive/2026/12/21/asm-procedure-symbol-tables-and-brackets.md` ("Pre-existing
C/asm mismatches"). That conversion had to keep every program's output unchanged, so
none was fixed there.

Seven example programs behaved or were structured differently from the C they mirror.

## Decision (William Emerison Six <billsix@gmail.com>, 2026-12-22)

The asm was made to match the C for items 1–6, the output changing where it had to. Item
7 went the other way: the maintainer moved the examples to reading stdin on purpose
(commit `28b31e36`, 2026-05-18, "updated examples to read from stdinput or file") and
`binary-search.c` was never updated, so the C was changed to read its array from stdin
like the asm.

## What was done

1. `transforms/rev/rev.asm`: the trailing partial line (input not ending in `\n`) is
   printed by `jal flush_reversed`, as in the C, so it now ends in `\n`. The inline
   backward walk and its `(i)` row went away.
2. `recursion/queens/queens.asm`: with more than one argument it prints the C's
   `usage: queens [N]` (new `argsMsg`) in place of the range message.
3. `fileio/cat/cat.asm`, `fileio/cp/cp.asm`: `n` is stored before the `n <= 0` test, and
   main returns `n < 0` (`slt $v0, $t0, $zero`), so a failed read exits 1. cp also
   closes `src` after printing its "cannot create" message, the C's order (not on the
   list; the same kind of difference as item 4).
4. `fileio/cksum/cksum.asm`: the file is closed after the result line is printed.
5. `transforms/tail/tail.asm`: `cur_line_len` is the `.data` word `curLineLen`
   (initialized 0, never reset at startup, as a C static), with a row in the global
   SYMBOL TABLE; main's frame shrank from 40 to 32 bytes. `tail-dynamic.asm` had the
   same difference (its C also has a file-scope `cur_line_len`) and got the same change;
   its `ring_len`/`ring` slots moved up to `-36`/`-40($fp)` and the frame to 44 bytes.
6. `transforms/strings/strings.asm`: `pending[4]` lives in main's frame at
   `-16..-13($fp)` (the frame's unused slot), addressed with `addiu $t2, $fp, -16`; the
   file no longer has a `.data` section or a global table.
7. `algorithms/binary-search/binary-search.c` reads up to `MAX_N` (256) ints with
   `read_int_from_stdin` into `static int data[MAX_N]`, counting `n`, and passes `n` to
   `linear_search(target, n)` and `binary_search(target, n)`, the asm's shape. Its usage
   line is the asm's (`usage: binary-search TARGET   (sorted ints from stdin)`). The
   BUILD AND RUN block adds `../../read-int.c ../../read-char.c` to the gcc line
   (bubble-sort's helpers) and pipes `binary-search.input` into every run; the header
   comment says the array comes from stdin. The asm's comments name `n` and `MAX_N` in
   place of `DATA_LEN`, and its notes about the difference went away.

The pgu examples appendix (`pgu/docs/source/examplesap.rst`) was updated with it: the
binary-search section says the array comes from stdin, includes the new `my_main` lines
(118–142) and gives `lo`/`hi`/`mid`'s frame slots. Its cp and cksum asm excerpts were
anchored with `start-at`/`end-at`: their line ranges had already drifted off the open
calls and the CRC update before this work.

## Output and exit-status changes

- `rev` on input without a final `\n`: the last reversed line now ends in `\n`.
- `queens a b`: `usage: queens [N]   (1 <= N <= 12)` → `usage: queens [N]` (status 1
  both).
- `cat`/`cp` when a read fails (e.g. `cat /`, a directory): exit status 0 → 1.
- `binary-search` (C): reads stdin; with no stdin every search is `not found`; the usage
  line gained `   (sorted ints from stdin)`.
- cksum, tail, tail-dynamic, strings: no output change.

No `*.expected` golden changed: the goldens' inputs end in `\n` and none exercises the
changed error paths.

## Verification

- Each changed demo was run natively and under spim on the canonical input, edge cases
  and error paths (`builddir/cmp/` scratch scripts, not kept): rev (partial last line,
  file, `-`, missing file, too many args), queens (none, 4, 0, 13, two and three args),
  cat and cp (stdin, file, a directory, missing file, uncreatable target, usage), cksum
  (stdin, file, missing file, usage), tail and tail-dynamic (`-n 2`, default, partial
  last line, `-n 0`, missing file, bad flag), strings (golden input, a binary blob, the
  spimulator binary), binary-search (targets 0–10 on `binary-search.input`, six targets
  on the old ten-int array, no args, empty stdin). C and asm agreed on stdout and exit
  status in every case.
- `tools/check_asm_canonical.py --all` and `--symbol-tables` passed; meson suites
  `examples` and `regression` passed (108 tests, `documented-commands` included).

## Found, not changed

- Eleven transforms (`base64`, `cut`, `expand`, `head`, `nl`, `od`, `rev`, `tac`,
  `tail`, `tail-dynamic`, `uniq`) keep the C's `char c` read byte, a local whose address
  goes to `os_read`, in `.data` as `oneByte`. The style guide says such a local gets a
  stack slot (`wc` does it). Done in
  `tasks/archive/2026/12/22/example-asm-read-byte-in-frame.md`.
- `cksum.asm` adds `n` to `len` before its byte loop; the C does it after. The output is
  the same and the asm comment says so.
