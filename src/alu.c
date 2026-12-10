/* SPIM S20 MIPS simulator.
   A bit-level integer ALU, built from one-bit gates the way Patterson &
   Hennessy build one (Computer Organization and Design, chapter 3 and
   appendix A).
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include "alu.h"

enum { WORD_BITS = 32, SHIFTER_STAGES = 5 };

/* Bit INDEX of WORD, as one wire. */
static bool bit_of(uint32_t word, uint32_t index) {
  return ((word >> index) & 1u) != 0;
}

/* A word holding VALUE at bit INDEX and 0 elsewhere. */
static uint32_t place_bit(bool value, uint32_t index) {
  return (uint32_t)value << index;
}

/* The gates. */
static bool and_gate(bool a, bool b) { return a && b; }
static bool or_gate(bool a, bool b) { return a || b; }
static bool xor_gate(bool a, bool b) { return a != b; }
static bool nor_gate(bool a, bool b) { return !(a || b); }

/* A 2-to-1 multiplexer: SELECT picks WHEN_SET over WHEN_CLEAR. */
static bool multiplexer(bool select, bool when_clear, bool when_set) {
  return or_gate(and_gate(!select, when_clear), and_gate(select, when_set));
}

/* One gate per bit position: the logic half of every ALU slice. */
static uint32_t bitwise(uint32_t a, uint32_t b, bool (*gate)(bool, bool)) {
  uint32_t result = 0;
  for (uint32_t index = 0; index < WORD_BITS; index++)
    result |= place_bit(gate(bit_of(a, index), bit_of(b, index)), index);
  return result;
}

/* The B-invert line: an inverter on every bit. */
static uint32_t invert(uint32_t b) { return bitwise(b, b, nor_gate); }

typedef struct full_adder_output {
  bool sum;
  bool carry_out;
} full_adder_output;

/* The one-bit full adder (P&H figure A.5.2):
   sum = a XOR b XOR carry_in,
   carry_out = (a AND b) OR (a AND carry_in) OR (b AND carry_in). */
static full_adder_output full_adder(bool a, bool b, bool carry_in) {
  return (full_adder_output){
      .sum = xor_gate(xor_gate(a, b), carry_in),
      .carry_out = or_gate(or_gate(and_gate(a, b), and_gate(a, carry_in)),
                           and_gate(b, carry_in))};
}

/* The 32-bit ripple-carry adder: 32 full adders, each one's carry out wired
   to the next one's carry in.  carries[i] is the carry into bit i, so
   carries[32] is the carry out, and overflow is carries[31] XOR carries[32]
   (P&H figure A.5.10). */
alu_sum alu_add_with_carry(uint32_t a, uint32_t b, bool carry_in) {
  bool carries[WORD_BITS + 1] = {[0] = carry_in};
  uint32_t sum = 0;
  for (uint32_t index = 0; index < WORD_BITS; index++) {
    const full_adder_output slice =
        full_adder(bit_of(a, index), bit_of(b, index), carries[index]);
    sum |= place_bit(slice.sum, index);
    carries[index + 1] = slice.carry_out;
  }
  return (alu_sum){
      .value = sum,
      .carry_out = carries[WORD_BITS],
      .overflow = xor_gate(carries[WORD_BITS - 1], carries[WORD_BITS])};
}

alu_sum alu_add(uint32_t a, uint32_t b) {
  return alu_add_with_carry(a, b, false);
}

/* Subtraction is the adder with B inverted: a - b = a + ~b + 1 in two's
   complement. */
alu_sum alu_subtract_with_carry(uint32_t a, uint32_t b, bool carry_in) {
  return alu_add_with_carry(a, invert(b), carry_in);
}

alu_sum alu_subtract(uint32_t a, uint32_t b) {
  return alu_subtract_with_carry(a, b, true);
}

uint32_t alu_and(uint32_t a, uint32_t b) { return bitwise(a, b, and_gate); }

uint32_t alu_or(uint32_t a, uint32_t b) { return bitwise(a, b, or_gate); }

uint32_t alu_xor(uint32_t a, uint32_t b) { return bitwise(a, b, xor_gate); }

uint32_t alu_nor(uint32_t a, uint32_t b) { return bitwise(a, b, nor_gate); }

/* slt subtracts and reads the sign of the difference, corrected by overflow:
   when a - b overflows, the sign bit is the wrong way round (P&H A.5,
   "Tailoring the 32-bit ALU to MIPS"). */
bool alu_set_on_less_than(uint32_t a, uint32_t b) {
  const alu_sum difference = alu_subtract(a, b);
  return xor_gate(bit_of(difference.value, WORD_BITS - 1), difference.overflow);
}

/* sltu: a < b, unsigned, exactly when a - b borrows, which is a carry out of
   0 from a + ~b + 1. */
bool alu_set_on_less_than_unsigned(uint32_t a, uint32_t b) {
  return !alu_subtract(a, b).carry_out;
}

/* The barrel shifter: five stages of 2-to-1 multiplexers.  Stage k shifts by
   2^k when bit k of the amount is set and passes the word through otherwise,
   so any amount 0-31 takes the same five stages.  A bit shifted in from
   outside the word is FILL: 0 for the logical shifts, the sign bit for sra. */
