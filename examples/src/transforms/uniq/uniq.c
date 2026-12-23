// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `uniq` — collapse adjacent duplicate
 *          lines in the input.
 *
 *          Invocation:
 *              uniq            -> stdin
 *              uniq -          -> stdin
 *              uniq FILE       -> reads FILE
 *
 *          The asm pattern this introduces: a "previous line"
 *          cache held in a buffer.  After reading each line,
 *          compare to the prev buffer; if different, print and
 *          copy current to prev.
 *
 *          Real uniq has -c, -d, -u flags; we do the default
 *          collapse-only behaviour.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o uniq uniq.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./uniq uniq.input
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f uniq.asm uniq.input
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f uniq.asm uniq.input
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f uniq.asm uniq.input
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f uniq.asm uniq.input
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

#define LINEMAX 1024

static const char nlMsg[] = "\n";
static const char usageMsg[] = "usage: uniq [FILE|-]\n";
static const char errMsg[] = "uniq: cannot open ";

static char prev_line[LINEMAX];
static int prev_len = -1; /* -1 = "no previous line yet" */
static char cur_line[LINEMAX];
static int cur_len = 0;

static int lines_equal(const char* left,
                       int left_length,
                       const char* right,
                       int right_length) {
  int i;

  if (left_length != right_length) return 0;
  for (i = 0; i < left_length; i++)
    if (left[i] != right[i]) return 0;
  return 1;
}

static void emit_if_new(void) {
  int i;

  if (prev_len < 0 || !lines_equal(cur_line, cur_len, prev_line, prev_len)) {
    os_write(STDOUT, cur_line, cur_len);
    os_write(STDOUT, nlMsg, 1);
    /* copy cur into prev */
    for (i = 0; i < cur_len; i++) prev_line[i] = cur_line[i];
    prev_len = cur_len;
  }
}

int my_main(int argc, char** argv) {
  int open_file;
  int fd = STDIN;
  char c;
  long bytes_read;
  if (argc > 2) {
    print_string(usageMsg);
    return 1;
  }
  /* Open argv[1], unless it is exactly "-" (which means stdin). */
  open_file = 0;
  if (argc == 2) {
    open_file = 1;
    if (argv[1][0] == '-') {
      if (argv[1][1] == 0) {
        open_file = 0;
      }
    }
  }
  if (open_file) {
    fd = (int)os_open(argv[1], OS_O_RDONLY, 0);
    if (fd < 0) {
      print_string(errMsg);
      print_string(argv[1]);
      print_char('\n');
      return 1;
    }
  }

  while (1) {
    bytes_read = os_read(fd, &c, 1);
    if (bytes_read <= 0) break; /* end of input, or an error */
    if (c == '\n') {
      emit_if_new();
      cur_len = 0;
    } else if (cur_len < LINEMAX) {
      cur_line[cur_len] = c;
      cur_len++;
    }
  }
  if (cur_len > 0) emit_if_new(); /* final line without trailing \n */

  if (fd != STDIN) os_close(fd);
  return 0;
}
