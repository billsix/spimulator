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

/* PURPOSE: A port of suckless `sbase/yes` — print "y" on its own
 *          line forever.  The tightest possible Unix-utility loop.
 *
 *          The program never exits on its own; on a terminal you
 *          stop it with Ctrl+C, or in a pipeline like `yes | head`
 *          the OS terminates it with SIGPIPE the moment the reader
 *          closes its end.  On spimulator the loop really does run
 *          forever — there's no SIGPIPE machinery to stop it, so
 *          run the .asm version with Ctrl+C in the simulator.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o yes yes.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./yes | head -3
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f yes.asm | head -3
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f yes.asm | head -3
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f yes.asm | head -3
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f yes.asm | head -3
 */
/* clang-format on */

#include "io.h"

const char yesString[] = "y\n";

// doc-region-begin start
__attribute__((noreturn)) void _start(void) {
  while (true) print_string(yesString);
}
// doc-region-end start
