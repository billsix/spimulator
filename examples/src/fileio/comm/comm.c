// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `comm A B` — compare two sorted files
 *          line by line.  Three columns of output:
 *
 *              <line>           — only in A
 *              \t<line>         — only in B
 *              \t\t<line>       — in both
 *
 *          Invocation:
 *              comm A B
 *
 *          New asm idea: **two file descriptors open
 *          simultaneously**.  Read one line from each; compare;
 *          emit; advance whichever is lower (or both on equal).
 *          Real comm requires inputs to be sorted; we don't
 *          enforce it (garbage in, garbage out).
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o comm comm.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./comm comm.c comm.c
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../../lib/libstr/libstr.asm -f comm.asm comm.c comm.c
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../../lib/libstr/libstr.asm -f comm.asm comm.c comm.c
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../../lib/libstr/libstr.asm -f comm.asm comm.c comm.c
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../../lib/libstr/libstr.asm -f comm.asm comm.c comm.c
 */
/* clang-format on */

#include "io.h"
#include "lib/libstr/libstr.h" /* strcmp */
#include "crt0.h"

#define LINEMAX 1024

const char usageMsg[] = "usage: comm A B\n";
const char errMsg[] = "comm: cannot open ";

char line_a[LINEMAX];
char line_b[LINEMAX];

/* Read one line from file_descriptor into buffer (up to capacity-1 chars +
 * NUL). Returns line length on success, -1 on EOF before any byte. Strips the
 * trailing '\n'. */
int32_t read_line(int32_t file_descriptor, char* buffer, int32_t capacity) {
  int32_t len = 0;
  char c;
  int32_t n;
  int32_t room;
  room = capacity - 1; /* the last byte is kept for the NUL */
  while (1) {
    n = os_read(file_descriptor, &c, 1);
    if (n <= 0) break; /* end of input */
    if (c == '\n') {
      buffer[len] = 0;
      return len;
    }
    if (len < room) {
      buffer[len] = c;
      len++;
    }
  }
  if (len == 0) return -1; /* EOF and nothing in buffer */
  buffer[len] = 0;
  return len;
}

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t fa;
  int32_t fb;
  int32_t la;
  int32_t lb;
  int32_t c;

  if (argc != 3) {
    print_string(usageMsg);
    return 1;
  }
  fa = (int32_t)os_open(argv[1], OS_O_RDONLY, 0);
  if (fa < 0) {
    print_string(errMsg);
    print_string(argv[1]);
    print_char('\n');
    return 1;
  }
  fb = (int32_t)os_open(argv[2], OS_O_RDONLY, 0);
  if (fb < 0) {
    print_string(errMsg);
    print_string(argv[2]);
    print_char('\n');
    os_close(fa);
    return 1;
  }

  la = read_line(fa, line_a, LINEMAX);
  lb = read_line(fb, line_b, LINEMAX);

  while (la >= 0 || lb >= 0) {
    if (la < 0) {
      /* only in B */
      print_char('\t');
      print_string(line_b);
      print_char('\n');
      lb = read_line(fb, line_b, LINEMAX);
    } else if (lb < 0) {
      /* only in A */
      print_string(line_a);
      print_char('\n');
      la = read_line(fa, line_a, LINEMAX);
    } else {
      c = strcmp(line_a, line_b);
      if (c == 0) {
        /* in both */
        print_char('\t');
        print_char('\t');
        print_string(line_a);
        print_char('\n');
        la = read_line(fa, line_a, LINEMAX);
        lb = read_line(fb, line_b, LINEMAX);
      } else if (c < 0) {
        print_string(line_a);
        print_char('\n');
        la = read_line(fa, line_a, LINEMAX);
      } else {
        print_char('\t');
        print_string(line_b);
        print_char('\n');
        lb = read_line(fb, line_b, LINEMAX);
      }
    }
  }

  os_close(fa);
  os_close(fb);
  return 0;
}
// doc-region-end my_main
