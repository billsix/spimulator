/* str-demo — exercise every libstr function over a fixed set of
 * hardcoded subcases.  One line per subcase:
 *
 *     strcmp_eq=PASS
 *     memmove_bwd_overlap=PASS
 *
 * Each subcase computes a boolean from a libstr call and its
 * known-correct expected value, then prints `name=PASS` (or
 * `name=FAIL` if the library were ever wrong).  Because libstr.c
 * and libstr.asm implement the SAME algorithms correctly, every
 * subcase prints PASS and the C and asm outputs are byte-for-byte
 * identical — this file's output IS the golden (str-demo.expected).
 *
 * Coverage: equal / unequal / prefix string compares, bounded
 * compares, copy + bounded copy with NUL padding, forward and
 * reverse byte search, bounded memory search, sized memcpy,
 * memset fill and clear, and memmove with forward-overlap,
 * backward-overlap, and non-overlapping regions.
 */

/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -I../libstr -o str-demo str-demo.c ../libstr/libstr.c ../../print-string.c
 *     $ ./str-demo
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f ../libstr/libstr.asm -f str-demo.asm
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f ../libstr/libstr.asm -f str-demo.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f ../libstr/libstr.asm -f str-demo.asm
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f ../libstr/libstr.asm -f str-demo.asm
 */
/* clang-format on */

#include "io.h"
#include "libstr.h"

const char s_pass[] = "=PASS\n";
const char s_fail[] = "=FAIL\n";
const char lbl_strlen_empty[] = "strlen_empty";
const char s_empty[] = "";
const char lbl_strlen_hello[] = "strlen_hello";
const char s_hello[] = "hello";
const char lbl_strcmp_eq[] = "strcmp_eq";
const char s_abc[] = "abc";
const char lbl_strcmp_lt[] = "strcmp_lt";
const char s_abd[] = "abd";
const char lbl_strcmp_gt[] = "strcmp_gt";
const char lbl_strcmp_prefix[] = "strcmp_prefix";
const char s_ab[] = "ab";
const char lbl_strncmp_eq[] = "strncmp_eq";
const char s_abcXX[] = "abcXX";
const char s_abcYY[] = "abcYY";
const char lbl_strncmp_diff[] = "strncmp_diff";
const char lbl_strcpy_basic[] = "strcpy_basic";
const char s_hi[] = "hi";
const char lbl_strncpy_pad[] = "strncpy_pad";
const char lbl_strncpy_trunc[] = "strncpy_trunc";
const char lbl_strchr_found[] = "strchr_found";
const char lbl_strchr_notfound[] = "strchr_notfound";
const char lbl_strchr_nul[] = "strchr_nul";
const char lbl_memchr_found[] = "memchr_found";
const char lbl_memchr_notfound[] = "memchr_notfound";
const char lbl_memchr_bounded[] = "memchr_bounded";
const char s_abcdef[] = "abcdef";
const char lbl_memcpy_basic[] = "memcpy_basic";
const char s_ZZ[] = "ZZ";
const char lbl_memcpy_size0[] = "memcpy_size0";
const char lbl_memset_fill[] = "memset_fill";
const char lbl_memset_zero[] = "memset_zero";
const char lbl_memmove_fwd[] = "memmove_fwd_overlap";
const char lbl_memmove_bwd[] = "memmove_bwd_overlap";
const char s_xyz[] = "xyz";
const char lbl_memmove_nonoverlap[] = "memmove_nonoverlap";

/* The buffers the copying routines write into. */
char buf[16];
char mm_fwd[] = "abcdef"; /* changed in place by memmove */
char mm_bwd[] = "abcdef"; /* changed in place by memmove */
char mm_dst[8];

/* Print "<name>=PASS\n" or "<name>=FAIL\n". */
void report(const char* name, int32_t ok) {
  print_string(name);
  if (ok) {
    print_string(s_pass);
  } else {
    print_string(s_fail);
  }
}

