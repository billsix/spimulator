/* SPIM S20 MIPS simulator.
   The integer ALU: a bit-level model built from gates (alu.c), and the
   arithmetic the simulator runs, which is either that model or the host's.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef ALU_H
#define ALU_H

#include <stdckdint.h>
#include <stdint.h>

/* A 32-bit adder's outputs: the sum, the carry out of bit 31, and signed
   overflow (the carry into bit 31 differs from the carry out of it). */
typedef struct alu_sum {
  uint32_t value;
  bool carry_out;
  bool overflow;
} alu_sum;

/* A 64-bit result in two words, as the HI and LO registers hold it: a
   product, or a remainder (high) and quotient (low). */
typedef struct alu_pair {
  uint32_t high;
  uint32_t low;
} alu_pair;

/* The bit-level ALU of Patterson & Hennessy, *Computer Organization and
   Design*, chapter 3 and appendix A, in alu.c.  Every operation is built
   from one-bit gates: a ripple-carry adder of 32 full-adder slices, a
   subtractor that inverts B and carries in 1, a five-stage barrel shifter of
   2-to-1 multiplexers, the shift-and-add multiplier and the restoring
   divider.  Always compiled; tests/alu-check.c compares it with the host's
   arithmetic, and a build with -Dsoftware_alu=true runs programs on it. */
alu_sum alu_add_with_carry(uint32_t a, uint32_t b, bool carry_in);
alu_sum alu_add(uint32_t a, uint32_t b);
/* a + ~b + carry_in: carry_in 1 is a plain subtraction, and a carry out of 1
   means no borrow (a >= b, unsigned). */
alu_sum alu_subtract_with_carry(uint32_t a, uint32_t b, bool carry_in);
alu_sum alu_subtract(uint32_t a, uint32_t b);
uint32_t alu_and(uint32_t a, uint32_t b);
uint32_t alu_or(uint32_t a, uint32_t b);
uint32_t alu_xor(uint32_t a, uint32_t b);
uint32_t alu_nor(uint32_t a, uint32_t b);
bool alu_set_on_less_than(uint32_t a, uint32_t b);
bool alu_set_on_less_than_unsigned(uint32_t a, uint32_t b);
/* The shifts use the amount's low five bits, as the hardware does. */
uint32_t alu_shift_left_logical(uint32_t value, uint32_t amount);
uint32_t alu_shift_right_logical(uint32_t value, uint32_t amount);
uint32_t alu_shift_right_arithmetic(uint32_t value, uint32_t amount);
alu_pair alu_multiply(uint32_t multiplicand, uint32_t multiplier);
alu_pair alu_multiply_unsigned(uint32_t multiplicand, uint32_t multiplier);
/* Remainder in high, quotient in low.  The caller rules out a zero divisor
   (and, signed, the one overflow, 0x80000000 / -1): MIPS leaves both
   undefined. */
alu_pair alu_divide(uint32_t dividend, uint32_t divisor);
alu_pair alu_divide_unsigned(uint32_t dividend, uint32_t divisor);

/* The arithmetic run.c executes.  A build with SPIM_SOFTWARE_ALU set (meson
   -Dsoftware_alu=true) runs every integer instruction on the bit-level ALU
   above; the default build uses the host's operators, inlined, as SPIM did
   before the ALU existed: ckd_add/ckd_sub for signed overflow, and the
   16-bit-halves multiply.  Both give the same bits for every input. */
#ifdef SPIM_SOFTWARE_ALU

