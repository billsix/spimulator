// Copyright (c) 2026 William Emerison Six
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

/* PURPOSE: A test for spimcc, not a teaching demo: expressions whose wrong
 *          code no demo would show.  test_spimcc.py compares its output with
 *          the native build's.  Each line printed names what it checks.
 */
/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o expressions expressions.c ../../print-char.c ../../print-int.c ../../print-string.c ../../print-uint.c ../../lib/libstr/libstr.c
 *     $ ./expressions
 */
/* clang-format on */

#include "io.h" /* a comment that starts on a directive's line
                   and ends on a later one */

const char pointerSum[] = "pointer + int, int + pointer, +=, -=: ";
const char pointerDifference[] = "pointer - pointer: ";
const char unsignedDivide[] =
    "unsigned / with a signed expression on the right: ";
const char shifts[] = ">> of int by unsigned, of unsigned by int: ";
const char lateDefine[] = "#define after a function, of an expression: ";
const char functionAddress[] = "a function's address is the same twice: ";
const char tableOfNames[] = "a table of arrays: ";

int numbers[] = {10, 20, 30, 40, 50};
const int minusTwo[] = {-2, 3};
const char first[] = "first";
const char second[] = "second";
const char* names[] = {first, (const char*)second};

void show(int value) {
  print_int(value);
  print_char(' ');
}

int three(void) { return 3; }
#define COUNT ((int)(sizeof(numbers) / sizeof(numbers[0])))
#define LAST (COUNT - 1)

int same(const void* left, const void* right) { return left == right; }

__attribute__((noreturn)) void _start(void) {
  int* pointer;
  int negative;
  unsigned int large;
  unsigned int two;

  print_string(pointerSum);
  pointer = numbers + 1;
  show(*pointer);
  pointer = 2 + numbers;
  show(*pointer);
  pointer += 2;
  show(*pointer);
  pointer -= three();
  show(*pointer);
  print_char('\n');

  print_string(pointerDifference);
  pointer = numbers + 4;
  show((int)(pointer - numbers));
  print_char('\n');

  print_string(unsignedDivide);
  large = 4000000000;
  two = 2;
  print_uint(large / (unsigned int)(1 + 1));
  print_char(' ');
  print_uint(large / (two * two));
  print_char('\n');

  print_string(shifts);
  negative = -16;
  show(negative >> two);
  print_uint(large >> 4);
  print_char(' ');
  negative >>= two;
  show(negative);
  print_char('\n');

  print_string(lateDefine);
  show(COUNT);
  show(numbers[LAST]);
  show(LAST * 2);
  print_char('\n');

  print_string(functionAddress);
  show(same((const void*)three, (const void*)three));
  show(same((const void*)three, (const void*)same));
  print_char('\n');

  print_string(tableOfNames);
  print_string(names[0]);
  print_char(' ');
  print_string(names[1]);
  print_char(' ');
  show(minusTwo[0]);
  print_char('\n');
  os_exit(0);
}
