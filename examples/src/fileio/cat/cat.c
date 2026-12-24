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

/* PURPOSE: A port of `sbase/cat` — concatenate input to stdout.
 *
 *          Real-Unix-style argv handling:
 *              cat            -> reads stdin
 *              cat -          -> reads stdin (explicit '-')
 *              cat FILE       -> opens FILE and reads it
 *
 *          Block-at-a-time I/O via `os_read` / `os_write` —
 *          moving bytes one at a time would be 4096× more
 *          syscalls per page of input.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o cat cat.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./cat cat.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f cat.asm cat.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f cat.asm cat.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f cat.asm cat.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f cat.asm cat.input
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

#define BUFSIZE 4096

const char usageMsg[] = "usage: cat [FILE|-]\n";
const char errMsg[] = "cat: cannot open ";

char buf[BUFSIZE];

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t open_file;
  int32_t fd = STDIN;
  int32_t n;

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

  while (1) {
    n = os_read(fd, buf, sizeof(buf));
    if (n <= 0) break; /* end of input */
    os_write(STDOUT, buf, n);
  }

  if (fd != STDIN) os_close(fd);
  if (n < 0) return 1; /* the read failed */
  return 0;
}
// doc-region-end my_main
