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

/* PURPOSE: Walk the full range of `char` and print each value as
 *          a signed integer, one per line.  On platforms where
 *          char is signed (Linux/x86_64) the range is -128..127.
 *          <limits.h> is a freestanding-safe header.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o print-out-ascii print-out-ascii.c ../../print-int.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./print-out-ascii
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f print-out-ascii-1.asm
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f print-out-ascii-1.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f print-out-ascii-1.asm
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f print-out-ascii-1.asm
 */
/* clang-format on */

#include <limits.h>

#include "io.h"

static const char nl[] = "\n";

__attribute__((noreturn)) void _start(void) {
  char c = CHAR_MIN;
  print_int(c);
  print_string(nl);
  do {
    c = c + 1;
    print_int(c);
    print_string(nl);
  } while (c != CHAR_MAX);
  os_exit(0);
}
