// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `cut -c N-M` — print byte positions
 *          N..M (1-indexed, inclusive) of each input line.
 *
 *          Invocation:
 *              cut -c N-M           -> stdin
 *              cut -c N-M -         -> stdin
 *              cut -c N-M FILE      -> reads FILE
 *
 *          Real cut also supports lists like `1,3,5-7`; we do
 *          a single range.  Real cut has -f (fields) and -b
 *          (bytes-vs-chars); those are out of scope.
 *
 *          New asm idea: **range parsing in argv** — split
 *          "N-M" into two ints at the '-' character.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o cut cut.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./cut -c 2-4 cut.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f cut.asm -c 2-4 cut.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f cut.asm -c 2-4 cut.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f cut.asm -c 2-4 cut.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f cut.asm -c 2-4 cut.input
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

#define LINEMAX 4096

const char usageMsg[] = "usage: cut -c N-M [FILE|-]\n";
const char badRangeMsg[] = "cut: bad range; need N-M with 1<=N<=M\n";
const char errMsg[] = "cut: cannot open ";

char line[LINEMAX];

/* Parse "N-M" into *low, *high.  Returns 0 on success, -1 on
 * parse error.  Both halves required. */
int32_t parse_range(const char* text, int32_t* low, int32_t* high) {
  int32_t v = 0;
  if (*text < '0' || *text > '9') return -1;
  while (*text >= '0' && *text <= '9') {
    v = v * 10 + (*text - '0');
    text++;
  }
  *low = v;
  if (*text != '-') return -1;
  text++;
  if (*text < '0' || *text > '9') return -1;
  v = 0;
  while (*text >= '0' && *text <= '9') {
    v = v * 10 + (*text - '0');
    text++;
  }
  *high = v;
  return 0;
}

int my_main(int argc, char** argv) {
  int32_t open_file;
  int32_t enough_arguments;
  int32_t not_too_many;
  int32_t argument_count_ok;
  int32_t usage_ok;
  int32_t parsed;
  int32_t lo_positive;
  int32_t in_order;
  int32_t range_ok;
  int32_t fd;
  int32_t len;
  char c;
  int32_t i;
  int32_t lo;
  int32_t hi;
  int32_t bytes_read;
  /* Require: cut -c N-M [FILE|-] */
  enough_arguments = argc >= 3;
  not_too_many = argc <= 4;
  argument_count_ok = enough_arguments && not_too_many;
  usage_ok = 0;
  if (argument_count_ok) {
    /* argv[1] must be exactly "-c"; each byte is read only after the one
     * before it matched, so a short argument is never read past its end. */
    if (argv[1][0] == '-') {
      if (argv[1][1] == 'c') {
        if (argv[1][2] == 0) {
          usage_ok = 1;
        }
      }
    }
  }
  if (!usage_ok) {
    print_string(usageMsg);
    return 1;
  }
  /* parse_range sets lo and hi only when it succeeds, so test them only
   * after it does. */
  range_ok = 0;
  parsed = parse_range(argv[2], &lo, &hi);
  if (parsed >= 0) {
    lo_positive = lo >= 1;
    in_order = lo <= hi;
    range_ok = lo_positive && in_order;
  }
  if (!range_ok) {
    print_string(badRangeMsg);
    return 1;
  }

  fd = STDIN;
  /* Open argv[3], unless it is exactly "-" (which means stdin). */
  open_file = 0;
  if (argc == 4) {
    open_file = 1;
    if (argv[3][0] == '-') {
      if (argv[3][1] == 0) {
        open_file = 0;
      }
    }
  }
  if (open_file) {
    fd = (int32_t)os_open(argv[3], OS_O_RDONLY, 0);
    if (fd < 0) {
      print_string(errMsg);
      print_string(argv[3]);
      print_char('\n');
      return 1;
    }
  }

  len = 0;
  while (1) {
    bytes_read = os_read(fd, &c, 1);
    if (bytes_read <= 0) break; /* end of input, or an error */
    if (c == '\n') {
      /* Emit chars at positions lo..hi (1-indexed, inclusive). */
      for (i = lo - 1; i < hi && i < len; i++) print_char(line[i]);
      print_char('\n');
      len = 0;
    } else if (len < LINEMAX) {
      line[len] = c;
      len++;
    }
  }
  /* Handle final line without '\n' */
  if (len > 0) {
    for (i = lo - 1; i < hi && i < len; i++) print_char(line[i]);
    print_char('\n');
  }

  if (fd != STDIN) os_close(fd);
  return 0;
}
