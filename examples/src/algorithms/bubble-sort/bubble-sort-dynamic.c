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

/* PURPOSE: Read decimal integers from stdin until end of input, as many
 *          as there are, bubble sort them in place, and print them one
 *          per line.
 *
 *          bubble-sort stops at 256 numbers: its array is a fixed
 *          `int32_t data[256]`.  This version has no limit.  Its
 *          array starts at the program's break (the end of its data
 *          segment) and grows by one int for each number read, so it
 *          is always exactly as long as the input and stays in one
 *          piece: nothing else moves the break in between.
 *
 *          New here: **growing an array with the break**.  In C,
 *          os_brk(0) asks for the current break and os_brk(address)
 *          moves it to `address`.  On the asm side, spim's syscall 9
 *          (sbrk) takes a byte count instead, adds it to the break and
 *          returns the old break, which is where the new int lives.
 *          sieve (algorithms/sieve) allocates its whole array with one
 *          brk; this demo grows one step at a time.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o bubble-sort-dynamic bubble-sort-dynamic.c ../../print-char.c ../../print-int.c ../../print-string.c ../../read-int.c ../../lib/libstr/libstr.c ../../read-char.c
 *     $ ./bubble-sort-dynamic < bubble-sort-dynamic.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f bubble-sort-dynamic.asm < bubble-sort-dynamic.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f bubble-sort-dynamic.asm < bubble-sort-dynamic.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f bubble-sort-dynamic.asm < bubble-sort-dynamic.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f bubble-sort-dynamic.asm < bubble-sort-dynamic.input
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

const char usageMsg[] =
    "usage: bubble-sort-dynamic   (reads ints from stdin)\n";

int my_main(int argc, char** argv) {
  int32_t* data;
  int32_t n;
  int32_t value;
  int32_t i;
  int32_t j;
  int32_t last;
  int32_t t;
  int32_t status;
  int32_t next;

  /* crt0.h fixes the my_main(argc, argv) signature; this demo checks argc but
   * takes no argv, so cast the unused argv to void to silence
   * -Wunused-parameter.  The cast emits no code. */
  (void)argv;
  if (argc != 1) {
    print_string(usageMsg);
    return 1;
  }

  /* The array starts at the current break; it holds no ints yet. */
  data = (int32_t*)os_brk(0);
  n = 0;
  while (1) {
    status = read_int_from_stdin(&value);
    if (status != 0) break; /* end of input */
    /* Move the break past one more int, then store the number there. */
    os_brk(data + n + 1);
    data[n] = value;
    n = n + 1;
  }

  /* Bubble sort data[0 .. n): pass i leaves the largest of the unsorted
   * part at its end, so each pass compares one pair fewer. */
  for (i = 0; i < n; i++) {
    last = n - 1 - i;
    for (j = 0; j < last; j++) {
      next = data[j + 1];
      if (data[j] > next) {
        t = data[j];
        data[j] = next;
        data[j + 1] = t;
      }
    }
  }

  for (i = 0; i < n; i++) {
    print_int(data[i]);
    print_char('\n');
  }
  return 0;
}