static uint32_t barrel_shift(uint32_t value,
                             uint32_t amount,
                             bool right,
                             bool fill) {
  for (uint32_t stage = 0; stage < SHIFTER_STAGES; stage++) {
    const uint32_t distance = 1u << stage;
    const bool select = bit_of(amount, stage);
    uint32_t shifted = 0;
    for (uint32_t index = 0; index < WORD_BITS; index++) {
      bool incoming = fill;
      if (right && index + distance < WORD_BITS)
        incoming = bit_of(value, index + distance);
      if (!right && index >= distance)
        incoming = bit_of(value, index - distance);
      shifted |=
          place_bit(multiplexer(select, bit_of(value, index), incoming), index);
    }
    value = shifted;
  }
  return value;
}

uint32_t alu_shift_left_logical(uint32_t value, uint32_t amount) {
  return barrel_shift(value, amount, false, false);
}

uint32_t alu_shift_right_logical(uint32_t value, uint32_t amount) {
  return barrel_shift(value, amount, true, false);
}

uint32_t alu_shift_right_arithmetic(uint32_t value, uint32_t amount) {
  return barrel_shift(value, amount, true, bit_of(value, WORD_BITS - 1));
}

/* The refined multiplier (P&H figure 3.5): a 64-bit product register whose
   right half starts as the multiplier.  Each of 32 steps adds the
   multiplicand to the left half when the product's lowest bit is 1, then
   shifts the whole register, with the adder's carry out, right one bit. */
alu_pair alu_multiply_unsigned(uint32_t multiplicand, uint32_t multiplier) {
  uint32_t product_high = 0;
  uint32_t product_low = multiplier;
  for (uint32_t step = 0; step < WORD_BITS; step++) {
    bool carry = false;
    if (bit_of(product_low, 0)) {
      const alu_sum sum = alu_add(product_high, multiplicand);
      product_high = sum.value;
      carry = sum.carry_out;
    }
    product_low =
        (product_low >> 1) | place_bit(bit_of(product_high, 0), WORD_BITS - 1);
    product_high = (product_high >> 1) | place_bit(carry, WORD_BITS - 1);
  }
  return (alu_pair){.high = product_high, .low = product_low};
}

/* Two's-complement negation, -x = ~x + 1, on the adder. */
static uint32_t negate(uint32_t value) { return alu_subtract(0, value).value; }

/* The 64-bit negation of HIGH:LOW: invert both words, add 1 to the low one,
   and carry into the high one. */
static alu_pair negate_pair(alu_pair value) {
  const alu_sum low = alu_add_with_carry(invert(value.low), 0, true);
  const alu_sum high = alu_add_with_carry(invert(value.high), 0, low.carry_out);
  return (alu_pair){.high = high.value, .low = low.value};
}

/* Signed multiply as P&H first describe it: multiply the magnitudes, and
   negate the product when the operands' signs differ. */
alu_pair alu_multiply(uint32_t multiplicand, uint32_t multiplier) {
  const bool multiplicand_negative = bit_of(multiplicand, WORD_BITS - 1);
  const bool multiplier_negative = bit_of(multiplier, WORD_BITS - 1);
  const alu_pair product = alu_multiply_unsigned(
      multiplicand_negative ? negate(multiplicand) : multiplicand,
      multiplier_negative ? negate(multiplier) : multiplier);
  return xor_gate(multiplicand_negative, multiplier_negative)
             ? negate_pair(product)
             : product;
}

/* The restoring divider (P&H figure 3.11, one remainder bit per step): shift
   the next dividend bit into the remainder, subtract the divisor, and keep
   the difference with a quotient bit of 1 when it did not borrow; otherwise
   keep the old remainder (restore) with a quotient bit of 0.  The bit
   shifted out of the remainder's top is its 33rd bit: when it is 1 the
   remainder is at least 2^32, so the divisor always fits. */
alu_pair alu_divide_unsigned(uint32_t dividend, uint32_t divisor) {
  uint32_t remainder = 0;
  uint32_t quotient = dividend;
  for (uint32_t step = 0; step < WORD_BITS; step++) {
    const bool remainder_top = bit_of(remainder, WORD_BITS - 1);
    remainder =
        (remainder << 1) | place_bit(bit_of(quotient, WORD_BITS - 1), 0);
    quotient <<= 1;
    const alu_sum trial = alu_subtract(remainder, divisor);
    if (or_gate(remainder_top, trial.carry_out)) {
      remainder = trial.value;
      quotient |= 1u;
    }
  }
  return (alu_pair){.high = remainder, .low = quotient};
}

/* Signed divide: divide the magnitudes; the quotient is negative when the
   signs differ, and the remainder takes the dividend's sign (P&H 3.4,
   "Signed Division"), which truncates toward zero as C does. */
alu_pair alu_divide(uint32_t dividend, uint32_t divisor) {
  const bool dividend_negative = bit_of(dividend, WORD_BITS - 1);
  const bool divisor_negative = bit_of(divisor, WORD_BITS - 1);
  const alu_pair magnitudes =
      alu_divide_unsigned(dividend_negative ? negate(dividend) : dividend,
                          divisor_negative ? negate(divisor) : divisor);
  return (alu_pair){
      .high = dividend_negative ? negate(magnitudes.high) : magnitudes.high,
      .low = xor_gate(dividend_negative, divisor_negative)
                 ? negate(magnitudes.low)
                 : magnitudes.low};
}
