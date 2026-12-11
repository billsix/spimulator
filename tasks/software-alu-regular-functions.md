# Software ALU: regular functions, not `static inline`

**Created and completed:** 2026-12-11 (William Emerison Six <billsix@gmail.com> asked
for it: the software ALU is for learning, so its speed does not matter; the agent did it
in the overnight batch on branch `software-alu-followups`, in the same commit as
`tasks/archive/2026/12/11/alu-ifdef-inside-each-function.md`).

## What was done

The `arithmetic_*` functions are ordinary functions: declared in `include/alu.h`,
defined in `src/alu.c` next to the gate-level `alu_*` functions they call, so a student
can step into one in a debugger, break on it, and find both versions of an operation in
one `.c` file. `include/alu.h` has no `static inline` left, and `<stdckdint.h>` moved
from it to `src/alu.c`. `alu-check` and `spimulator` both compile `src/alu.c` with the
core flags, so the `SPIM_SOFTWARE_ALU` test inside each function follows
`-Dsoftware_alu` in both.

The default build now makes a call per integer instruction. The regression suite passed
in both builds; its timing was not compared against the inline version.

## Verification

As in `tasks/archive/2026/12/11/alu-ifdef-inside-each-function.md`: both builds 60 of 60
on the `alu` and `regression` suites, `entrypoint/format.sh` clean.
