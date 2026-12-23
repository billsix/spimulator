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

/* PURPOSE: Rung 5 of the calculator ladder
 * (tasks/calc-incremental-versions.md). Adds unary minus / negative numbers
 * (CCSS 6.NS.C / 7.NS.A — taught after the whole-number arithmetic above).
 * Still integers, no spaces, no error handling.
 *
 *     $ printf '3*-2\n' | spimulator -f calc-5-neg.asm
 *     -6
 *
 *     expr   := term   (('+' | '-') term)*
 *     term   := factor (('*' | '/') factor)*
 *     factor := DIGITS | '-' factor | '(' expr ')'
 *
 * The one new idea: a prefix rule that RECURSES ON ITSELF — '-' factor — so
 * '--3' or '-(2+3)' or '3*-2' all work.  Negation is the additive inverse;
 * signed print_int shows the sign.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o calc-5-neg calc-5-neg.c ../../print-char.c ../../print-int.c ../../read-char.c
 *     $ ./calc-5-neg < calc-5-neg.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f calc-5-neg.asm < calc-5-neg.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f calc-5-neg.asm < calc-5-neg.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f calc-5-neg.asm < calc-5-neg.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f calc-5-neg.asm < calc-5-neg.input
 */
/* clang-format on */

#include "crt0.h" /* provides _start; calls my_main(argc, argv) */
#include "io.h"

static int cur; /* current lookahead character (-1 at EOF) */

static void advance(void) { cur = read_char(); }

/* Accumulate a run of decimal digits into an int (well-formed input assumed).
 */
static int parse_number(void) {
  int value = 0;
  while (cur >= '0' && cur <= '9') {
    value = value * 10 + (cur - '0');
    advance();
  }
  return value;
}

static int parse_expr(void); /* forward decl for the '(' expr ')' rule */

/* factor := DIGITS | '-' factor | '(' expr ')' */
static int parse_factor(void) {
  int value;

  if (cur == '-') {
    advance();
    return -parse_factor();
  }
  if (cur == '(') {
    advance();
    value = parse_expr();
    if (cur == ')') {
      advance();
    }
    return value;
  }
  return parse_number();
}

/* term := factor (('*' | '/') factor)* */
static int parse_term(void) {
  int value = parse_factor();
  while (true) {
    if (cur == '*') {
      advance();
      value = value * parse_factor();
    } else if (cur == '/') {
      advance();
      value = value / parse_factor();
    } else {
      return value;
    }
  }
}

/* expr := term (('+' | '-') term)* */
static int parse_expr(void) {
  int value = parse_term();
  while (true) {
    if (cur == '+') {
      advance();
      value = value + parse_term();
    } else if (cur == '-') {
      advance();
      value = value - parse_term();
    } else {
      return value;
    }
  }
}

int my_main(int argc, char** argv) {
  int value;

  (void)argc;
  (void)argv;

  advance(); /* prime the first lookahead character */
  while (cur != -1) {
    if (cur == '\n') { /* blank line */
      advance();
      continue;
    }
    value = parse_expr();
    print_int(value);
    print_char('\n');
    if (cur == '\n') {
      advance();
    }
  }
  return 0;
}
