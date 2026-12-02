# Spell out parameter names in the OS functions and the rest of the code

**Done:** 2026-12-02 (agent; request and decisions: William Emerison Six
<billsix@gmail.com>, 2026-12-02)

With Emacs inlay hints on (`tasks/archive/2026/12/02/emacs-lsp-inlay-hints.md`), every
call shows its parameter names, so they now read as English: `file_descriptor`, not
`fd`; `buffer`, not `buf`. The examples' OS, I/O and library functions, the engine
(`src/`, `include/`) and the examples' own functions were swept. The vocabulary, and
what stayed short and why, is `tasks/reference/spelled-out-names-glossary.md`
("Parameter names").

Request (William Emerison Six <billsix@gmail.com>, 2026-12-02): "give the OS functions,
and pretty much all functions, more English-like parameter names. For instance, instead
of the letters FD, file descriptor would be better."

## Decisions

- Parameter names are not externally bound in C (a prototype's names are not part of the
  ABI), so a rename breaks no caller. MIPS syscall numbers and every label a
  hand-written `.asm` uses stay. The ports (`port/`) follow their own languages and were
  out of scope.
- **Math-style names stay** (William Emerison Six <billsix@gmail.com>, 2026-12-02;
  answer: "yes"), in the examples as in the engine (glossary decision 5): `gcd(a, b)`,
  `mxPlusB(m, x, b)`, `factorial(n)`, `fib_iter(n)`/`fib_rec(n)`,
  `hanoi(n, src, dst, tmp)`, `queens`'s `safe(row, col)`/`solve(row)`. `argc` and `argv`
  stay too.
- A one-letter name is renamed in comments only where it touches C punctuation (`*a`,
  `a[`, `(a,`), so English words such as "a" survive; a demo's locals keep their names.

## What changed

1. **The functions every demo calls**: `os.h` (`fd`/`buf`/`len`/`addr` in every
   architecture's block), `io.h` and its `.c` files, `lib/libstr`, `lib/libctype`,
   `lib/libstdlib`, and the library `.asm` comments (headers, C transcriptions,
   per-instruction notes); no instruction changed.
2. **The engine**: about 70 parameters, each spelled by its role (`out` → `output`,
   `result` or `destination`; `on` → `enabled`; `n` → `count`, `condition_code`,
   `alignment_power`, `size` or `value`; `v1`/`v2` → `multiplicand`/`multiplier`; and
   the rest). Kept: the English words `at`, `to`, `min`, `max`, `key`, `low`, and
   readline's `start`/`end`.
3. **The examples' own functions** in 29 demos: `bubble_sort`/`print_ints`
   `(array, count)`, `comm`'s `read_line(file_descriptor, buffer, capacity)` and
   `line_cmp(left, right)`, `cut`'s `parse_range(text, low, high)`, `od`'s
   `print_offset(offset)` and `print_byte_c(byte)`, `uniq`'s
   `lines_equal(left, left_length, right, right_length)`, `str_eq(left, right)`,
   `is_dash(string)`, `is_operator`/`emit(character)`, `eval(expression)`,
   `make_binop(operator, ...)`, `cksum_of(data, length)`, `print_result(..., index)`,
   `print_padded(number, ...)`, `flush_reversed(length)`, and the five top-level demos'
   `string`/`character`/`result`. Ten paired `.asm` files changed where they have their
   own routine for the function: its header, SYMBOL TABLE rows (re-aligned by hand in
   `comm.asm` and `cksum-core.asm`) and comments. The other demos inline the function
   into `main`, where the names are `main`'s own locals.

Scripts (one-shot, removed at archive): `discover.py` (clang `-ast-dump=json`
`ParmVarDecl`s; it counted 1,432 parameters), `rename_library_parameters.py`,
`rename_engine_parameters.py` (it blanked string literals before measuring a function's
span, since the JSON printer's `"{"` threw the brace count off) and
`rename_example_parameters.py`, each idempotent and refusing to write when a new name
collided with one in use. Their history is in git.

## Verification

All in the `spimulator` image through `make shell-exec`: clang-format; the build, with
zero warnings in the touched code (core `-Werror`); all 385 meson tests (examples,
regression, the three port suites); and `tools/check_asm_canonical.py --all`. Phase 1
also compiled `os.h` with `clang --target` for i386, x86_64, aarch64, arm and mips. In
phase 2a five `port-haskell` tests first timed out on a cold ghc build (the race in
`port/README.md`) and passed, 97 of 97, once the binary existed.
