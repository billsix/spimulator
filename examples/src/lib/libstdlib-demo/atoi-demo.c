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

static const char in0[] = "42";
static const char in1[] = "-42";
static const char in2[] = "+42";
static const char in3[] = "0";
static const char in4[] = "   17";
static const char in5[] = "  -8";
static const char in6[] = "123abc";
static const char in7[] = "abc";
static const char in8[] = "";
static const char in9[] = "-2147483648";
static const char in10[] = "2147483647";
static const char in11[] = " \t \n  99";
static const char fmt_pre[] = "atoi(\"";
static const char fmt_mid[] = "\") = ";

static const char* cases[] = {
    in0,
    in1,
    in2,
    in3,
    in4,  /* leading whitespace */
    in5,  /* whitespace then sign */
    in6,  /* digits then garbage — stops at 'a' */
    in7,  /* no leading digits at all -> 0 */
    in8,  /* empty -> 0 */
    in9,  /* INT_MIN — the overflow-safe-accumulator test */
    in10, /* INT_MAX */
    in11, /* multi-whitespace including tab and newline */
};

#define N_CASES ((int)(sizeof cases / sizeof cases[0]))

__attribute__((noreturn)) void _start(void) {
  int i;

  for (i = 0; i < N_CASES; i++) {
    print_string(fmt_pre);
    print_string(cases[i]);
    print_string(fmt_mid);
    print_int(atoi(cases[i]));
    print_char('\n');
  }
  os_exit(0);
}
