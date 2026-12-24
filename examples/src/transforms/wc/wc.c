// Copyright (c) 2021-2026 William Emerison Six
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

/* PURPOSE: A port of `sbase/wc -cl` — count bytes and lines on
 *          the input, then print:
 *
 *              <bytes> bytes, <lines> lines
 *
 *          Real-Unix-style argv handling:
 *              wc            -> reads stdin
 *              wc -          -> reads stdin (explicit '-')
 *              wc FILE       -> opens FILE and reads it
 *              wc anything-else -> usage error
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o wc wc.c ../../print-char.c ../../print-int.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./wc wc.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f wc.asm wc.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f wc.asm wc.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f wc.asm wc.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f wc.asm wc.input
 */
/* clang-format on */

#include "io.h"
#include "crt0.h" /* provides _start; calls my_main(argc, argv) */

const char usageMsg[] = "usage: wc [FILE|-]\n";
const char errMsg[] = "wc: cannot open ";
const char bytesText[] = " bytes, ";
const char linesText[] = " lines\n";

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t open_file;
  int32_t fd = STDIN;
  int32_t byte_count;
  int32_t line_count;
  char c;
  int32_t bytes_read;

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
  /* Otherwise fd stays at STDIN (both `wc` and `wc -`). */

  byte_count = 0;
  line_count = 0;
  while (1) {
    bytes_read = os_read(fd, &c, 1);
    if (bytes_read <= 0) break; /* end of input, or an error */
    byte_count++;
    if (c == '\n') line_count++;
  }

  print_int(byte_count);
  print_string(bytesText);
  print_int(line_count);
  print_string(linesText);

  if (fd != STDIN) os_close(fd);
  return 0;
}
// doc-region-end my_main
