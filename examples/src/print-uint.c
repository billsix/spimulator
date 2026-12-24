/* PURPOSE: Write the decimal representation of an UNSIGNED 32-bit
 *          int to stdout.  Mirrors print_int but skips the
 *          sign-handling so values > INT_MAX render correctly
 *          (e.g. CRC32 values, which routinely exceed 2^31).
 *
 *          spim's print_int syscall (`li $v0, 1`) is signed, so
 *          the spim equivalent does the digit conversion by hand:
 *          print_uint in print-uint.asm, which a demo loads with
 *          `-f ../../print-uint.asm` before its own file.
 */

#include "io.h"

void print_uint(uint32_t value) {
  char buf[16];
  int32_t pos = (int32_t)sizeof(buf);

  do {
    pos--;
    buf[pos] = (char)('0' + (value % 10u));
    value /= 10u;
  } while (value != 0);

  os_write(STDOUT, &buf[pos], (size_t)((int32_t)sizeof(buf) - pos));
}
