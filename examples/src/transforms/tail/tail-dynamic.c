// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `tail -n N` — print the last N lines of
 *          the input.
 *
 *          Invocation:
 *              tail                -> stdin, N=10
 *              tail -              -> stdin, N=10
 *              tail FILE           -> reads FILE, N=10
 *              tail -n N           -> stdin
 *              tail -n N -         -> stdin
 *              tail -n N FILE      -> reads FILE
 *
 *          tail stops at N = 64: its ring is a fixed array of 64
 *          line slots.  This version allocates the ring when it
 *          knows N, by moving the program break (os_brk) past N
 *          lengths and N line slots, so N is limited only by
 *          memory.  The ring works as in tail: write-index modulo
 *          N, and the input's end leaves the LAST N lines in it.
 *
 *          New asm idea: **sized at run time** — one brk for
 *          the whole ring once N is known, and slot s found by
 *          arithmetic (ring + s * LINEMAX) instead of a 2-D
 *          array of fixed shape.
 *
 *          Cap: each line up to 1024 chars.  In spimulator the
 *          break cannot pass the data segment's size limit, so a
 *          large N (about 2500 and up) needs -ldata, e.g.
 *          `spimulator -ldata 8000000 tail-dynamic.asm -n 5000`.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o tail-dynamic tail-dynamic.c ../../string-to-int.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./tail-dynamic -n 70 tail-dynamic.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f tail-dynamic.asm -n 70 tail-dynamic.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f tail-dynamic.asm -n 70 tail-dynamic.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f tail-dynamic.asm -n 70 tail-dynamic.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f tail-dynamic.asm -n 70 tail-dynamic.input
 */
/* clang-format on */

#include "io.h"
#include "lib/libstr/libstr.h" /* strcmp */
#include "crt0.h"

#define LINEMAX 1024

const char flagN[] = "-n";
const char usageMsg[] = "usage: tail [-n N] [FILE|-]\n";
const char badNMsg[] = "tail: N must be at least 1\n";
const char dashStr[] = "-";
const char errMsg[] = "tail: cannot open ";
const char nlMsg[] = "\n";

int32_t cur_line_len = 0;
char cur_line[LINEMAX];

int my_main(int argc, char** argv) {
  int32_t n = 10;
  int32_t fd = STDIN;
  const char* file_arg = 0;
  int32_t slot;
  int32_t total;
  char c;
  int32_t i;
  int32_t count;
  int32_t start;
  int32_t s;
  int32_t bytes_read;
  int32_t* ring_len; /* N line lengths, at the old break */
  char* ring;        /* N slots of LINEMAX bytes, after the lengths */
  char* line;        /* one slot of the ring */

  /* Parse [-n N] [FILE|-] */
  if (argc == 1) {
    /* defaults */
  } else if (argc == 2) {
    file_arg = argv[1];
  } else if (argc == 3 && strcmp(argv[1], flagN) == 0) {
    n = parse_int(argv[2]);
  } else if (argc == 4 && strcmp(argv[1], flagN) == 0) {
    n = parse_int(argv[2]);
    file_arg = argv[3];
  } else {
    print_string(usageMsg);
    return 1;
  }

  if (n < 1) {
    print_string(badNMsg);
    return 1;
  }

  /* Allocate the ring now that N is known: the lengths first (ints
   * stay aligned at the page-aligned break), then the line slots. */
  ring_len = (int32_t*)os_brk(0);
  ring = (char*)(ring_len + n);
  os_brk(ring + n * LINEMAX);

  if (file_arg && strcmp(file_arg, dashStr) != 0) {
    fd = (int32_t)os_open(file_arg, OS_O_RDONLY, 0);
    if (fd < 0) {
      print_string(errMsg);
      print_string(file_arg);
      print_char('\n');
      return 1;
    }
  }

  slot = 0;  /* next write slot in the ring */
  total = 0; /* total complete lines seen */
  while (1) {
    bytes_read = os_read(fd, &c, 1);
    if (bytes_read <= 0) break; /* end of input, or an error */
    if (c == '\n') {
      /* Commit cur_line to the ring at `slot` */
      line = ring + slot * LINEMAX;
      for (i = 0; i < cur_line_len; i++) line[i] = cur_line[i];
      ring_len[slot] = cur_line_len;
      slot = (slot + 1) % n;
      total++;
      cur_line_len = 0;
    } else if (cur_line_len < LINEMAX) {
      cur_line[cur_line_len] = c;
      cur_line_len++;
    }
  }

  /* Output: print min(total, n) lines, starting from oldest. */
  if (total <= n) {
    count = total;
    start = 0;
  } else {
    count = n;
    start = slot;
  }
  for (i = 0; i < count; i++) {
    s = (start + i) % n;
    line = ring + s * LINEMAX;
    os_write(STDOUT, line, ring_len[s]);
    os_write(STDOUT, nlMsg, 1);
  }
  /* Trailing partial line (no '\n') gets printed too if it's
   * within the last N. */
  if (cur_line_len > 0) {
    os_write(STDOUT, cur_line, cur_line_len);
    os_write(STDOUT, nlMsg, 1);
  }

  if (fd != STDIN) os_close(fd);
  return 0;
}
