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

/* PURPOSE: Solve the N-Queens problem and print every solution.
 *          Each solution is a single line of N space-separated
 *          column indices — `columns[row]` is the column the
 *          queen on `row` sits in.
 *
 *          Invocation:
 *              queens            -> N=8 (default; 92 solutions)
 *              queens N          -> N from argv (1 <= N <= 12)
 *
 *          The famous count for 8-queens is 92.  For larger N
 *          the count grows fast: 9 → 352, 10 → 724, 11 → 2680,
 *          12 → 14200.  Capped at 12 so the output is
 *          finite-ish.
 *
 *          The asm-side lesson is backtracking with a per-call
 *          12-byte stack frame.  The `col` loop counter must
 *          live on the stack because each recursive `solve`
 *          call has its own.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o queens queens.c ../../string-to-int.c ../../print-char.c ../../print-int.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./queens 6
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../../string-to-int.asm -f queens.asm 6
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../../string-to-int.asm -f queens.asm 6
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../../string-to-int.asm -f queens.asm 6
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../../string-to-int.asm -f queens.asm 6
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

#define MAX_N 12
#define DEFAULT_N 8

const char usageMsg[] = "usage: queens [N]   (1 <= N <= 12)\n";
const char argsMsg[] = "usage: queens [N]\n";

int32_t columns[MAX_N];
int32_t N_global;

int32_t safe(int32_t row, int32_t col) {
  int32_t i;
  int32_t c;
  int32_t column_offset;
  int32_t row_distance;

  for (i = 0; i < row; i++) {
    c = columns[i];
    if (c == col) return 0;  // same column
    /* On a diagonal, the columns differ by as much as the rows do. */
    column_offset = c - col;
    row_distance = row - i;
    if (column_offset == row_distance) return 0;  // one diagonal
    column_offset = col - c;
    if (column_offset == row_distance) return 0;  // the other diagonal
  }
  return 1;
}

void print_solution(void) {
  int32_t i;

  for (i = 0; i < N_global; i++) {
    print_int(columns[i]);
    print_char(' ');
  }
  print_char('\n');
}

// doc-region-begin solve
void solve(int32_t row) {
  int32_t col;

  if (row == N_global) {
    print_solution();
    return;
  }
  for (col = 0; col < N_global; col++) {
    if (safe(row, col)) {
      columns[row] = col;
      solve(row + 1);
    }
  }
}
// doc-region-end solve

int my_main(int argc, char** argv) {
  N_global = DEFAULT_N;
  if (argc == 2) {
    N_global = parse_int(argv[1]);
    if (N_global < 1 || N_global > MAX_N) {
      print_string(usageMsg);
      return 1;
    }
  } else if (argc > 2) {
    print_string(argsMsg);
    return 1;
  }
  solve(0);
  return 0;
}
