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

/* PURPOSE: Define a couple of ints.  Increment them.  Compute
 *          addition of various integers.  Print out the results.
 *          Demonstrates pre- vs. post-increment.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o increment-ints increment-ints.c ../../print-int.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./increment-ints
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f increment-ints-1.asm
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f increment-ints-1.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f increment-ints-1.asm
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f increment-ints-1.asm
 */
/* clang-format on */

#include "io.h"

const char nl[] = "\n";

// doc-region-begin start
__attribute__((noreturn)) void _start(void) {
  int32_t a, b;
  a = b = 5;
  print_int(++a + 5);
  print_string(nl);
  print_int(a);
  print_string(nl);
  print_int(b++ + 5);
  print_string(nl);
  print_int(b);
  print_string(nl);
  os_exit(0);
}
// doc-region-end start
