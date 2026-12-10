# More indirect references in the teaching tests; name the syscall constants in explain mode

**Done:** 2026-12-10, in the overnight batch the maintainer (William Emerison Six
<billsix@gmail.com>) authorized that day.

## What was done

1. **Indirect references in `tests/tt.explain.s`**, a new section after the `j` test: a
   pointer to a pointer (`pptr` → `ptr` → `src`, three loads, each through the address
   the one before found), a store through a computed address (`arr[2] = 20`, the address
   built with `sll` and `addu`), a jump table (`jr` through an address loaded from
   `jtable`, landing on `case1`), and a function-pointer table (`jalr` through
   `ftable[1]`, `square_hb`). The file's header lists the new category. The golden
   `tests/tt.explain.expected` was regenerated; its diff is the new section's narration
   plus every later address shifted, and the new steps were read and are right (the
   loads show each address and word, `jr $t2` names `case1`'s address as the
   destination). The program's stdout is unchanged (`$v0` and `$a0` are set again before
   the printing syscalls).
2. **The parser's indirect forms**, checked in the C engine and all three ports:
   `label($reg)`, `label+constant($reg)` and `($reg)` with no offset each read the word
   at the sum they name. A new regression case, `indirect_forms`
   (`tests/tt.indirect_forms.s`, prints `20 30 10 20`), pins them in every engine; the
   explain test covers `N($reg)` already.
3. **`explain_syscall` switches on the `include/spim-syscall.h` names**
   (`PRINT_INT_SYSCALL`, `PRINT_STRING_SYSCALL`, `READ_INT_SYSCALL`,
   `READ_STRING_SYSCALL`, `EXIT_SYSCALL`, `PRINT_CHARACTER_SYSCALL`). Why they were bare
   numbers: no reason was found; the agent that wrote explain mode wrote the numbers
   from the syscall table, and `src/explain.c` did not include the header that names
   them.

## Decisions (the maintainer's, 2026-11-14)

- **The bare-constant switch is `explain_syscall`** (William Emerison Six
  <billsix@gmail.com>, 2026-11-14). The request's "quad generated code" was dictation of
  "Claude-generated code": much of explain mode was written by the agent.
  `explain_syscall`'s `switch (v0)` uses `case 1:`, `4`, `5`, `8`, `10`, `11`, while
  `include/spim-syscall.h` already names every call (`PRINT_INT_SYSCALL`,
  `READ_INT_SYSCALL`, ...). The other bare-number switches in the core need no change:
  `switch (step)` in `src/explain.c` counts teaching steps, and `src/run.c`'s LWL/LWR
  switches are byte offsets.
- **Cover every indirect form** (William Emerison Six <billsix@gmail.com>, 2026-11-14):
  pointer-to-pointer loads, a jump table (`jr` through a loaded address), function
  pointers (`jalr` through a table), and stores through a computed address.
- **"Spimulator examples" means the `examples/` tree in this repo** (William Emerison
  Six <billsix@gmail.com>, 2026-11-14), not the separate `spimulator-examples`
  repository.

Taken by the agent during the work (logged for review):

- **The examples were not changed.** The new forms went into the teaching-mode smoke
  test and a regression case; an example program written only to hold a jump table would
  be a new demo with its C pair, outside this task's request.
- **The explain golden was accepted after reading the new section**, not diffed line by
  line: the rest of the diff is address shifts from the inserted code and data.

## Verification

In the `spimulator` image via `make shell-exec`: `entrypoint/format.sh` clean, and the
full `meson test`, 398 cases. Its first run failed `ast_parity_all` in all four engines:
that golden captures `tt.explain.s` too, so it was regenerated with
`tests/gen-parity-golden.sh builddir/spimulator`; the diff stays inside the
`tt.explain.s` section, and the four cases then passed. The image build
(`make ci-local`) runs at the end of the batch.
