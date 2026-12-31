# Software ALU: one `#ifdef` inside each `arithmetic_*` function

**Created and completed:** 2026-12-11 (William Emerison Six <billsix@gmail.com> asked
for it; the agent did it in the overnight batch on branch `software-alu-followups`, in
the same commit as `tasks/archive/2026/12/11/software-alu-regular-functions.md`).

**Rule:** the C coding standard's "an `#ifdef` that selects an implementation goes
inside each function's body" (github.com/billsix/runClaudeInContainer
`tasks/reference/coding-standards/c-coding-standard.md`, added by its
`tasks/archive/2026/12/11/c-ifdef-inside-each-function.md`).

## What was done

`include/alu.h` had defined each of the seventeen `arithmetic_*` functions twice, under
one file-level `#ifdef SPIM_SOFTWARE_ALU` and its `#else`. Each is now defined once, in
`src/alu.c`, with the `#ifdef SPIM_SOFTWARE_ALU` / `#else` / `#endif` inside its body:
the bit-level `alu_*` call first, the host code (restored by
`tasks/archive/2026/12/11/software-alu-restore-host-path.md`) second.

## Verification

Both builds (default, and `-Dsoftware_alu=true`) passed
`meson test --suite alu --suite regression`, 60 of 60 each (including `dispatch_check`
and `designated_init_check`, which read `src/alu.c`), and `entrypoint/format.sh` passed.
`make ci-local` runs once at the end of the batch.