__attribute__((noreturn)) void _start(void) {
  const char* s;
  const char* m;

  /* ---- strlen: byte loop to the NUL sentinel ---- */
  report(lbl_strlen_empty, strlen(s_empty) == 0);
  report(lbl_strlen_hello, strlen(s_hello) == 5);

  /* ---- strcmp: three-way byte compare ---- */
  report(lbl_strcmp_eq, strcmp(s_abc, s_abc) == 0);
  report(lbl_strcmp_lt, strcmp(s_abc, s_abd) < 0);
  report(lbl_strcmp_gt, strcmp(s_abd, s_abc) > 0);
  report(lbl_strcmp_prefix, strcmp(s_abc, s_ab) > 0); /* longer > its prefix */

  /* ---- strncmp: compare bounded by a count ---- */
  report(lbl_strncmp_eq, strncmp(s_abcXX, s_abcYY, 3) == 0); /* first 3 match */
  report(lbl_strncmp_diff, strncmp(s_abc, s_abd, 3) < 0);

  /* ---- strcpy: copy including the NUL ---- */
  strcpy(buf, s_hello);
  report(lbl_strcpy_basic, strcmp(buf, s_hello) == 0);

  /* ---- strncpy: bounded copy, NUL-padded ---- */
  strncpy(buf, s_hi, 5); /* -> 'h','i','\0','\0','\0' */
  report(lbl_strncpy_pad,
         buf[0] == 'h' && buf[1] == 'i' && buf[2] == '\0' && buf[3] == '\0' &&
             buf[4] == '\0');
  strncpy(buf, s_hello, 3); /* -> 'h','e','l' with NO terminator */
  report(lbl_strncpy_trunc, buf[0] == 'h' && buf[1] == 'e' && buf[2] == 'l');

  /* ---- strchr: pointer-returning byte search (NUL matches) ---- */
  s = s_hello;
  report(lbl_strchr_found, strchr(s, 'l') == s + 2); /* first 'l' */
  report(lbl_strchr_notfound, strchr(s, 'z') == NULL);
  report(lbl_strchr_nul, strchr(s, '\0') == s + 5); /* the terminator */

  /* ---- memchr: bounded byte search ---- */
  m = s_hello;
  report(lbl_memchr_found, memchr(m, 'l', 5) == m + 2);
  report(lbl_memchr_notfound, memchr(m, 'z', 5) == NULL);
  report(lbl_memchr_bounded, memchr(m, 'o', 3) == NULL); /* 'o' is past n=3 */

  /* ---- memcpy: count-driven copy ---- */
  memcpy(buf, s_abcdef, 6);
  report(lbl_memcpy_basic, buf[0] == 'a' && buf[3] == 'd' && buf[5] == 'f');
  memcpy(buf, s_ZZ, 0); /* n=0 copies nothing */
  report(lbl_memcpy_size0, buf[0] == 'a');

  /* ---- memset: count-driven fill ---- */
  memset(buf, 'x', 4);
  report(lbl_memset_fill,
         buf[0] == 'x' && buf[1] == 'x' && buf[2] == 'x' && buf[3] == 'x');
  memset(buf, 0, 3);
  report(lbl_memset_zero, buf[0] == 0 && buf[1] == 0 && buf[2] == 0);

  /* ---- memmove: overlap-aware copy ---- */
  memmove(mm_fwd, mm_fwd + 1, 4); /* dst<src, forward -> "bcdeef" */
  report(lbl_memmove_fwd,
         mm_fwd[0] == 'b' && mm_fwd[1] == 'c' && mm_fwd[2] == 'd' &&
             mm_fwd[3] == 'e' && mm_fwd[4] == 'e' && mm_fwd[5] == 'f');
  memmove(mm_bwd + 1, mm_bwd, 4); /* dst>src, backward -> "aabcdf" */
  report(lbl_memmove_bwd,
         mm_bwd[0] == 'a' && mm_bwd[1] == 'a' && mm_bwd[2] == 'b' &&
             mm_bwd[3] == 'c' && mm_bwd[4] == 'd' && mm_bwd[5] == 'f');
  memmove(mm_dst, s_xyz, 4); /* non-overlapping -> "xyz\0" */
  report(lbl_memmove_nonoverlap,
         mm_dst[0] == 'x' && mm_dst[1] == 'y' && mm_dst[2] == 'z' &&
             mm_dst[3] == '\0');

  os_exit(0);
}
