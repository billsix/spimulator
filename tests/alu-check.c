/* SPIM S20 MIPS simulator.
   The bit-level ALU (src/alu.c) and the arithmetic run.c executes
   (include/alu.h's arithmetic_*, the host's or the ALU's by build) against
   plain C arithmetic, on edge values and a fixed pseudo-random sweep.
   Exits 1, printing each mismatch, when any result differs.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include <inttypes.h>
#include <stdio.h>

#include "alu.h"

enum { RANDOM_PAIRS = 20000, MAX_REPORTS = 20 };

static int failures = 0;

static void check(bool same,
                  const char* operation,
                  uint32_t a,
                  uint32_t b,
                  uint64_t got,
                  uint64_t expected) {
  if (same) return;
  failures++;
  if (failures <= MAX_REPORTS)
    fprintf(stderr,
            "alu-check: %s(0x%08" PRIx32 ", 0x%08" PRIx32 ") = 0x%" PRIx64
            ", expected 0x%" PRIx64 "\n",
            operation,
            a,
            b,
            got,
            expected);
}

static void check_word(const char* operation,
                       uint32_t a,
                       uint32_t b,
                       uint32_t got,
                       uint32_t expected) {
  check(got == expected, operation, a, b, got, expected);
}

static uint64_t sum_bits(alu_sum sum) {
  return (uint64_t)sum.value | ((uint64_t)sum.carry_out << 32) |
         ((uint64_t)sum.overflow << 33);
}

static uint64_t pair_bits(alu_pair pair) {
  return ((uint64_t)pair.high << 32) | (uint64_t)pair.low;
}

/* The sum a + b + carry_in, its carry out and signed overflow, from 64-bit C
   arithmetic. */
static alu_sum expected_add(uint32_t a, uint32_t b, bool carry_in) {
  const uint64_t wide = (uint64_t)a + (uint64_t)b + (uint64_t)carry_in;
  const int64_t signed_wide =
      (int64_t)(int32_t)a + (int64_t)(int32_t)b + (int64_t)carry_in;
  return (alu_sum){.value = (uint32_t)wide,
                   .carry_out = (wide >> 32) != 0,
                   .overflow = signed_wide != (int64_t)(int32_t)(uint32_t)wide};
}

static void check_sum(const char* operation,
                      uint32_t a,
                      uint32_t b,
                      alu_sum got,
                      alu_sum expected) {
  check(sum_bits(got) == sum_bits(expected),
        operation,
        a,
        b,
        sum_bits(got),
        sum_bits(expected));
}

static void check_pair(const char* operation,
                       uint32_t a,
                       uint32_t b,
                       alu_pair got,
                       uint64_t expected) {
  check(pair_bits(got) == expected, operation, a, b, pair_bits(got), expected);
}

