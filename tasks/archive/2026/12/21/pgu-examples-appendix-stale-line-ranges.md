# pgu book: the worked-examples appendix includes the wrong lines

**Completed:** 2026-12-21, on branch `pgu-port-review-2026-12-21` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21: "use your discretion").

**Source:** `tasks/archive/2026/12/21/pgu-port-review.md`, finding 6 (found by the
review's build).

`pgu/docs/source/examplesap.rst` shows its examples with 68 `literalinclude`s that pick
`:lines:` out of `examples/src/`. All 68 were written at `23fa3110` (2026-05-24); the
examples have changed since (header comments, the SYMBOL TABLE blocks, the 2026-10/11
stack-visible asm sweeps such as `ba58522c`), and 67 of the 68 ranges no longer held the
text they were written for. One pointed past the end of its file (`rot13.asm`, 79-119 of
108 lines: the build's only warning); the rest showed the wrong slice of code under the
prose that explains it.

## What was done

- `tasks/adhoc/pgu-port-review/check_line_ranges.py` found the stale ranges by comparing
  each range's text at the commit that wrote it (`git blame`) with its text now.
- `tasks/adhoc/pgu-port-review/repoint_line_ranges.py` aligned each file's old and new
  versions (difflib opcodes; a range boundary inside a rewritten stretch takes the whole
  stretch) and rewrote the option. 34 became `:start-at:` with `:end-at:` or
  `:end-before:` on a line that Sphinx's search finds first, so a later edit to the file
  does not move them; 33 stayed `:lines:` with new numbers, where no boundary line was
  unique (a C function's `int my_main(...)` also appears in its header comment, and its
  closing brace has no unique successor).
- Each new range was checked against the old text (share of the old lines it still
  holds, and its first and last lines). The C ranges and the unchanged asm keep 75-100%
  of their lines; the asm the sweeps rewrote keeps 20-70%, the same routine in its new
  form.

## Not done

The prose around the asm listings still describes the code before the stack-visible
sweeps (for example "The counter lives in a temporary `$t0`" in print1through10, where
the counter now lives at `-8($fp)`). That needs each section reread against its code:
`tasks/archive/2026/12/21/pgu-examples-appendix-prose-after-asm-sweeps.md`.

## Verification

The build (`tasks/adhoc/pgu-port-review/build_check.sh`) has no warning.
