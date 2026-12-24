/* SPIM S20 MIPS simulator.
   The part of C23's <stdbit.h> the simulator uses (stdc_leading_zeros and
   stdc_leading_ones), for a C library that has no <stdbit.h>: musl 1.2.6,
   which spimulator is linked with (tasks/reference/static-musl-binary.md).
   meson.build puts this directory on the include path only when the C
   library's own <stdbit.h> is missing.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef SPIM_COMPAT_STDBIT_H
#define SPIM_COMPAT_STDBIT_H

#include <limits.h> /* for CHAR_BIT */

/* The number of leading zero bits in VALUE; all of them when VALUE is 0
   (__builtin_clz is undefined for 0). */
static inline unsigned int stdc_leading_zeros_ui(unsigned int value) {
  if (value == 0) {
    return (unsigned int)(sizeof value * CHAR_BIT);
  }
  return (unsigned int)__builtin_clz(value);
}

static inline unsigned int stdc_leading_zeros_ul(unsigned long value) {
  if (value == 0) {
    return (unsigned int)(sizeof value * CHAR_BIT);
  }
  return (unsigned int)__builtin_clzl(value);
}

static inline unsigned int stdc_leading_zeros_ull(unsigned long long value) {
  if (value == 0) {
    return (unsigned int)(sizeof value * CHAR_BIT);
  }
  return (unsigned int)__builtin_clzll(value);
}

/* The number of leading one bits in VALUE: the leading zeros of its
   complement. */
static inline unsigned int stdc_leading_ones_ui(unsigned int value) {
  return stdc_leading_zeros_ui(~value);
}

static inline unsigned int stdc_leading_ones_ul(unsigned long value) {
  return stdc_leading_zeros_ul(~value);
}

static inline unsigned int stdc_leading_ones_ull(unsigned long long value) {
  return stdc_leading_zeros_ull(~value);
}

/* The type-generic forms, for the unsigned types at least as wide as int. */
#define stdc_leading_zeros(value)           \
  _Generic((value),                         \
      unsigned int: stdc_leading_zeros_ui,  \
      unsigned long: stdc_leading_zeros_ul, \
      unsigned long long: stdc_leading_zeros_ull)(value)

#define stdc_leading_ones(value)           \
  _Generic((value),                        \
      unsigned int: stdc_leading_ones_ui,  \
      unsigned long: stdc_leading_ones_ul, \
      unsigned long long: stdc_leading_ones_ull)(value)

#endif /* SPIM_COMPAT_STDBIT_H */
