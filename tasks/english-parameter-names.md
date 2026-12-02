# Spell out parameter names in the OS functions and the rest of the code

**Status:** in progress — phase 1 (OS, I/O and library functions) and phase 2a (the engine) done 2026-12-02; phase 2b (the examples' own functions) waits on open question 1
**Priority:** 5
**Difficulty:** 6
**Created:** 2026-12-02 (William Emerison Six <billsix@gmail.com>)

## BLUF

With Emacs inlay hints on (`tasks/emacs-lsp-inlay-hints.md`), every call shows its parameter names,
so those names should read as English: `file_descriptor`, not `fd`; `buffer`, not `buf`. Rename the
parameters of the OS functions first (the examples' `os.h`/`io.h` and their implementations), then
the parameters of the other functions in the examples and the engine. Done means no abbreviated
parameter name remains in the files swept, each example still matches its `.expected`, and the
engine's gates pass.

## Context

- Request (William Emerison Six <billsix@gmail.com>, 2026-12-02): "give the OS functions, and pretty
  much all functions, more English-like parameter names. For instance, instead of the letters FD,
  file descriptor would be better."
- The method for a rename sweep: runClaudeInContainer `tasks/reference/spelled-out-names-sweep.md`
  (repo checks first, per-language rename and proof mechanics).
- The engine's vocabulary of spelled-out names, and what stays short and why:
  `tasks/reference/spelled-out-names-glossary.md`. Reuse its spellings in the examples.
- The engine core already spells out names (`CLAUDE.md`, C rules). The examples (`examples/src/os.h`,
  `io.h`, `lib/`) are where the short names are.
- Parameter names are not externally bound in C (a prototype's names are not part of the ABI), so a
  rename does not break a caller. Do not rename the MIPS syscall numbers or anything a hand-written
  `.asm` refers to by label.
- The ports (`port/`) mirror the C engine; their parameter names follow their own language's naming.
  Scope here is the C examples and the C engine.

## Plan

1. List abbreviated parameter names with a discovery script under
   `tasks/adhoc/english-parameter-names/` (clang AST dump of `ParmVarDecl` names, or a grep of
   prototypes), saved to `data/`.
2. Rename in `examples/src/os.h`, `io.h` and their definitions first; update the `.asm` comments that
   name the parameters.
3. Then the rest of `examples/src/` and the engine's remaining abbreviations.
4. Gate: `make test`, examples suites, `make format`.

## Progress

**Phase 1, done 2026-12-02 (agent, overnight batch).** Parameters of the functions every demo calls:
`os.h` (`os_read`/`os_write`/`os_close`: `fd` → `file_descriptor`, `buf` → `buffer`, `len` →
`length`; `os_brk`: `addr` → `address`, in every architecture's block), `io.h` and its `.c` files
(`s` → `string`, `c` → `character`, `out` → `result`), `lib/libstr` (`dst`/`src` →
`destination`/`source`, `n` → `count`, `s` → `string` or `memory`, `c` → `character` or `byte`,
`strcmp`'s `a`/`b` → `left`/`right`), `lib/libctype` (`c` → `character`) and `lib/libstdlib`
(`s` → `string`, `x` → `value`, `fn` → `function`, `bsearch`'s `base`/`nel`/`width`/`cmp` →
`array`/`element_count`/`element_size`/`compare`). The library `.asm` files' comments (headers,
C transcriptions, per-instruction notes) follow; no instruction changed. Locals (a demo's own `int
fd`) are not parameters and keep their names. Verified: standalone build clean, `meson test`
examples + regression 98 of 98, `tools/check_asm_canonical.py --all` all pass, `os.h` compiles with
`clang --target` for i386, x86_64, aarch64, arm and mips. Discovery: `discover.py BUILDDIR` (clang
`-ast-dump=json` `ParmVarDecl`s; the per-name counts of the 1,432 parameters are in
`tasks/adhoc/english-parameter-names/data/parameters.tsv`); rename: `rename_library_parameters.py`
(idempotent; a one-letter name is renamed in comments only where it touches C punctuation, so
English words survive, and a path such as `musl src/string/` is left alone).

**Phase 2a, the engine, done 2026-12-02 (agent, overnight batch).** About 70 parameters in `src/`
and `include/`, each spelled by its role (the table is in `tasks/reference/spelled-out-names-glossary.md`,
"Parameter names"): `out` → `output` (a `FILE*`), `result` (a pointer the function fills, a scanner's
token) or `destination`; `on` → `enabled`; `n` → `count`, `condition_code`, `alignment_power`, `size`
or `value`; `s` → `string`, `message`, `source`, `snapshot` or `segment`; `e` → `expression` or
`event`; `v1`/`v2` → `multiplicand`/`multiplier`; and the rest. Kept: the English words `at`, `to`,
`min`, `max`, `key`, `low`; readline's `start`/`end`; the multiply's locals (decision 5). Script:
`rename_engine_parameters.py` (it reuses phase 1's matching rules, measures a function's span with
string literals blanked, since the JSON printer's `"{"` threw the brace count off, and writes nothing
when a new name collides with one in use; idempotent). Verified in the `spimulator` image through `make
shell-exec`: clang-format, the build with zero warnings (core `-Werror`), and all 385 meson tests. Five
`port-haskell` tests first timed out on the cold ghc build the image normally does beforehand (the race
in `port/README.md`) and passed, 97 of 97, once the binary existed.

**Phase 2b, next.** The examples' own functions (about 60 sites): `bubble_sort(a, n)`, `gcd(a, b)`,
`mxPlusB(m, x, b)`, `queens` `row`/`col`, `cut`'s `lo`/`hi`, `od`'s `off`, `calc`/`rpn` `eval(expr)`
and `make_binop(op, ...)`, `comm`'s `read_line(fd, buf, cap)`. Each paired `.asm`'s SYMBOL TABLE names
these parameters, so its rows and comments change with the C (the rename script's asm rule needs
extending from the library header shape to the demos' tables), and `tools/check_asm_canonical.py
--all` must still pass.

Found while sizing it (2026-12-02): `argc`/`argv` stay (C's own names). About 45 parameters remain in
some 30 demos. Their paired `.asm` files spell each name into hand-aligned SYMBOL TABLE rows, the
stack-frame SNAPSHOT boxes and C-transcription comments, sometimes for a function the asm inlines into
`main` (`gcd.asm` keeps `a` and `b` in `main`'s frame), and a one-letter name such as `a` is also an
English word in those comments. So each demo is a hand edit plus a re-alignment checked by
`tools/check_asm_canonical.py --all`, not a script run. Many of the names are math-style, which the
engine keeps by glossary decision 5, hence the question below.

## Open questions

1. **Do the examples' math-style parameter names stay, by glossary decision 5?** The math-style ones:
   `gcd(a, b)`, `mxPlusB(m, x, b)`, `factorial(n)`, `fib_iter(n)`/`fib_rec(n)`, `hanoi(n, src, dst,
   tmp)`, `queens`'s `safe(row, col)`/`solve(row)`. Recommendation: yes, they stay (they match the
   formula or the puzzle's own vocabulary), and phase 2b renames the rest: `bubble_sort`/`print_ints`
   `(a, n)` → `(array, count)`, `comm`'s `read_line(fd, buf, cap)` → `(file_descriptor, buffer,
   capacity)` and `line_cmp(a, b)` → `(left, right)`, `cut`'s `parse_range(s, lo, hi)` → `(text, low,
   high)`, `od`'s `print_offset(off)` → `(offset)` and `print_byte_c(b)` → `(byte)`, `uniq`'s
   `lines_equal(a, alen, b, blen)` → `(left, left_length, right, right_length)`, `str_eq(a, b)`/`(s1,
   s2)` → `(left, right)`, `is_dash(s)` → `(string)`, `is_operator(c)`/`emit(c)` → `(character)`,
   `eval(expr)` → `(expression)`, `make_binop(op, ...)` → `(operator, ...)`, `cksum_of(data, len)` →
   `(data, length)`, `print_result(idx)` → `(index)`, `print_padded(n)` → `(number)`,
   `flush_reversed(len)` → `(length)`.
