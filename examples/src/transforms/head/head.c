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

/* PURPOSE: A port of `sbase/head` — copy the first N lines of
 *          the input to stdout, then stop.
 *
 *          Real-Unix-style argv handling:
 *              head                -> stdin, N=10
 *              head -              -> stdin, N=10
 *              head FILE           -> file, N=10
 *              head -n N           -> stdin, N from arg
 *              head -n N -         -> stdin, N from arg
 *              head -n N FILE      -> file, N from arg
 *              anything else       -> usage error
 *
 *          Subsumes the old `head-file` demo entirely.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o head head.c ../../string-to-int.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./head -n 3 head.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f head.asm -n 3 head.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f head.asm -n 3 head.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f head.asm -n 3 head.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f head.asm -n 3 head.input
 */
/* clang-format on */

#include "io.h"
#include "lib/libstr/libstr.h" /* strcmp */
#include "crt0.h"

#define DEFAULT_N 10

const char flagN[] = "-n";
const char usageMsg[] = "usage: head [-n N] [FILE|-]\n";
const char dashStr[] = "-";
const char errMsg[] = "head: cannot open ";

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t fd = STDIN;
  int32_t n = DEFAULT_N;
  const char* file_arg = 0;
  int32_t line_count;
  char c;
  int32_t bytes_read;

  /* Parse argv.  The shape is:  [-n N] [FILE|-] */
  if (argc == 1) {
    /* head : stdin, N=10 */
  } else if (argc == 2) {
    file_arg = argv[1]; /* "-" or filename */
  } else if (argc == 3 && strcmp(argv[1], flagN) == 0) {
    n = parse_int(argv[2]); /* head -n N : stdin */
  } else if (argc == 4 && strcmp(argv[1], flagN) == 0) {
    n = parse_int(argv[2]);
    file_arg = argv[3]; /* head -n N FILE|- */
  } else {
    print_string(usageMsg);
    return 1;
  }

  if (file_arg && strcmp(file_arg, dashStr) != 0) {
    fd = (int32_t)os_open(file_arg, OS_O_RDONLY, 0);
    if (fd < 0) {
      print_string(errMsg);
      print_string(file_arg);
      print_char('\n');
      return 1;
    }
  }

  line_count = 0;
  while (line_count < n) {
    bytes_read = os_read(fd, &c, 1);
    if (bytes_read <= 0) break; /* end of input, or an error */
    print_char(c);
    if (c == '\n') line_count++;
  }

  if (fd != STDIN) os_close(fd);
  return 0;
}
// doc-region-end my_main
