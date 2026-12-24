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

/* PURPOSE: The classic FizzBuzz interview problem.  For i in
 *          1..N: print "FizzBuzz" if i is divisible by both 3
 *          and 5, "Fizz" if only by 3, "Buzz" if only by 5,
 *          otherwise the number itself.  One result per line.
 *
 *          Invocation:
 *              fizzbuzz            -> 1..100 (default)
 *              fizzbuzz N          -> 1..N
 *
 *          Exercises:
 *             - modulo as an algorithm primitive (`div`/`mfhi`)
 *             - multi-way branching (if/else-if chain → conditional
 *               branch cascade in asm)
 *             - mixed-format output (string OR int per line)
 *
 *          The "is divisible by 15" test comes first; checking
 *          15 short-circuits the 3-and-5 case (only one
 *          comparison instead of two on the FizzBuzz lines).
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o fizzbuzz fizzbuzz.c ../../string-to-int.c ../../print-char.c ../../print-int.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./fizzbuzz 15
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../../string-to-int.asm -f fizzbuzz.asm 15
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../../string-to-int.asm -f fizzbuzz.asm 15
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../../string-to-int.asm -f fizzbuzz.asm 15
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../../string-to-int.asm -f fizzbuzz.asm 15
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

const char usageMsg[] = "usage: fizzbuzz [N]\n";
const char fizzBuzzMsg[] = "FizzBuzz";
const char fizzMsg[] = "Fizz";
const char buzzMsg[] = "Buzz";

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t n = 100;
  int32_t i;
  int32_t remainder_15;
  int32_t remainder_3;
  int32_t remainder_5;
  if (argc == 2) {
    n = parse_int(argv[1]);
  } else if (argc > 2) {
    print_string(usageMsg);
    return 1;
  }

  for (i = 1; i <= n; i++) {
    remainder_15 = i % 15;
    remainder_3 = i % 3;
    remainder_5 = i % 5;
    if (remainder_15 == 0)
      print_string(fizzBuzzMsg);
    else if (remainder_3 == 0)
      print_string(fizzMsg);
    else if (remainder_5 == 0)
      print_string(buzzMsg);
    else
      print_int(i);
    print_char('\n');
  }
  return 0;
}
// doc-region-end my_main
