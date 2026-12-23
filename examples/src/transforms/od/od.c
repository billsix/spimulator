// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `od -c` — dump input as 16 bytes per
 *          row, each byte shown as its printable character (or
 *          a backslash escape, or 3-digit octal).
 *
 *          Invocation:
 *              od            -> stdin
 *              od -          -> stdin
 *              od FILE       -> reads FILE
 *
 *          Output format:
 *              0000000   h   e   l   l   o   ,       w   o   r ...
 *              0000020  \n
 *              0000022
 *
 *          The leading offset is a 7-digit octal number,
 *          right-aligned.  Each byte takes 4 columns: 3 chars
 *          + 1 space.  Common control chars get named escapes
 *          (\n \t \r \0); other non-printables go as 3-char
 *          octal (e.g. \033 for ESC).
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o od od.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ printf 'hi\n' | ./od
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ printf 'hi\n' | spimulator -f od.asm
 *
 *   the same assembly, in the Python port:
 *     $ printf 'hi\n' | spimulator-python -f od.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ printf 'hi\n' | spimulator-haskell -f od.asm
 *
 *   the same assembly, in the Rust port:
 *     $ printf 'hi\n' | spimulator-rust -f od.asm
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

static const char esc_0[] = "  \\0";
static const char esc_b[] = "  \\b";
static const char esc_t[] = "  \\t";
static const char esc_n[] = "  \\n";
static const char esc_v[] = "  \\v";
static const char esc_f[] = "  \\f";
static const char esc_r[] = "  \\r";
static const char usageMsg[] = "usage: od [FILE|-]\n";
static const char errMsg[] = "od: cannot open ";

static void print_offset(int offset) {
  /* 7-digit octal, right-aligned, zero-padded */
  char buf[8];
  int i;
  buf[7] = 0;
  for (i = 6; i >= 0; i--) {
    buf[i] = '0' + (offset & 7);
    offset >>= 3;
  }
  print_string(buf);
}

static void print_byte_c(unsigned char byte) {
  /* 3-char representation, right-aligned to 3 chars when possible.
     This is what `od -c` does. */
  if (byte == '\0') {
    print_string(esc_0);
    return;
  }
  if (byte == '\b') {
    print_string(esc_b);
    return;
  }
  if (byte == '\t') {
    print_string(esc_t);
    return;
  }
  if (byte == '\n') {
    print_string(esc_n);
    return;
  }
  if (byte == '\v') {
    print_string(esc_v);
    return;
  }
  if (byte == '\f') {
    print_string(esc_f);
    return;
  }
  if (byte == '\r') {
    print_string(esc_r);
    return;
  }
  if (byte >= 0x20 && byte < 0x7f) {
    print_char(' ');
    print_char(' ');
    print_char(' ');
    print_char((char)byte);
    return;
  }
  /* 3-digit octal */
  print_char(' ');
  print_char('0' + ((byte >> 6) & 7));
  print_char('0' + ((byte >> 3) & 7));
  print_char('0' + (byte & 7));
}

int my_main(int argc, char** argv) {
  int open_file;
  int fd = STDIN;
  int offset;
  int col;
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

  offset = 0;
  col = 0;
  while (1) {
    bytes_read = os_read(fd, &c, 1);
    if (bytes_read <= 0) break; /* end of input, or an error */
    if (col == 0) {
      print_offset(offset);
    }
    print_byte_c((unsigned char)c);
    col++;
    offset++;
    if (col == 16) {
      print_char('\n');
      col = 0;
    }
  }
  if (col > 0) print_char('\n');
  print_offset(offset);
  print_char('\n');

  if (fd != STDIN) os_close(fd);
  return 0;
}
