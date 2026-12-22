# Example asm: give the C's read byte `c` a stack slot

**Completed:** 2026-12-22, on branch `example-asm-read-byte-in-frame` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-22, away batch).

**Source:** found while doing `tasks/archive/2026/12/22/example-asm-and-c-disagree.md`
("Found, not changed").

Eleven transforms kept the C's `char c` (a local of `my_main` whose address goes to
`os_read(fd, &c, 1)`) in `.data` as `oneByte`, against the style guide's rule that a
local whose address is taken in C gets a real stack slot
(`tasks/reference/mips-asm-teaching-style.md`, "The stack frame convention").

## Decision (William Emerison Six <billsix@gmail.com>, 2026-12-22)

Convert all eleven: `c` becomes a stack slot in `main`'s frame, as in
`examples/src/transforms/wc/wc.asm`.

## What was done

In each file `oneByte` and its global SYMBOL TABLE row went away; `main`'s table gained
a `c` row (`char`, 1 byte, after the lowest slot); `la $a1, oneByte` became
`addiu $a1, $fp, -N` and each `lb`/`lbu` of `oneByte` a load of `-N($fp)`; the header's
STACK-VISIBLE paragraph names `c` among the stack locals. None of the eleven has a
SNAPSHOT diagram.

| file (`examples/src/transforms/`) | `c` at | main's frame |
| -- | -- | -- |
| `base64/base64.asm` | `-36($fp)` | 32 → 36 |
| `cut/cut.asm` | `-36($fp)` | 32 → 36 |
| `expand/expand.asm` | `-20($fp)` | 16 → 20 |
| `head/head.asm` | `-32($fp)` | 32 (the unused bottom slot) |
| `nl/nl.asm` | `-28($fp)` | 24 → 28 |
| `od/od.asm` | `-28($fp)` | 24 → 28 |
| `rev/rev.asm` | `-24($fp)` | 20 → 24 |
| `tac/tac.asm` | `-32($fp)` | 32 (the unused bottom slot) |
| `tail/tail.asm` | `-36($fp)` | 32 → 36 |
| `tail/tail-dynamic.asm` | `-44($fp)` | 44 (the unused bottom slot) |
| `uniq/uniq.asm` | `-20($fp)` | 16 → 20 |

A grown frame stays a multiple of 4, as the style guide requires; several frames in the
corpus (20, 28, 44 bytes) were already not multiples of 8. Every slot that held a value
before keeps its offset, so the prose offsets in `pgu/docs/source/examplesap.rst` (rev's
`len` at `-16($fp)`, expand's `col`, nl's `line_started`) still hold.

The table, label and instruction edits were made by
`tasks/adhoc/example-asm-read-byte-in-frame/move_read_byte.py` (idempotent: a second run
skipped every file; a one-shot, committed with the work and removed when this task was
archived); the header prose was edited by hand.

## Verification

- Before/after runs under spim (`builddir/cmp/capture.sh`, scratch, not kept): 456 runs
  over the eleven programs — the `.input` file or a tab/binary/no-final-newline mix on
  stdin, empty stdin, `-`, extra arguments, flag variants (`-c` ranges for cut,
  `-n 0/1/3/70` and bad flags for head/tail/tail-dynamic), a file argument, the C source
  as input, a missing file, a directory, `seq 1 1000` and 3000 bytes of the spimulator
  binary. stdout and exit status were identical in every run. The only stderr
  differences were the runs where spim took the demo's `-x` as its own teaching-mode
  flag and narrated the changed instructions.
- `tools/check_asm_canonical.py --all`: every `#CANONICAL` block passed;
  `--symbol-tables`: 222 files, 0 problems.
- `tests/gen-explain-goldens.sh` left every `tests/tt.explain_views.*.expected`
  unchanged (no view golden runs these files).
- `make ci-local` on the work commit: `checks.yml:format` PASS, `checks.yml:test` PASS
  (images built without the layer cache; the test job runs every meson suite, the
  examples' goldens and `documented-commands` included).
- The work was done in a git worktree, whose `.git` file points outside the container's
  mount, so `entrypoint/format-markdown.sh` (`git ls-files`) formatted no Markdown in
  the format gate; the two changed task docs were run through `mdformat` by name.

## Found, not changed

- `pgu/docs/source/examplesap.rst`'s head.asm `literalinclude` ends at
  `sw $v0, -16($fp)             # n`, a line head.asm has not had since commit
  `47cf4407` (the 2026-12-21 bracket conversion; the line now ends `# -'`), so a book
  build cannot find the anchor. Every other transforms anchor in that appendix resolves.