static inline alu_sum arithmetic_add_with_carry(uint32_t a,
                                                uint32_t b,
                                                bool carry_in) {
  return alu_add_with_carry(a, b, carry_in);
}
static inline alu_sum arithmetic_subtract_with_carry(uint32_t a,
                                                     uint32_t b,
                                                     bool carry_in) {
  return alu_subtract_with_carry(a, b, carry_in);
}
static inline uint32_t arithmetic_and(uint32_t a, uint32_t b) {
  return alu_and(a, b);
}
static inline uint32_t arithmetic_or(uint32_t a, uint32_t b) {
  return alu_or(a, b);
}
static inline uint32_t arithmetic_xor(uint32_t a, uint32_t b) {
  return alu_xor(a, b);
}
static inline uint32_t arithmetic_nor(uint32_t a, uint32_t b) {
  return alu_nor(a, b);
}
static inline bool arithmetic_set_on_less_than(uint32_t a, uint32_t b) {
  return alu_set_on_less_than(a, b);
}
static inline bool arithmetic_set_on_less_than_unsigned(uint32_t a,
                                                        uint32_t b) {
  return alu_set_on_less_than_unsigned(a, b);
}
static inline uint32_t arithmetic_shift_left_logical(uint32_t value,
                                                     uint32_t amount) {
  return alu_shift_left_logical(value, amount);
}
static inline uint32_t arithmetic_shift_right_logical(uint32_t value,
                                                      uint32_t amount) {
  return alu_shift_right_logical(value, amount);
}
static inline uint32_t arithmetic_shift_right_arithmetic(uint32_t value,
                                                         uint32_t amount) {
  return alu_shift_right_arithmetic(value, amount);
}
static inline alu_pair arithmetic_multiply(uint32_t multiplicand,
                                           uint32_t multiplier) {
  return alu_multiply(multiplicand, multiplier);
}
static inline alu_pair arithmetic_multiply_unsigned(uint32_t multiplicand,
                                                    uint32_t multiplier) {
  return alu_multiply_unsigned(multiplicand, multiplier);
}
static inline alu_pair arithmetic_divide(uint32_t dividend, uint32_t divisor) {
  return alu_divide(dividend, divisor);
}
static inline alu_pair arithmetic_divide_unsigned(uint32_t dividend,
                                                  uint32_t divisor) {
  return alu_divide_unsigned(dividend, divisor);
}

#else

/* a + b + carry_in on the host.  The sum wraps as unsigned, and it carried
   out of bit 31 when a step's result is smaller than what it added to.
   ckd_add reports signed overflow for each step; a + b + carry_in overflows
   when exactly one step does (a + b can wrap to INT32_MAX and the carry
   bring it back to INT32_MIN, which is in range). */
static inline alu_sum arithmetic_add_with_carry(uint32_t a,
                                                uint32_t b,
                                                bool carry_in) {
  const uint32_t partial = a + b;
  const uint32_t value = partial + (uint32_t)carry_in;
  int32_t signed_partial;
  const bool first_overflows = ckd_add(&signed_partial, (int32_t)a, (int32_t)b);
  int32_t signed_value;
  const bool second_overflows =
      ckd_add(&signed_value, signed_partial, (int32_t)carry_in);
  return (alu_sum){.value = value,
                   .carry_out = partial < a || value < partial,
                   .overflow = first_overflows != second_overflows};
}
/* a - b - (carry_in ? 0 : 1) on the host: a carry out of 1 means no borrow,
   as in the gate-level subtractor.  ckd_sub reports signed overflow for each
   step, as ckd_add does above. */
static inline alu_sum arithmetic_subtract_with_carry(uint32_t a,
                                                     uint32_t b,
                                                     bool carry_in) {
  const uint32_t borrow_in = carry_in ? 0u : 1u;
  const uint32_t value = a - b - borrow_in;
  int32_t signed_partial;
  const bool first_overflows = ckd_sub(&signed_partial, (int32_t)a, (int32_t)b);
  int32_t signed_value;
  const bool second_overflows =
      ckd_sub(&signed_value, signed_partial, (int32_t)borrow_in);
  return (alu_sum){.value = value,
                   .carry_out = (uint64_t)a >= (uint64_t)b + borrow_in,
                   .overflow = first_overflows != second_overflows};
}
static inline uint32_t arithmetic_and(uint32_t a, uint32_t b) { return a & b; }
static inline uint32_t arithmetic_or(uint32_t a, uint32_t b) { return a | b; }
static inline uint32_t arithmetic_xor(uint32_t a, uint32_t b) { return a ^ b; }
static inline uint32_t arithmetic_nor(uint32_t a, uint32_t b) {
  return ~(a | b);
}
static inline bool arithmetic_set_on_less_than(uint32_t a, uint32_t b) {
  return (int32_t)a < (int32_t)b;
}
static inline bool arithmetic_set_on_less_than_unsigned(uint32_t a,
                                                        uint32_t b) {
  return a < b;
}
static inline uint32_t arithmetic_shift_left_logical(uint32_t value,
                                                     uint32_t amount) {
  return value << (amount & 0x1f);
}
static inline uint32_t arithmetic_shift_right_logical(uint32_t value,
                                                      uint32_t amount) {
  return value >> (amount & 0x1f);
}
static inline uint32_t arithmetic_shift_right_arithmetic(uint32_t value,
                                                         uint32_t amount) {
  return (uint32_t)((int32_t)value >> (amount & 0x1f));
}
/* Upstream SPIM's unsigned multiply, in 16-bit halves so no partial product
   overflows 32 bits:

      A B
    x C D
    ------
    AD || BD
 AC || CB || 0

   where A and B are the high and low halves of the multiplicand, C and D of
   the multiplier, and X || Y is (X << 16) + Y. */
