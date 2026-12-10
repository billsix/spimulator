# Examples: a tee that writes to any number of files, its fd list from sbrk

**Status:** done (2026-12-10)

**Created and done:** 2026-12-10, by the agent in the overnight batch the maintainer
(William Emerison Six <billsix@gmail.com>) authorized that day, per decision 2 of
`tasks/archive/2026/12/10/examples-dynamic-size-with-sbrk.md`.

## What was done

- New extra version `examples/src/arguments/tee/tee-dynamic.{c,asm}`; `tee.c` and
  `tee.asm` stay. The fd list is `int* fds`, allocated with one break move of
  `file_count = argc - 1` ints before the files are opened, so the `MAX_OUT` check and
  its message are gone. The PURPOSE comment names the limit that is left: the host's
  open-file limit (`ulimit -n`).
- The asm does one `sbrk(file_count * 4)` and keeps the pointer in a stack slot
  (`-32($fp)`); the frame shrank from 60 to 32 bytes, since the 32-byte `fds[8]` region
  is gone. The SNAPSHOT shows the frame and, separately, the heap words at `0x10040000`
  (the first break). The CANONICAL block is tee's (stdout only, no files).
- The documented commands name nine files (`t1` … `t9`), one more than tee allows; the
  documented-commands test runs them in a scratch copy of `examples/src`.
- Registered in `examples/src/meson.build`. `examples/READING-ORDER.md` gained an "Extra
  version" note under tee, and its tee line now says the fd array is in the stack frame
  (it said `.data`, which predates the stack-visible conversion of `tee.asm`).
- `tee.asm`'s `file_count` row (added earlier tonight) now matches its table's bytes
  column.
- No golden test in `run-demo.sh`, as for tee: the files are the output, and run-demo
  compares stdout.

## Decisions (logged for review)

1. (The agent's.) Allocate before opening, sized from argc, as `sieve` does from argv.
2. (The agent's.) No `run-demo.sh` case; verified by hand instead (below).

## Verification

By hand in the image: `seq 1 3000` through tee-dynamic with 20 file names, under spim
and natively; stdout and all 20 files were byte-identical to the input, and both exited
0\. With no file names, stdout matched. `check_example_commands.py` (tee and tee-dynamic)
agree; `check_asm_canonical.py` PASS for both. Full suite: 411 OK, 0 fail. Format gate
clean.
