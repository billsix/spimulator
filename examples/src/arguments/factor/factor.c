// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `factor N` — print N's prime factors.
 *
 *          Invocation:
 *              factor N
 *
 *          Output format (matches real `factor`):
 *              factor 360
 *              360: 2 2 2 3 3 5
 *
 *          Trial-divide algorithm: for d = 2, 3, 4, ... up to
 *          sqrt(N), while N is divisible by d, print d and
 *          divide.  Any leftover N > 1 is prime; print it.
 *
 *          Pairs naturally with sieve (also primes).  No
 *          input I/O — pure argv → algorithm → stdout.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o factor factor.c ../../string-to-int.c ../../print-char.c ../../print-int.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./factor 360
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../../string-to-int.asm -f factor.asm 360
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../../string-to-int.asm -f factor.asm 360
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../../string-to-int.asm -f factor.asm 360
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../../string-to-int.asm -f factor.asm 360
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

const char usageMsg[] = "usage: factor N\n";
const char badNMsg[] = "factor: N must be >= 1\n";

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t n;
  int32_t d;
  int32_t square;
  int32_t remainder;

  if (argc != 2) {
    print_string(usageMsg);
    return 1;
  }
  n = parse_int(argv[1]);
  if (n < 1) {
    print_string(badNMsg);
    return 1;
  }

  print_int(n);
  print_char(':');

  if (n == 1) {
    print_char('\n');
    return 0;
  }

  /* Try each d while d * d <= n; divide out every factor d. */
  d = 2;
  while (1) {
    square = d * d;
    if (square > n) break;
    while (1) {
      remainder = n % d;
      if (remainder != 0) break;
      print_char(' ');
      print_int(d);
      n /= d;
    }
    d++;
  }
  if (n > 1) {
    print_char(' ');
    print_int(n);
  }
  print_char('\n');
  return 0;
}
// doc-region-end my_main
