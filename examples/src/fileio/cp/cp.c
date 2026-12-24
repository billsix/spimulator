// Copyright (c) 2021-2026 William Emerison Six (MIT)

/* PURPOSE: A simplified `cp SRC DST` — copy SRC to DST.
 *
 *          Invocation:
 *              cp SRC DST
 *
 *          Opens SRC for reading, opens DST for writing with
 *          O_CREAT | O_TRUNC | mode 0644.  Block-I/O loop in
 *          between.
 *
 *          First demo where output goes to a CREATED file —
 *          cat / nologin opened files read-only.
 *          Demonstrates the file-creation half of open().
 *
 *          No flag machinery (`-a -i -p -R` from real cp are
 *          out of scope).  Single source + dest only.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o cp cp.c ../../print-char.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./cp cp.c cp-copy.c
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f cp.asm cp.c cp-copy.c
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f cp.asm cp.c cp-copy.c
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f cp.asm cp.c cp-copy.c
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f cp.asm cp.c cp-copy.c
 */
/* clang-format on */

#include "io.h"
#include "crt0.h"

#define BUFSIZE 4096

const char usageMsg[] = "usage: cp SRC DST\n";
const char openSrcErr[] = "cp: cannot open ";
const char openDstErr[] = "cp: cannot create ";

char buf[BUFSIZE];

// doc-region-begin my_main
int my_main(int argc, char** argv) {
  int32_t src;
  int32_t dst;
  int32_t n;

  if (argc != 3) {
    print_string(usageMsg);
    return 1;
  }

  src = (int32_t)os_open(argv[1], OS_O_RDONLY, 0);
  if (src < 0) {
    print_string(openSrcErr);
    print_string(argv[1]);
    print_char('\n');
    return 1;
  }

  dst = (int32_t)os_open(argv[2], OS_O_WRONLY | OS_O_CREAT | OS_O_TRUNC, 0644);
  if (dst < 0) {
    print_string(openDstErr);
    print_string(argv[2]);
    print_char('\n');
    os_close(src);
    return 1;
  }

  while (1) {
    n = os_read(src, buf, sizeof(buf));
    if (n <= 0) break; /* end of input */
    os_write(dst, buf, n);
  }

  os_close(src);
  os_close(dst);
  if (n < 0) return 1; /* the read failed */
  return 0;
}
// doc-region-end my_main
