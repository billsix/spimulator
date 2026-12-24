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

/* PURPOSE: A simplified port of `sbase/touch` — create an
 *          empty file if it doesn't exist.  Does not update
 *          mtime when the file already exists (real touch
 *          does; we don't have utimes).
 *
 *          Invocation:
 *              touch FILE
 *
 *          Isolates the `open(O_WRONLY | O_CREAT, 0644)`
 *          operation from any read/write loop.  Useful pattern
 *          to recognise: "open with O_CREAT, immediately close"
 *          = "make sure this file exists."
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o touch touch.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./touch touched.txt
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f touch.asm touched.txt
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f touch.asm touched.txt
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f touch.asm touched.txt
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f touch.asm touched.txt
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

const char usageMsg[] = "usage: touch FILE\n";
const char errMsg[] = "touch: cannot create ";

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t fd;

  if (argc != 2) {
    print_string(usageMsg);
    return 1;
  }
  fd = (int32_t)os_open(argv[1], OS_O_WRONLY | OS_O_CREAT, 0644);
  if (fd < 0) {
    print_string(errMsg);
    print_string(argv[1]);
    print_char('\n');
    return 1;
  }
  os_close(fd);
  return 0;
}
// doc-region-end my_main
