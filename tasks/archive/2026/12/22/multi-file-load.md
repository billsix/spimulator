# Shared library .asm files for the demos (multi-file load follow-on)

**Completed:** 2026-12-22 (William Emerison Six <billsix@gmail.com>, overnight batch)

**Priority:** 5

**Difficulty:** 5

**Created:** 2026-07-07

## What it was

The maintainer asked (2026-07-07) whether spimulator can load a library file and a main
file into one program. It already could: `spimulator -f lib.s -f main.s` (and two REPL
`load`s) assemble into shared segments and a `jal` resolves across the files;
`tests/tt.multifile.s` pins it. What remained was the library work on top of it: the
musl-derived `lib/libstr` (`tasks/archive/2026/09/02/libstr.md`), then a sweep that
moves the routines the demos each carried a private copy of into one shared file.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-22)

1. De-duplicate both sides together: the demo's C calls the shared library function and
   its asm `jal`s the shared `.asm`. A demo whose lesson is the routine itself keeps a
   private copy, decided per demo and recorded.
2. Fold `count_chars` into a shared `strlen`.
3. `.globl` visibility: not now; a proposed task only if the sweep hits a real label
   collision.
4. No library search path: each demo's documented commands list its `-f` files.
5. Further musl tranches: only those the mini C compiler needs and the library lacks.
6. Done before the compiler step of `tasks/mini-c-compiler.md`.

## What was done

- **`count_chars` folded into `strlen`.** `examples/src/count-chars.c` is gone;
  `print_string` counts with `lib/libstr`'s `strlen`, `io_lib` links `libstr` in
  `examples/src/meson.build` (the Makefile's link line already had `libstr.a` after
  `libio.a`), and every documented gcc line compiles `../../lib/libstr/libstr.c` in its
  place (61 demos). The asm side was unaffected: its `print_string` is syscall 4.
- **`parse_int`** — `examples/src/string-to-int.asm`, the asm half of `string-to-int.c`.
  The 13 demos with a private `atoi:` (binary-search, fizzbuzz, pascals-triangle, sieve,
  factor, gcd, seq, fibonacci, hanoi, queens, head, tail, tail-dynamic) load it and
  `jal parse_int`, the C's name.
- **`print_uint`** — `examples/src/print-uint.asm` (cksum-1-stdin, cksum, cksum-core,
  cksum-core-test, factorial). Its buffer is 17 bytes: the private copies stored the NUL
  that syscall 4 needs one byte past their 16-byte `digitsBuf`.
- **`strcmp`** — head, tail and tail-dynamic call `lib/libstr`'s `strcmp` in C and asm
  in place of their private `str_eq` and `is_dash` (`strcmp(argv[1], "-n") == 0`,
  `strcmp(file_arg, "-") != 0`); comm's `line_cmp` was musl's `strcmp` already and is
  now the library's. The comparison of a call's result with 0 stays inline (one branch
  on `$v0`, the shape `str_eq` had). tail.asm's new `"-"` string sits at the end of its
  `.data`, so `ringLen` stays word-aligned.
- **`print_double`** — `examples/src/print-double.c`, `.h` and `.asm`, used by rpn,
  rpn-eval, rpn-eval-test, calc-sdt, calc-tree, calc-eval and calc-eval-test. Its own
  header, not `io.h`, because the rungs that keep a private `static` copy would clash
  with a declaration in `io.h`. calc-sdt's copy was a stack-visible version; it now uses
  the register-based shared one.
- **Kept private, on purpose:** `arguments/factorial`'s `atoi` (walking through it is
  that demo's lesson); `algorithms/rpn/rpn-3-float` and `lang/calc/calc-6-float`'s
  `print_double` (the rungs that introduce it); `extras/testStringsForEquality`'s
  `str_eq`/`streq` (string equality is its subject); the calc and rpn ladders'
  `advance`, `skip_blanks` and `is_operator` (each rung's tokenizer works on that rung's
  own globals and grows with the ladder); uniq's `lines_equal` (it compares
  length-counted buffers, not NUL-terminated strings).
- **Loading.** Each converted demo names its shared files in its documented commands, in
  the example invocations of its `.asm` header, in its `run-demo.sh` case and in a new
  `load:` line of its `#CANONICAL` block, which `tools/check_asm_canonical.py` now reads
  (paths relative to the demo's folder). A shared file's internal labels start with its
  routine's name, so no label collided and decision 3 needed no task.
- **tail-dynamic's golden run.** With a shared file loaded first, every file is named
  with `-f`, and spim then warns about the program's `-n` on stderr
  (`tasks/spim-warns-on-program-flags-after-dash-f.md`); a bare last file is taken as
  the program name, not loaded. Its `run-demo.sh` case keeps spim's stderr out of the
  compared output.
- **Musl tranches (decision 5): none added.** The compiler's runtime needs, as
  `tasks/mini-c-compiler.md` plans it (string compare and copy, character classes,
  number parsing, memory fill), are already in `libstr`, `libctype` and `libstdlib`.
  Anything its build turns up goes in with that work.
- Docs: `tasks/reference/mips-asm-teaching-style.md` ("Shared leaf helpers", the `load:`
  key), `tasks/reference/example-c-teaching-style.md`, `examples/READING-ORDER.md`
  (fizzbuzz is now the first demo that loads a second `.asm`), `CLAUDE.md` and the pgu
  appendix (`pgu/docs/source/examplesap.rst`: head's `my_main` range, the commands and
  the `atoi` prose).

## Verification

- `tasks/adhoc/multi-file-load/capture.sh` (removed when this task was archived; it is
  in commit 8f7d1532 with the other scripts) ran 103 cases (`cases.txt`: each converted
  demo on its canonical input, edge cases, error paths and extra calculator inputs with
  nan, inf and negatives) on the asm under spim and on the native C binary, once against
  a snapshot of the tree and binaries taken before the edits and once after. The two
  captures were identical, stdout and exit status.
- `tools/check_asm_canonical.py --all` (50 PASS) and `--symbol-tables` (225 files, no
  problems); meson suites `examples` and `regression` (108 OK, `documented-commands`
  included); the port suites' demo and documented-command tests all passed (the only
  failures were 7 regression cases per port timing out at 10 s, the cold-start race
  `CLAUDE.md` describes for a run without the image's prebuilt port binaries; the
  image-build gate covers them); `make -C examples/src` (the Makefile build) succeeded;
  the pgu HTML build had no warnings. clang-format (by name), ruff and mdformat ran on
  the changed files: in a worktree the container cannot run git, so `make format` would
  skip files.
- The scripts (`dedup.py`, `strcmp_switch.py`, `print_double_c.py`) were each run twice.
  The second run of `strcmp_switch.py` was not a no-op on `tail.asm`, whose `dashStr`
  had been moved by hand to the end of `.data`: it inserted a second one, and the work
  commit shipped with `tail.asm` failing to assemble. `check_asm_canonical --all` caught
  it in the next gate run, and commit d409d60b removed the copy (the meson `examples`
  suite runs only `tail-dynamic`, not `tail`).
