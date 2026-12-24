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

/* PURPOSE: Rung 2 of the RPN ladder (tasks/rpn-incremental-versions.md).  Adds
 * the four operators '+', '-', '*', '/' to rung 1's stack of integers: an
 * operator POPS the top two values, applies the operation, and PUSHES the
 * result.  Still integers ('/' truncates, so 1 3 / is 0), no error handling.
 *
 *     $ printf '3 4 + 2 * 1 3 / -\n' | spimulator -f rpn-2-ops.asm
 *     14
 *
 * The one new idea: the stack-machine STEP — pop two, apply, push one.  RPN has
 * no precedence, so all four operators are the same shape; they act
 * immediately, left-to-right, as they are read.  (Contrast calc, where '*'/'/'
 * needed a precedence layer.)  The paired rpn-2-ops.asm pops/pushes words on
 * the $sp stack.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o rpn-2-ops rpn-2-ops.c ../../print-char.c ../../print-int.c ../../read-char.c
 *     $ ./rpn-2-ops < rpn-2-ops.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f rpn-2-ops.asm < rpn-2-ops.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f rpn-2-ops.asm < rpn-2-ops.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f rpn-2-ops.asm < rpn-2-ops.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f rpn-2-ops.asm < rpn-2-ops.input
 */
/* clang-format on */

#include "crt0.h" /* provides _start; calls my_main(argc, argv) */
#include "io.h"

#define STACK_MAX 64 /* maximum evaluation-stack depth */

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
  int32_t stack[STACK_MAX];
  int32_t depth;
  int32_t is_space;
  int32_t is_newline;
  int32_t is_tab;
  int32_t is_return;
  int32_t space_or_newline;
  int32_t tab_or_return;
  int32_t is_whitespace;
  int32_t c;
  int32_t value;
  int32_t right;
  int32_t left;
  int32_t result;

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
      value = 0;
      while (c >= '0' && c <= '9') {
        value = value * 10 + (c - '0');
        c = read_char();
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
        result = left / right; /* integer division, truncating */
      }
      stack[depth] = result;
      depth++;
      c = read_char();
      continue;
    }
    c = read_char(); /* well-formed input assumed */
  }

  print_int(stack[depth - 1]); /* top of stack */
  print_char('\n');
  return 0;
}
