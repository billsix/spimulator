# `\\` in a string directive is one backslash

**Completed:** 2026-12-27, on branch `ten-task-batch-2026-12-27`.

**Asked for by:** William Emerison Six <billsix@gmail.com> (created 2026-12-22, go-ahead
2026-12-27).

## What was wrong

`.asciiz "a\\nb"` should be the four bytes `a \ n b`. spimulator made it
`a \ <newline> b`: `decode_string` in `src/scanner.c` had no case for `\\`, so its
`default` copied the first backslash, and the next pass read the second backslash and
the `n` as `\n`.

## Inherited, and fixed

Upstream SPIM has the same behavior: `copy_str` in its `CPU/scanner.l` (read on
2026-12-27 from the SourceForge repository, `spimsimulator`, HEAD) has cases for `n`,
`t`, `"`, `0` to `3` and `X`, and a `default` that copies the backslash. The task
allowed either fixing it or recording a decision to keep it; it is fixed, because no
program can want a newline from `\\n`, and `'\\'` in a character literal already was one
backslash. `tasks/reference/inherited-idiosyncrasies.md` lists only what is still open,
so it has no entry for this.

## What was done

- `decode_string` (`src/scanner.c`) has a case for `\\`: one backslash, two characters
  consumed. Its comment lists the escapes.
- The same case in every port: `_decode_string`
  (`port/python/spimulator_py/scanner.py`), `decode_string` (`port/rust/src/scanner.rs`)
  and `decodeString` (`port/haskell/src/Scanner.hs`), each with an example in its doc
  comment. The Rust doc comment said "`\\` stays two backslashes" and asserted it; that
  is corrected.
- `tests/tt.backslash_escape.s`: self-checking, the bytes of `"a\\nb|"`, `"\\"` and
  `"|\\\"|"`. Registered in `meson.build`, `tests/run-test.sh` and
  `port/harness/corpus.txt`, so each port is compared with the C engine on it.
- `examples/src/lang/spimcc/spimcc.c` still writes a string literal that holds a
  backslash as a `.byte` list. That is correct for any assembler and was left.

## Checks

- The new case failed on the engine before the change (`a \ <newline> b`, "Failed test")
  and passes after it, in C and in the Python, Rust and Haskell ports.
- `meson test`: 448 passed (after rewording three comments in the new file that the
  `symbol_tables` check read as table rows).
