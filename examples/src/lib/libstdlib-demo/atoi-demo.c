/* atoi-demo — exercise libstdlib's atoi over a representative
 * input set covering the interesting cases (positive, negative,
 * leading whitespace, leading '+', stops at first non-digit,
 * empty input, all-non-digit input).
 *
 * Output is deterministic and is pinned as atoi-demo.expected
 * so the asm-side run under spim can diff against the same
 * golden.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -I../libctype -I../libstdlib -o atoi-demo atoi-demo.c ../libstdlib/libstdlib.c ../../print-char.c ../../print-int.c ../../print-string.c ../libctype/libctype.c ../../lib/libstr/libstr.c
 *     $ ./atoi-demo
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../libctype/libctype.asm -f ../libstdlib/libstdlib.asm -f atoi-demo.asm
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../libctype/libctype.asm -f ../libstdlib/libstdlib.asm -f atoi-demo.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../libctype/libctype.asm -f ../libstdlib/libstdlib.asm -f atoi-demo.asm
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../libctype/libctype.asm -f ../libstdlib/libstdlib.asm -f atoi-demo.asm
 */
/* clang-format on */

#include "io.h"
#include "libstdlib.h"

static const char* cases[] = {
    "42",
    "-42",
    "+42",
    "0",
    "   17",       /* leading whitespace */
    "  -8",        /* whitespace then sign */
    "123abc",      /* digits then garbage — stops at 'a' */
    "abc",         /* no leading digits at all -> 0 */
    "",            /* empty -> 0 */
    "-2147483648", /* INT_MIN — the overflow-safe-accumulator test */
    "2147483647",  /* INT_MAX */
    " \t \n  99",  /* multi-whitespace including tab and newline */
};

#define N_CASES ((int)(sizeof cases / sizeof cases[0]))

__attribute__((noreturn)) void _start(void) {
  int i;

  for (i = 0; i < N_CASES; i++) {
    print_string("atoi(\"");
    print_string(cases[i]);
    print_string("\") = ");
    print_int(atoi(cases[i]));
    print_char('\n');
  }
  os_exit(0);
}
