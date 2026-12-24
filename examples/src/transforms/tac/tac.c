// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `tac` — reverse the order of lines.
 *
 *          Invocation:
 *              tac            -> stdin
 *              tac -          -> stdin
 *              tac FILE       -> reads FILE
 *
 *          Reads ALL input into a sbrk'd buffer that grows on
 *          demand, then walks the buffer backwards emitting
 *          each line.
 *
 *          New asm idea: **dynamic memory via sbrk**.  Unlike
 *          sieve (where sbrk is called once with a known
 *          size), tac doesn't know how big the input is — it
 *          calls sbrk repeatedly to grow the buffer as bytes
 *          arrive.
 *
 *          Trailing-newline handling: the last line of input
 *          may or may not end in '\n'.  We add one to its
 *          output if missing, matching real tac.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o tac tac.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./tac tac.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f tac.asm tac.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f tac.asm tac.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f tac.asm tac.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f tac.asm tac.input
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

#define GROW_BY 4096

const char usageMsg[] = "usage: tac [FILE|-]\n";
const char errMsg[] = "tac: cannot open ";
const char nlMsg[] = "\n";

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t open_file;
  int32_t fd = STDIN;
  int32_t bytes_read;
  char* buf;
  int32_t total;
  int32_t capacity;
  char c;
  int32_t i;
  int32_t end;
  int32_t start;
  char last;
  char before;
  if (argc > 2) {
    print_string(usageMsg);
    return 1;
  }
  /* Open argv[1], unless it is exactly "-" (which means stdin). */
  open_file = 0;
  if (argc == 2) {
    open_file = 1;
    if (argv[1][0] == '-') {
      if (argv[1][1] == 0) {
        open_file = 0;
      }
    }
  }
  if (open_file) {
    fd = (int32_t)os_open(argv[1], OS_O_RDONLY, 0);
    if (fd < 0) {
      print_string(errMsg);
      print_string(argv[1]);
      print_char('\n');
      return 1;
    }
  }

  /* Read everything into a sbrk'd buffer. */
  buf = (char*)os_brk(0);
  total = 0;
  capacity = 0;

  while (1) {
    bytes_read = os_read(fd, &c, 1);
    if (bytes_read <= 0) break; /* end of input, or an error */
    if (total >= capacity) {
      capacity += GROW_BY;
      os_brk(buf + capacity);
    }
    buf[total] = c;
    total++;
  }

  if (fd != STDIN) os_close(fd);

  /* Walk backwards. */
  i = total;
  while (i > 0) {
    end = i;
    last = buf[end - 1];
    if (last == '\n') {
      /* Line ends with newline at index end-1: scan back from there. */
      start = end - 1;
    } else {
      /* Final line (no trailing newline). */
      start = end;
    }
    /* Back up to just after the previous newline, or to the start. */
    while (start > 0) {
      before = buf[start - 1];
      if (before == '\n') break;
      start--;
    }
    os_write(STDOUT, buf + start, end - start);
    if (last != '\n') os_write(STDOUT, nlMsg, 1);
    i = start;
  }
  return 0;
}
// doc-region-end my_main
