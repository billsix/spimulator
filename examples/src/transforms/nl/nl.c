// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `nl` — number each line of the input.
 *
 *          Invocation:
 *              nl            -> stdin
 *              nl -          -> stdin
 *              nl FILE       -> reads FILE
 *
 *          Output: "     N\t<line>" — N right-aligned in a
 *          6-char field, then a tab, then the original line.
 *          That's the canonical real-nl format minus the
 *          header/footer/section-marker support.
 *
 *          New asm idea: **width-padded integer output** —
 *          inline helper that counts digits and prints leading
 *          spaces before print_int.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o nl nl.c ../../print-char.c ../../print-int.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ printf 'one\ntwo\n' | ./nl
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ printf 'one\ntwo\n' | spimulator -f nl.asm
 *
 *   the same assembly, in the Python port:
 *     $ printf 'one\ntwo\n' | spimulator-python -f nl.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ printf 'one\ntwo\n' | spimulator-haskell -f nl.asm
 *
 *   the same assembly, in the Rust port:
 *     $ printf 'one\ntwo\n' | spimulator-rust -f nl.asm
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

#define PADWIDTH 6

const char usageMsg[] = "usage: nl [FILE|-]\n";
const char errMsg[] = "nl: cannot open ";

void print_padded(int32_t number, int32_t width) {
  /* count digits */
  int32_t digits = 1;
  int32_t t = number;
  int32_t i;
  int32_t spaces;
  while (t >= 10) {
    digits++;
    t /= 10;
  }
  spaces = width - digits;
  for (i = 0; i < spaces; i++) print_char(' ');
  print_int(number);
}

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t open_file;
  int32_t fd = STDIN;
  int32_t line_num;
  int32_t line_started;
  char c;
  int32_t bytes_read;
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
    fd = (int32_t)os_open(argv[1], OS_O_RDONLY, 0);
    if (fd < 0) {
      print_string(errMsg);
      print_string(argv[1]);
      print_char('\n');
      return 1;
    }
  }

  line_num = 1;
  line_started = 0;
  while (1) {
    bytes_read = os_read(fd, &c, 1);
    if (bytes_read <= 0) break; /* end of input, or an error */
    if (!line_started) {
      print_padded(line_num, PADWIDTH);
      print_char('\t');
      line_started = 1;
    }
    print_char(c);
    if (c == '\n') {
      line_num++;
      line_started = 0;
    }
  }

  if (fd != STDIN) os_close(fd);
  return 0;
}
// doc-region-end my_main
