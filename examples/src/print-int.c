/* PURPOSE: Write the decimal representation of an int to stdout.
 *
 * No libc.  We do the digit conversion inline as an unsigned
 * loop so INT_MIN works correctly (its absolute value does not
 * fit in an int).  The companion routine `integer2string` in
 * integer-to-string.c is the book's unsigned-only version — left
 * alone here so it stays a 1:1 match with the spim assembly.
 *
 * The spim equivalent of this whole function is
 *   `li $v0, 1 ; move $a0, n ; syscall`.
 */

#include "io.h"

void print_int(int32_t value) {
  char buf[16];
  int32_t pos = (int32_t)sizeof(buf); /* write digits right-to-left */
  int32_t is_negative = 0;
  uint32_t u;

  if (value < 0) {
    is_negative = 1;
    u = (uint32_t)(-(value + 1)) + 1u; /* INT_MIN-safe abs */
  } else {
    u = (uint32_t)value;
  }

  do {
    pos--;
    buf[pos] = (char)('0' + (u % 10u));
    u /= 10u;
  } while (u != 0);

  if (is_negative) {
    pos--;
    buf[pos] = '-';
  }

  os_write(STDOUT, &buf[pos], (size_t)((int32_t)sizeof(buf) - pos));
}
