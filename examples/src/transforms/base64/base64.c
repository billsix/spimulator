// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `base64` encoder — read bytes, output
 *          the canonical RFC 4648 base64 representation.
 *
 *          Invocation:
 *              base64            -> stdin
 *              base64 -          -> stdin
 *              base64 FILE       -> reads FILE
 *
 *          Wraps output at 76 columns (the standard width).
 *          End-of-data padding: '=' for the missing third byte,
 *          or '==' for the missing second and third bytes.
 *
 *          New asm idea: **bit-twiddling across byte triples**.
 *          Take 3 input bytes = 24 bits, split into four 6-bit
 *          indices, look up each in a 64-char alphabet.  First
 *          curriculum demo where a single output unit spans
 *          more than one input byte.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o base64 base64.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./base64 base64.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f base64.asm base64.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f base64.asm base64.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f base64.asm base64.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f base64.asm base64.input
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

const char usageMsg[] = "usage: base64 [FILE|-]\n";
const char errMsg[] = "base64: cannot open ";

const char alpha[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

int out_col = 0;

void emit(char character) {
  print_char(character);
  out_col++;
  if (out_col == 76) {
    print_char('\n');
    out_col = 0;
  }
}

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int open_file;
  int fd = STDIN;
  unsigned char trio[3];
  int filled;
  char c;
  long n;
  unsigned int b0;
  unsigned int b1;
  unsigned int b2;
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
    fd = (int)os_open(argv[1], OS_O_RDONLY, 0);
    if (fd < 0) {
      print_string(errMsg);
      print_string(argv[1]);
      print_char('\n');
      return 1;
    }
  }

  while (1) {
    filled = 0;
    while (filled < 3) {
      n = os_read(fd, &c, 1);
      if (n <= 0) break;
      trio[filled] = (unsigned char)c;
      filled++;
    }
    if (filled == 0) break;

    b0 = trio[0];
    if (filled > 1) {
      b1 = trio[1];
    } else {
      b1 = 0;
    }
    if (filled > 2) {
      b2 = trio[2];
    } else {
      b2 = 0;
    }

    emit(alpha[(b0 >> 2) & 0x3f]);
    emit(alpha[((b0 << 4) | (b1 >> 4)) & 0x3f]);
    if (filled > 1)
      emit(alpha[((b1 << 2) | (b2 >> 6)) & 0x3f]);
    else
      emit('=');
    if (filled > 2)
      emit(alpha[b2 & 0x3f]);
    else
      emit('=');

    if (filled < 3) break;
  }
  if (out_col > 0) print_char('\n');

  if (fd != STDIN) os_close(fd);
  return 0;
}
// doc-region-end my_main
