# Make the example C use only constructs that the paired assembly has

**Done:** 2026-12-23

**Created:** 2026-12-22 (William Emerison Six <billsix@gmail.com>)

The example C used constructs its paired assembly does not have, or has in another form:
the maintainer named `static` locals and string literals. All such constructs were
listed, the style docs got a rule for each, and the C was changed.

## What was done

- **The list** is `tasks/reference/example-c-assembly-mismatches.md`, made from clang's
  syntax tree and a reading of the assembly. The rules are in
  `tasks/reference/example-c-teaching-style.md` ("Only what the assembly has") and rule
  6 of `tasks/reference/spimc-subset.md`.
- **The C**, one commit per group: string literals became named file-scope arrays;
  `static` locals moved to file scope, and `sizeof` of a variable became a number or a
  `#define`; `++` and `--` became statements; `?:`, `switch` and `enum` became `if`
  chains and `#define`s, and `tee`'s second loop got its own `j`.
- **The assembly's instructions did not change.** Its brackets and SYMBOL TABLE rows
  quote the new C.
- **The book:** `pgu/docs/source/examplesap.rst` includes regions of these files by line
  number, so its ranges were moved with each commit.
- **`spimcc`** did not read `char name[] = "..."` at file scope, only a numbered length.
  It now takes the length from the initializer, for `int` arrays too.

## Decisions

- Names are the assembly's labels, so one search finds both.
- `sieve` and `pascals-triangle` had two different usage texts in C and one in the
  assembly; the C now prints the assembly's.
- `nologin` prints its message with `print_string`, the system call its assembly makes,
  so its build command now names the two files that need.
- `pgu/`'s C was left alone: it is the book's own code.
- The exceptions kept are listed in the reference document.

The work did not stop for a commit by the maintainer after the list, as first planned:
the later instruction (William Emerison Six <billsix@gmail.com>, 2026-12-23) was to work
the tasks through on a branch. The list is its own commit.

## Verification

The examples suite passed on every commit with its goldens unchanged, `spimcc`'s test
among them, and `tools/check_asm_canonical.py --symbol-tables` found no problem. The
full suite passed on the result.
