/* PURPOSE: Parse a null-terminated decimal string into a signed
 *          int.  The minimal version of libc's atoi — handles a
 *          single optional `-`, then digits, stops at the first
 *          non-digit.  No whitespace skipping, no octal/hex
 *          recognition, no error reporting.
 *
 *          Used by demos that receive numeric values via argv.
 *
 *          The spim equivalent is parse_int in string-to-int.asm,
 *          which a demo loads with `-f ../../string-to-int.asm`
 *          before its own file.  arguments/factorial keeps a
 *          private `atoi:` of its own: walking through it is that
 *          demo's lesson.
 */

#include "io.h"

int32_t parse_int(const char* string) {
  int32_t sign = 1;
  int32_t value;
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
