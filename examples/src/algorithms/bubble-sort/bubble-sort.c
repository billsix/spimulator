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

/* PURPOSE: Read decimal integers from stdin (one per line, or
 *          whitespace-separated), bubble sort them in place, and
 *          print the sorted result one per line.
 *
 *          Same shape as `sort -n` for small inputs.  Pipe in
 *          numbers, get sorted numbers out:
 *
 *              $ printf "9\n4\n1\n7\n" | ./bubble-sort
 *              1
 *              4
 *              7
 *              9
 *
 *          New on the asm side: **reading integers from stdin
 *          with EOF detection** — uses spim's syscall 5
 *          (read_int) with the `$a3` EOF flag.  First demo to
 *          use that syscall.  See
 *          `/spimulator/tasks/eof-signaling.md` for the EOF
 *          protocol.
 *
 *          Naive O(N²) sort — the lesson is the asm, not the
 *          algorithm.  Capped at 256 input ints; larger inputs
 *          truncate.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o bubble-sort bubble-sort.c ../../print-char.c ../../print-int.c ../../print-string.c ../../read-int.c ../../lib/libstr/libstr.c ../../read-char.c
 *     $ ./bubble-sort < bubble-sort.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f bubble-sort.asm < bubble-sort.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f bubble-sort.asm < bubble-sort.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f bubble-sort.asm < bubble-sort.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f bubble-sort.asm < bubble-sort.input
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

#define MAX_N 256

const char usageMsg[] = "usage: bubble-sort   (reads ints from stdin)\n";

int32_t data[MAX_N];

void bubble_sort(int32_t* array, int32_t count) {
  int32_t i;
  int32_t j;
  int32_t t;
  int32_t passes;
  int32_t last;
  int32_t next;

  passes = count - 1;
  for (i = 0; i < passes; i++) {
    last = passes - i;
    for (j = 0; j < last; j++) {
      next = array[j + 1];
      if (array[j] > next) {
        t = array[j];
        array[j] = next;
        array[j + 1] = t;
      }
    }
  }
}

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  /* crt0.h fixes the my_main(argc, argv) signature; this demo checks argc but
   * takes no argv, so cast the unused argv to void to silence
   * -Wunused-parameter (the build enables it via warning_level=3 / -Wextra).
   * The cast evaluates-and-discards, emitting no code. */
  int32_t n;
  int32_t value;
  int32_t i;
  int32_t status;

  (void)argv;
  if (argc != 1) {
    print_string(usageMsg);
    return 1;
  }

  n = 0;
  while (n < MAX_N) {
    status = read_int_from_stdin(&value);
    if (status != 0) break; /* end of input */
    data[n] = value;
    n++;
  }

  bubble_sort(data, n);

  for (i = 0; i < n; i++) {
    print_int(data[i]);
    print_char('\n');
  }
  return 0;
}
// doc-region-end my_main
