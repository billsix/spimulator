/* bsearch-demo — exercise libstdlib's bsearch over a sorted
 * int array.  Searches several keys: some present (including
 * boundaries), some absent (including below/above the range).
 *
 * Output reports the INDEX of the match rather than the raw
 * pointer, so the C version and the spim version agree.
 *
 * Same pattern as the other libstdlib demos: deterministic
 * stdout, pinned as bsearch-demo.expected.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -I../libctype -I../libstdlib -o bsearch-demo bsearch-demo.c ../libstdlib/libstdlib.c ../../print-char.c ../../print-int.c ../../print-string.c ../libctype/libctype.c ../../lib/libstr/libstr.c
 *     $ ./bsearch-demo
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../libctype/libctype.asm -f ../libstdlib/libstdlib.asm -f bsearch-demo.asm
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../libctype/libctype.asm -f ../libstdlib/libstdlib.asm -f bsearch-demo.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../libctype/libctype.asm -f ../libstdlib/libstdlib.asm -f bsearch-demo.asm
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../libctype/libctype.asm -f ../libstdlib/libstdlib.asm -f bsearch-demo.asm
 */
/* clang-format on */

#include "io.h"
#include "libstdlib.h"

const char fmt_pre[] = "bsearch(";
const char fmt_eq[] = ") = ";
const char fmt_idx[] = "idx ";
const char fmt_nf[] = "not found";

const int32_t data[] = {5, 12, 23, 34, 47, 56, 67, 78, 89, 100};
#define N ((uint32_t)(sizeof data / sizeof data[0]))

/* Comparator on ints — the classic `*(int32_t*)a - *(int32_t*)b` form.
 * Beware of overflow on very large/very negative values; safe
 * for the demo's modest ints. */
int int_cmp(const void* a, const void* b) {
  int32_t ia = *(const int32_t*)a;
  int32_t ib = *(const int32_t*)b;
  return ia - ib;
}

const int32_t keys[] = {
    5,   /* first element */
    47,  /* middle, present */
    100, /* last element */
    23,  /* present, near front */
    89,  /* present, near back */
    50,  /* between 47 and 56 — absent */
    0,   /* below the range */
    200, /* above the range */
    13,  /* between 12 and 23 — absent */
};
#define N_KEYS ((int32_t)(sizeof keys / sizeof keys[0]))

__attribute__((noreturn)) void _start(void) {
  int32_t i;
  int32_t key;
  int32_t* found;

  for (i = 0; i < N_KEYS; i++) {
    key = keys[i];
    found = (int32_t*)bsearch(&key, data, N, sizeof(int32_t), int_cmp);
    print_string(fmt_pre);
    print_int(key);
    print_string(fmt_eq);
    if (found) {
      print_string(fmt_idx);
      print_int((int32_t)(found - data));
    } else {
      print_string(fmt_nf);
    }
    print_char('\n');
  }
  os_exit(0);
}