static void check_operands(uint32_t a, uint32_t b) {
  for (int carry = 0; carry <= 1; carry++) {
    const alu_sum add = expected_add(a, b, carry == 1);
    check_sum("alu_add_with_carry",
              a,
              b,
              alu_add_with_carry(a, b, carry == 1),
              add);
    check_sum("arithmetic_add_with_carry",
              a,
              b,
              arithmetic_add_with_carry(a, b, carry == 1),
              add);
    const alu_sum subtract = expected_add(a, ~b, carry == 1);
    check_sum("alu_subtract_with_carry",
              a,
              b,
              alu_subtract_with_carry(a, b, carry == 1),
              subtract);
    check_sum("arithmetic_subtract_with_carry",
              a,
              b,
              arithmetic_subtract_with_carry(a, b, carry == 1),
              subtract);
  }
  check_word("alu_and", a, b, alu_and(a, b), a & b);
  check_word("alu_or", a, b, alu_or(a, b), a | b);
  check_word("alu_xor", a, b, alu_xor(a, b), a ^ b);
  check_word("alu_nor", a, b, alu_nor(a, b), ~(a | b));
  check_word("arithmetic_nor", a, b, arithmetic_nor(a, b), ~(a | b));

  const uint32_t less = (int32_t)a < (int32_t)b ? 1 : 0;
  check_word("alu_set_on_less_than", a, b, alu_set_on_less_than(a, b), less);
  check_word("arithmetic_set_on_less_than",
             a,
             b,
             arithmetic_set_on_less_than(a, b),
             less);
  const uint32_t less_unsigned = a < b ? 1 : 0;
  check_word("alu_set_on_less_than_unsigned",
             a,
             b,
             alu_set_on_less_than_unsigned(a, b),
             less_unsigned);

  const uint32_t amount = b & 0x1f;
  check_word("alu_shift_left_logical",
             a,
             b,
             alu_shift_left_logical(a, b),
             a << amount);
  check_word("alu_shift_right_logical",
             a,
             b,
             alu_shift_right_logical(a, b),
             a >> amount);
  const uint32_t arithmetic_shift = (uint32_t)((int32_t)a >> amount);
  check_word("alu_shift_right_arithmetic",
             a,
             b,
             alu_shift_right_arithmetic(a, b),
             arithmetic_shift);
  check_word("arithmetic_shift_right_arithmetic",
             a,
             b,
             arithmetic_shift_right_arithmetic(a, b),
             arithmetic_shift);

  const uint64_t product =
      (uint64_t)((int64_t)(int32_t)a * (int64_t)(int32_t)b);
  check_pair("alu_multiply", a, b, alu_multiply(a, b), product);
  check_pair("arithmetic_multiply", a, b, arithmetic_multiply(a, b), product);
  const uint64_t product_unsigned = (uint64_t)a * (uint64_t)b;
  check_pair("alu_multiply_unsigned",
             a,
             b,
             alu_multiply_unsigned(a, b),
             product_unsigned);
  check_pair("arithmetic_multiply_unsigned",
             a,
             b,
             arithmetic_multiply_unsigned(a, b),
             product_unsigned);

  if (b == 0) return;
  const uint64_t quotient_unsigned =
      ((uint64_t)(a % b) << 32) | (uint64_t)(a / b);
  check_pair("alu_divide_unsigned",
             a,
             b,
             alu_divide_unsigned(a, b),
             quotient_unsigned);
  check_pair("arithmetic_divide_unsigned",
             a,
             b,
             arithmetic_divide_unsigned(a, b),
             quotient_unsigned);
  if (a == 0x80000000u && b == 0xffffffffu)
    return; /* the one signed overflow; MIPS leaves HI and LO undefined */
  const uint64_t quotient =
      ((uint64_t)(uint32_t)((int32_t)a % (int32_t)b) << 32) |
      (uint64_t)(uint32_t)((int32_t)a / (int32_t)b);
  check_pair("alu_divide", a, b, alu_divide(a, b), quotient);
  check_pair("arithmetic_divide", a, b, arithmetic_divide(a, b), quotient);
}

/* xorshift32: a fixed sequence, so a failure reproduces. */
static uint32_t next_random(uint32_t* state) {
  uint32_t x = *state;
  x ^= x << 13;
  x ^= x >> 17;
  x ^= x << 5;
  *state = x;
  return x;
}

int main(void) {
  static const uint32_t edges[] = {0,
                                   1,
                                   2,
                                   3,
                                   0x7fff,
                                   0x8000,
                                   0xffff,
                                   0x10000,
                                   0x7ffffffe,
                                   0x7fffffff,
                                   0x80000000,
                                   0x80000001,
                                   0xfffffffe,
                                   0xffffffff,
                                   0x55555555,
                                   0xaaaaaaaa,
                                   31,
                                   32,
                                   33,
                                   0xdeadbeef};
  const size_t edge_count = sizeof edges / sizeof edges[0];
  for (size_t i = 0; i < edge_count; i++)
    for (size_t j = 0; j < edge_count; j++) check_operands(edges[i], edges[j]);

  uint32_t state = 0x2545f491;
  for (int pair = 0; pair < RANDOM_PAIRS; pair++) {
    const uint32_t a = next_random(&state);
    const uint32_t b = next_random(&state);
    check_operands(a, b);
    /* Small divisors and shift amounts are where the interesting cases are. */
    check_operands(a, b & 0xff);
  }

  if (failures != 0) {
    fprintf(stderr, "alu-check: %d mismatches\n", failures);
    return 1;
  }
  printf("alu-check: every operation matches\n");
  return 0;
}
