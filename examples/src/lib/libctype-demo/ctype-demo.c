/* ctype-demo — exercise every libctype function across the
 * printable-ASCII range (32..126).  One row per byte.  The
 * output IS the golden file: deterministic, easy to diff
 * against the asm-side run under spim.
 *
 * Format per row:
 *   c=NNN '<char>'  alpha=X alnum=X digit=X upper=X lower=X space=X up='<char>'
 * lo='<char>'
 *
 * Skips 0..31 and 127 (non-printable) so print_char doesn't emit
 * control bytes into the golden — exercises the functions just
 * the same.  isspace covers '\t'..'\r' (which are skipped) but
 * also ' ' (which is in range), so it still gets tested.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -I../libctype -o ctype-demo ctype-demo.c ../libctype/libctype.c ../../print-char.c ../../print-int.c ../../print-string.c ../../lib/libstr/libstr.c
 *     $ ./ctype-demo
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../libctype/libctype.asm -f ctype-demo.asm
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../libctype/libctype.asm -f ctype-demo.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../libctype/libctype.asm -f ctype-demo.asm
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../libctype/libctype.asm -f ctype-demo.asm
 */
/* clang-format on */

#include "io.h"
#include "libctype.h"

static const char msg_c_eq[] = "c=";
static const char msg_sp_quote[] = " '";
static const char msg_q_alpha[] = "'  alpha=";
static const char msg_alnum[] = " alnum=";
static const char msg_digit[] = " digit=";
static const char msg_upper[] = " upper=";
static const char msg_lower[] = " lower=";
static const char msg_space[] = " space=";
static const char msg_up_q[] = "  up='";
static const char msg_q_lo_q[] = "' lo='";
static const char msg_q_nl[] = "'\n";

__attribute__((noreturn)) void _start(void) {
  int c;

  for (c = 32; c <= 126; c++) {
    print_string(msg_c_eq);
    print_int(c);
    print_string(msg_sp_quote);
    print_char((char)c);
    print_string(msg_q_alpha);
    print_int(isalpha(c));
    print_string(msg_alnum);
    print_int(isalnum(c));
    print_string(msg_digit);
    print_int(isdigit(c));
    print_string(msg_upper);
    print_int(isupper(c));
    print_string(msg_lower);
    print_int(islower(c));
    print_string(msg_space);
    print_int(isspace(c));
    print_string(msg_up_q);
    print_char((char)toupper(c));
    print_string(msg_q_lo_q);
    print_char((char)tolower(c));
    print_string(msg_q_nl);
  }
  os_exit(0);
}
