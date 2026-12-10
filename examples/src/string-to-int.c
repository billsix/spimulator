/* PURPOSE: Parse a null-terminated decimal string into a signed
 *          int.  The minimal version of libc's atoi — handles a
 *          single optional `-`, then digits, stops at the first
 *          non-digit.  No whitespace skipping, no octal/hex
 *          recognition, no error reporting.
 *
 *          Used by demos that receive numeric values via argv.
 *
 *          The spim equivalent lives as a small `atoi:` subroutine
 *          inside each demo file (matching the pgu pattern of
 *          self-contained .asm files).
 */

#include "io.h"

int parse_int(const char* string) {
  int sign = 1;
  int value;
  if (*string == '-') {
    sign = -1;
    string++;
  }
  value = 0;
  while (*string >= '0' && *string <= '9') {
    value = value * 10 + (*string - '0');
    string++;
  }
  return sign * value;
}
