# Explain where the stack and heap live, and what the break is

**Done:** 2026-12-10, in the overnight batch the maintainer (William Emerison Six
<billsix@gmail.com>) authorized that day.

## What was done

- **`tasks/reference/memory-layout-stack-heap-break.md`**: the user memory map, the data
  segment and the break (`data_top`; `sbrk` is `expand_data` and returns the old break),
  the stack (below `0x80000000`, grown on demand by doubling up to `-lstack`, the 16 MB
  bad-pointer cut-off), the defaults and the options that change them, what a probe
  program printed, and how it differs from a Unix process. Each claim names the function
  in `src/memory.c`, `src/data.c`, `src/syscall.c` or `src/spim-utils.c` it comes from.
- **The man page's `sbrk` entry** now says where the first break is (`0x10040000`, the
  end of the 256 KB data segment, not the end of the program's data), that `-ldata`
  limits it, and how the stack grows.

## Found while reading (logged for review)

- **The first `sbrk` does not return the end of the program's data.** The break starts
  at the end of a 256 KB segment, so a program's heap begins at `0x10040000` and the
  space between its last datum and there is unnamed. This is upstream SPIM's behaviour
  and was left alone; the doc and man page say it.
- **The stack's starting `$sp` depends on the environment's size**, since
  `initialize_run_stack` copies the environment onto the stack first. Programs that
  print addresses on the stack differ between environments (the tests run under
  `env -i`).

## Decisions taken without the maintainer

- **The explainer went into a reference doc and the man page**, not a new teaching page
  or example: the task named a reference doc as the output, and the man page is where a
  student meets `sbrk`.

## Verification

The probe values were read from the C engine in the `spimulator` image
(`make shell-exec`); `groff -ww` clean; `man_page_coverage` and the format gate pass.
