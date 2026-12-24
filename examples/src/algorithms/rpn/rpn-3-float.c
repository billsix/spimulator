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

/* PURPOSE: Rung 3 of the RPN ladder (tasks/rpn-incremental-versions.md).
 * Introduces the FPU: stack values become DOUBLES with an optional
 * '.'-fraction, and every operator is a floating-point op — so '/' now yields
 * decimals (1 3 / == 0.333333), where rung 2's integer '/' truncated.  This is
 * the one representation-change rung.  Still no error handling —
 * under/overflow, bad input and empty make the final rung, rpn, which this
 * becomes once they are added.
 *
 *     $ printf '3 4 + 2 * 1 3 / -\n' | spimulator -f rpn-3-float.asm
 *     13.666666
 *
 * Values are doubles; the operand stack holds doubles (8 bytes each on the asm
 * side's $sp stack: push = addi $sp,-8 + sdc1, pop = ldc1 + addi $sp,8).
 * Display reuses rpn/calc's fixed deterministic printer so C and asm match
 * byte-for-byte.  '-' is always subtract (no negative literals; '.5' is written
 * '0.5').
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o rpn-3-float rpn-3-float.c ../../print-char.c ../../print-int.c ../../print-string.c ../../read-char.c ../../lib/libstr/libstr.c
 *     $ ./rpn-3-float < rpn-3-float.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f rpn-3-float.asm < rpn-3-float.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f rpn-3-float.asm < rpn-3-float.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f rpn-3-float.asm < rpn-3-float.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f rpn-3-float.asm < rpn-3-float.input
 */
/* clang-format on */

#include "crt0.h" /* provides _start; calls my_main(argc, argv) */
#include "io.h"

#define STACK_MAX 64 /* maximum evaluation-stack depth */
#define FRAC_DIGITS                                        \
  6 /* fractional digits printed for a non-integral result \
     */

const char nanMsg[] = "nan";
const char infMsg[] = "inf";

/* Print `value` deterministically — identical to rpn/calc's printer. */
void print_double(double value) {
  int32_t integer_part;
  double fraction;
  int32_t i;
  int32_t digit;
  double doubled;

  if (value != value) {
    print_string(nanMsg);
    return;
  }
  if (value < 0.0) {
    print_char('-');
    value = -value;
  }
  doubled = value + value;
  if (value != 0.0 && doubled == value) {
    print_string(infMsg);
    return;
  }
  integer_part = (int32_t)value;
  fraction = value - (double)integer_part;
  print_int(integer_part);
  if (fraction == 0.0) {
    return;
  }
  print_char('.');
  for (i = 0; i < FRAC_DIGITS; i++) {
    fraction *= 10.0;
    digit = (int32_t)fraction;
    print_char((char)('0' + digit));
    fraction -= (double)digit;
  }
}

/* True for the four binary operators this calculator understands. */
int32_t is_operator(int32_t character) {
  int32_t is_plus;
  int32_t is_minus;
  int32_t is_times;
  int32_t is_divide;
  int32_t plus_or_minus;
  int32_t times_or_divide;
  int32_t result;

  is_plus = character == '+';
  is_minus = character == '-';
  is_times = character == '*';
  is_divide = character == '/';
  plus_or_minus = is_plus || is_minus;
  times_or_divide = is_times || is_divide;
  result = plus_or_minus || times_or_divide;
  return result;
}

int my_main(int argc, char** argv) {
  double stack[STACK_MAX];
  int32_t depth;
  int32_t is_space;
  int32_t is_newline;
  int32_t is_tab;
  int32_t is_return;
  int32_t space_or_newline;
  int32_t tab_or_return;
  int32_t is_whitespace;
  int32_t c;
  double mantissa;
  int32_t fractional_digits;
  double value;
  int32_t i;
  double right;
  double left;
  double result;

  (void)argc;
  (void)argv;

  depth = 0;
  c = read_char();

  while (c != -1) {
    is_space = c == ' ';
    is_newline = c == '\n';
    is_tab = c == '\t';
    is_return = c == '\r';
    space_or_newline = is_space || is_newline;
    tab_or_return = is_tab || is_return;
    is_whitespace = space_or_newline || tab_or_return;
    if (is_whitespace) {
      c = read_char();
      continue;
    }
    if (c >= '0' && c <= '9') {
      mantissa = 0.0;
      fractional_digits = 0;
      while (c >= '0' && c <= '9') {
        mantissa = mantissa * 10.0 + (double)(c - '0');
        c = read_char();
      }
      if (c == '.') {
        c = read_char();
        while (c >= '0' && c <= '9') {
          mantissa = mantissa * 10.0 + (double)(c - '0');
          fractional_digits++;
          c = read_char();
        }
      }
      value = mantissa;
      for (i = 0; i < fractional_digits; i++) {
        value = value / 10.0;
      }
      stack[depth] = value;
      depth++;
      continue; /* c already holds the next unconsumed character */
    }
    if (is_operator(c)) {
      depth--;
      right = stack[depth];
      depth--;
      left = stack[depth];
      if (c == '+') {
        result = left + right;
      } else if (c == '-') {
        result = left - right;
      } else if (c == '*') {
        result = left * right;
      } else {
        result = left / right; /* div by zero -> inf/nan, shown */
      }
      stack[depth] = result;
      depth++;
      c = read_char();
      continue;
    }
    c = read_char(); /* well-formed input assumed */
  }

  print_double(stack[depth - 1]); /* top of stack */
  print_char('\n');
  return 0;
}