static inline alu_pair arithmetic_multiply_unsigned(uint32_t multiplicand,
                                                    uint32_t multiplier) {
  const uint32_t a = (multiplicand >> 16) & 0xffff;
  const uint32_t b = multiplicand & 0xffff;
  const uint32_t c = (multiplier >> 16) & 0xffff;
  const uint32_t d = multiplier & 0xffff;

  const uint32_t bd = b * d;
  const uint32_t ad = a * d;
  const uint32_t cb = c * b;
  const uint32_t ac = a * c;

  const uint32_t mid = ad + cb;
  uint32_t carry_mid = 0;
  if (mid < ad || mid < cb) /* the middle sum carried out */
    carry_mid = 1;

  const uint32_t mid2 = mid + ((bd >> 16) & 0xffff);
  if (mid2 < mid || mid2 < ((bd >> 16) & 0xffff)) /* and again */
    carry_mid += 1;

  return (alu_pair){.high = ac + (carry_mid << 16) + ((mid2 >> 16) & 0xffff),
                    .low = (bd & 0xffff) | ((mid2 & 0xffff) << 16)};
}
/* Upstream SPIM's signed multiply: multiply the magnitudes, then negate the
   64-bit product when exactly one operand was negative.  Every negation is
   unsigned, since -INT32_MIN overflows int32_t. */
static inline alu_pair arithmetic_multiply(uint32_t multiplicand,
                                           uint32_t multiplier) {
  bool negative = false;
  if ((int32_t)multiplicand < 0) {
    multiplicand = -multiplicand;
    negative = true;
  }
  if ((int32_t)multiplier < 0) {
    multiplier = -multiplier;
    negative = !negative;
  }
  const alu_pair magnitude =
      arithmetic_multiply_unsigned(multiplicand, multiplier);
  if (!negative) return magnitude;
  const uint32_t low = ~magnitude.low + 1u;
  return (alu_pair){.high = ~magnitude.high + (low == 0 ? 1u : 0u), .low = low};
}
static inline alu_pair arithmetic_divide(uint32_t dividend, uint32_t divisor) {
  return (alu_pair){.high = (uint32_t)((int32_t)dividend % (int32_t)divisor),
                    .low = (uint32_t)((int32_t)dividend / (int32_t)divisor)};
}
static inline alu_pair arithmetic_divide_unsigned(uint32_t dividend,
                                                  uint32_t divisor) {
  return (alu_pair){.high = dividend % divisor, .low = dividend / divisor};
}

#endif

/* add, addi, sub: the software ALU's adder, or on the host the ckd_add and
   ckd_sub checks SPIM's add, addi and sub cases made. */
static inline alu_sum arithmetic_add(uint32_t a, uint32_t b) {
#ifdef SPIM_SOFTWARE_ALU
  return alu_add(a, b);
#else
  int32_t sum;
  const bool overflow = ckd_add(&sum, (int32_t)a, (int32_t)b);
  return (alu_sum){.value = (uint32_t)sum,
                   .carry_out = (uint32_t)sum < a,
                   .overflow = overflow};
#endif
}
static inline alu_sum arithmetic_subtract(uint32_t a, uint32_t b) {
#ifdef SPIM_SOFTWARE_ALU
  return alu_subtract(a, b);
#else
  int32_t difference;
  const bool overflow = ckd_sub(&difference, (int32_t)a, (int32_t)b);
  return (alu_sum){.value = (uint32_t)difference,
                   .carry_out = a >= b,
                   .overflow = overflow};
#endif
}

#endif
