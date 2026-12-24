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

/* PURPOSE: A simplified port of `sbase/expand` — replace every
 *          tab in the input with as many spaces as needed to
 *          reach the next 8-column boundary.  Tab width is
 *          hard-coded; real `expand` takes `-t N`.
 *
 *          Real-Unix-style argv handling:
 *              expand            -> stdin
 *              expand -          -> stdin
 *              expand FILE       -> reads FILE
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o expand expand.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ printf 'a\tb\n' | ./expand
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ printf 'a\tb\n' | spimulator -f expand.asm
 *
 *   the same assembly, in the Python port:
 *     $ printf 'a\tb\n' | spimulator-python -f expand.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ printf 'a\tb\n' | spimulator-haskell -f expand.asm
 *
 *   the same assembly, in the Rust port:
 *     $ printf 'a\tb\n' | spimulator-rust -f expand.asm
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

#define TAB_WIDTH 8

const char usageMsg[] = "usage: expand [FILE|-]\n";
const char errMsg[] = "expand: cannot open ";

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t open_file;
  int32_t fd = STDIN;
  int32_t col;
  char c;
  int32_t spaces;
  int32_t i;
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

  col = 0;
  while (1) {
    bytes_read = os_read(fd, &c, 1);
    if (bytes_read <= 0) break; /* end of input, or an error */
    if (c == '\t') {
      spaces = TAB_WIDTH - (col % TAB_WIDTH);
      for (i = 0; i < spaces; i++) print_char(' ');
      col = col + spaces;
    } else if (c == '\n') {
      print_char('\n');
      col = 0;
    } else {
      print_char(c);
      col = col + 1;
    }
  }

  if (fd != STDIN) os_close(fd);
  return 0;
}
// doc-region-end my_main
