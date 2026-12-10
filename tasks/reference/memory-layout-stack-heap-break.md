# Memory layout: where the stack and the heap live, and what the break is

What spimulator's user memory looks like when a program runs, how the data segment and
the stack grow, and what `sbrk` (syscall 9) moves. Every claim names the code it comes
from; the numbers are the defaults (`include/spim.h`), and the command-line options that
change them are named alongside. Checked against the C engine on 2026-12-10 with a probe
program (the values under "What a program sees"); the ports follow the C engine.

## The map

| Range | Segment | Grows | Set by |
| -- | -- | -- | -- |
| `0x00400000` up | user text | no (fixed `-stext`, 256 KB) | `TEXT_BOTTOM`, `include/memory.h` |
| `0x10000000` – `0x1000ffff` | the `$gp` area (64 KB) | — | `data_begins_at_point`, `src/data.c` |
| `0x10010000` up | static data (`.data`) | up, as the assembler fills it | `data_begins_at_point` |
| … up to the **break** | the rest of the data segment, then what `sbrk` adds: the heap | up | `expand_data`, `src/memory.c` |
| below `0x80000000` | the stack | down | `STACK_TOP`, `expand_stack` |
| `0x80000000` up | kernel text (the exception handler at `0x80000180`) | no | `KERNEL_TEXT_BOTTOM` |
| `0x90000000` up | kernel data | up | `KERNEL_DATA_BOTTOM` |
| `0xffff0000` – `0xffffffff` | memory-mapped console I/O (`-mapped_io`) | — | `MEMORY_MAPPED_IO_BOTTOM` |

The gap between the break and the bottom of the stack is not memory: a load or store
there either grows the stack (below) or raises a bus error.

## The data segment and the break

- **One segment holds the `$gp` area, the static data and the heap.** It starts at
  `DATA_BOTTOM` (`0x10000000`). Outside `-bare`, `data_begins_at_point` sets `$gp` to
  `0x10008000` (the middle of the first 64 KB, so a signed 16-bit offset from `$gp`
  reaches all of it) and places the first `.data` datum at `0x10010000`.
- **The break is `data_top`**, the address just past the data segment (`src/memory.c`).
  `make_memory` starts it at `DATA_BOTTOM + data_size`: 256 KB by default (`DATA_SIZE`,
  option `-sdata`; never less than 64 KB), so **the first break is `0x10040000`, not the
  end of the program's static data.** The words between the last datum and the break are
  zero and usable, but nothing names them.
- **The assembler grows the segment** when a datum would land at or past the break:
  `increment_data_location` (`src/data.c`) calls `expand_data` in 64 KB steps.
- **`sbrk` is `expand_data(n)` and returns the old break** (`SBRK_SYSCALL`,
  `src/syscall.c`): `$v0` is the address of the new space. The size is rounded up to a
  word, the new bytes are zeroed, and `sbrk(0)` returns the break without moving it.
  There is no `free` and no way to lower the break: a negative `$a0` is an error.
- **The limit** is `-ldata` (1 MB, `DATA_LIMIT`) for the whole segment, `$gp` area and
  static data included. Past it `expand_data` reports "Can't expand data segment by N
  bytes" and stops the run ("Use -ldata # with # > N"), exit 1.
- **The heap is a convention, not a segment**: memory a program got from `sbrk`, managed
  by the program (the examples that need one call `sbrk` directly:
  `examples/src/algorithms/sieve/sieve.asm`, `examples/src/lang/calc/calc-tree.asm`, the
  later Forth rungs).

## The stack

- **It hangs below `STACK_TOP` (`0x80000000`) and grows down.** `make_memory` allocates
  64 KB (`STACK_SIZE`, option `-sstack`), so `stack_bottom` starts at `0x7fff0000`.
- **Initial `$sp`**: `initialize_run_stack` (`src/spim-utils.c`) starts at
  `STACK_TOP - 1`, copies the environment strings and then the argument strings onto the
  stack, aligns, and pushes the `envp` and `argv` vectors and `argc`. So `$sp`'s start
  depends on the environment's size (`0x7ffffed0` in the probe; lower with a big
  environment). `initialize_registers` sets an earlier value (`STACK_TOP - 4 - 4096`)
  that the run stack replaces.
- **Growth on demand**: a load or store between the break and `stack_bottom`, and no
  more than 16 MB below `stack_bottom`, calls `expand_stack` instead of faulting
  (`bad_mem_read` / `bad_mem_write`, `src/memory.c`). The segment at least doubles each
  time (`new_size = old + max(needed, old)`): `expand_stack` copies the old words to the
  top of a new block, because `realloc` would keep them at the bottom.
- **The limit** is `-lstack` (256 KB, `STACK_LIMIT`). Past it: "Can't expand stack
  segment … Use -lstack # with # > N", and the run stops (exit 1; regression case
  `stack_overflow`, `tests/tt.stack_overflow.s`).
- **A reference more than 16 MB below the stack** is taken to be a bad pointer, not a
  deep stack: a bus error (exception 7).

## What a program sees (the probe, 2026-12-10)

Default options, `-exception_file src/exceptions.s`, one `.word` of data:

| Value | Address |
| -- | -- |
| first `.data` label | `0x10010000` |
| `$gp` | `0x10008000` |
| `sbrk(0)` | `0x10040000` |
| `sbrk(10)` returns | `0x10040000` |
| `sbrk(0)` after it | `0x1004000c` (10 rounded up to a word) |
| `$sp` at `main` | `0x7ffffed0` (environment-dependent) |

## Compared with a Unix process

The shape matches: text low, data above it, the heap growing up from the break, the
stack growing down from the top of user space, `sbrk` returning the old break. The
differences a student meets: the first break is the end of a 256 KB segment, not the end
of `.bss`; there is no `.bss`, no shared libraries and no `mmap` region between heap and
stack; and the stack grows only by doubling up to `-lstack`, with no guard page.
