# Exercises on the practice view in the book's appendix

**Completed:** 2026-12-21, on branch `engine-ports-teaching-mode` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21).

**Source:** "Not done" in `tasks/archive/2026/12/20/explain-levels-redesign.md` ("The
book chapter's exercises on the practice view are not written").

The appendix described the practice view (`-practice`, `-practice=unmarked`) but set no
questions on it, though the design's third goal (knowing what to ignore) is what the
view is for.

## What was done

- `pgu/docs/source/examplesap.rst` gained "Practice: the register display", after the
  `-explain=1` trace in the `print1through10` section: the marked display for the second
  pass through `i++` (lines 102 to 105, then line 88), four questions on it, the
  unmarked display for lines 92 and 93 of the third pass, two questions on that, and the
  answers. "Reading `-explain` output" points to it.
- The questions ask what a debugger asks of the reader: why a written register is not
  starred (it already held the value), where `i` lives (the `*memory` line, and
  `-8($fp)` worked out from `fp`), what `i` is after the store, which line the `pc`
  points at, which register changed with nothing marking it, and what the next
  `syscall` prints.

## Decisions (the agent, 2026-12-21)

- **`print1through10`**: the appendix already traces it at `-explain=1`, its loop is
  short, and its variable lives in a stack slot, so the display shows both a register and
  a store.
- **The traces are cut**: the four rows that hold 0 throughout (`t4` to `k1`) are shown
  as `...`, with a sentence saying so, and trailing spaces are dropped. Every other
  character is what `env -i spimulator -practice -f print1through10.asm` printed on
  2026-12-21 (and `-practice=unmarked`), run in the image.

## Verification

Each displayed row was copied from a fresh run, and the answers were checked against
it. The file parses with docutils with no errors beyond the Sphinx-only roles and
directives (`ref`, `literalinclude`) it already used. The book was not built
(`BUILD_DOCS` is off in the working image).
