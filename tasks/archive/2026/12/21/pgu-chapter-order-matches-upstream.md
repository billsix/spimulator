# pgu book: chapters and appendices in upstream's order

**Completed:** 2026-12-21, on branch `pgu-port-review-2026-12-21` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-21).

**Source:** `tasks/archive/2026/12/21/pgu-port-review.md`, finding 1.

`pgu/docs/source/index.rst` kept the order the x86 port's pandoc conversion left:
Records 13th, the appendices numbered as chapters, and `cch.rst` and `guidelines.rst`
(not in the upstream book) in the contents.

## What was done

- The thirteen chapters in upstream's order, `:numbered:`.
- The appendices in an HTML-only toctree and in `latex_appendices` (`conf.py`), so the
  PDF letters them A to I: instructions, system calls, ASCII, C idioms, debugging, the
  port's worked examples (`examplesap.rst`, placed after the debugging appendix, which
  it builds on), history, licence, dedication. The GUI appendix stays dropped, as the
  port decided (`tasks/archive/2026/06/14/port-pgu.md`).
- `cch.rst` and `guidelines.rst` are `:orphan:` with a comment saying why.

## Verification

`tasks/adhoc/pgu-port-review/build_check.sh` (HTML and PDF): no warning from these
pages; the PDF contents read chapters 1 to 13 and appendices A to I.
