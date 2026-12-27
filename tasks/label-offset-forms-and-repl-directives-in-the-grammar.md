# Decide: accept `label-4`, `4+label` and a directive at the prompt?

**Status:** proposed — needs a decision

**Priority:** 7

**Difficulty:** 4

**Created:** 2026-12-27, by the agent in the batch the maintainer (William Emerison Six
<billsix@gmail.com>) authorized that day, as the follow-up to
`tasks/archive/2026/12/27/port-rust-label-offset-forms-and-repl-directive.md`.

## BLUF

Three inputs a student may type are rejected by the C engine and, the same way, by all
three ports. Each has a spelling that works. Done means a decision per input (accept it,
or keep the error), and for each one accepted: the C grammar changed, every port
following, and its harness case in `port/harness/` updated from "all engines reject it"
to a run that checks the value.

## Context

Measured on 2026-12-27 in the project's image, the same in the C engine and the Python,
Haskell and Rust ports. The harness holds each input today: `label_minus_no_space` and
`value_plus_label` in `port/harness/corpus.txt` (files `tests/tt.label_minus_no_space.s`
and `tests/tt.value_plus_label.s`) and the session
`port/harness/repl_corpus/directive_line.in`.

| Input | Result | The spelling that works |
| -- | -- | -- |
| `addiu $t0, $t1, size-4` | "Extra tokens after instruction", exit 2 | `size - 4` |
| `lw $t0, 4+table` | "Expected integer after '+'", exit 2 | `table+4` |
| `.word 1` at the prompt | "Unknown spim command" | none for a directive; `. nop` assembles an instruction |

Causes, all in the C engine (`src/scanner.c`, `src/parser.c`, `src/spim.c`):

1. The scanner reads `-4` as one integer, so the parser never sees `label - value`. The
   data-directive parser has the same shape; read
   `tasks/compute-label-differences-in-data.md` before changing it.
2. `parse_absolute_address` takes a `+` after an integer and wants a second integer, so
   the `ABS_ADDR '+' ID` branch of `parse_address` is never reached (a comment there
   says so).
3. The prompt's `.` command wants a `.` followed by a space; a directive scans as its
   own token. The help line reads ". -- Rest of line is assembly instruction to
   execute", which is true of an instruction and says nothing of a directive.

Upstream SPIM was not checked for any of the three.

## Open questions

1. Should `label-4` (no spaces) mean label minus 4? Recommended: yes; it is the spelling
   every other assembler takes.
2. Should `4+table` be accepted as an address? Recommended: yes; the branch for it is
   already written and only unreachable.
3. Should a directive typed at the prompt be assembled? Recommended: no change to the
   engine, and say in the help line that the `.` command takes an instruction.
