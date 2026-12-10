# Make the man page and docs cover the full feature set

**Done:** 2026-12-10, in the overnight batch the maintainer (William Emerison Six
<billsix@gmail.com>) authorized that day.

## What was done

`Documentation/spimulator.1` was checked against the code.

- **Options:** every flag `main` in `src/spim.c` accepts was already in the page,
  `-explain`'s `-x`/`-x=N` short forms included. Nothing documented was missing from the
  code.
- **Prompt commands:** the page had none beyond "type `help`". A new section, THE
  PROMPT, lists every command of `spim_commands` and the `help` text: `read`/`load`,
  `run`, `args`, `step`, `continue`, `print`, `print_symbols`, `print_all_regs [hex]`,
  `reinitialize`, `breakpoint`/`delete`/`list`, `dump`/`dumpnative`, `disasm`, `.`,
  `help`/`?`, `exit`/`quit`, plus prefix abbreviation and the repeat-on-empty-line rule.
- **System calls:** a new section, SYSTEM CALLS, lists all 17 of
  `include/spim-syscall.h`, each with its registers, written from `src/syscall.c` (the
  `$a3` end-of-input flags of `read_int` and `read_string`, `read_character`'s `-1`,
  `sbrk` returning the old break, `open`/`read`/`write`/`close` passing through to the
  host).
- **The check:** `tools/check_man_page.py` reads the options
  (`strings_equal(argv[i], …)` and the `-explain=`/`-x=` prefixes), the `spim_commands`
  table and the syscall names, undoes the roff escapes, and fails naming each one the
  page does not mention. It runs as the meson regression test `man_page_coverage`.
  Before the new sections it reported 11 prompt commands and every syscall missing;
  after, nothing.
- **README.md** points to the man page from the Linux build steps
  (`man ./Documentation/spimulator.1`).

## Decisions taken without the maintainer (logged for review)

- **Syscall names in the page come from the header's macros** (`print_character`, not
  explain mode's `print_char`), so the check can find them without a second table.
- **The check is a name check, not a description check**: it cannot tell a stale
  description from a right one, only a missing name.
- **The engine ports' man pages**: they have none; the page already says they take the
  same options except `-explain`.

## Verification

`groff -man -Tutf8 -ww -z` reports no warnings; `man_page_coverage` passes (and failed
on the old page); `entrypoint/format.sh` clean.
