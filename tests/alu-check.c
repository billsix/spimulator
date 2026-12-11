/* SPIM S20 MIPS simulator.
   The bit-level ALU (src/alu.c) and the arithmetic run.c executes
   (include/alu.h's arithmetic_*, the host's or the ALU's by build) against
   plain C arithmetic, on edge values and a fixed pseudo-random sweep, and
   against named cases whose expected results are written out by hand.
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

/* A named case's result against the value written in the case. */
static void expect_sum(const char* operation,
                       uint32_t a,
                       uint32_t b,
                       alu_sum got,
                       uint32_t value,
                       bool carry_out,
                       bool overflow) {
  check_sum(
      operation,
      a,
      b,
      got,
      (alu_sum){.value = value, .carry_out = carry_out, .overflow = overflow});
}

static void expect_pair(const char* operation,
                        uint32_t a,
                        uint32_t b,
                        alu_pair got,
                        uint32_t high,
                        uint32_t low) {
  check_pair(operation, a, b, got, ((uint64_t)high << 32) | (uint64_t)low);
}

/* Each case once on the bit-level ALU and once on the arithmetic run.c
   executes, with the expected result worked out by hand. */
static void add_case(uint32_t a,
                     uint32_t b,
                     uint32_t value,
                     bool carry_out,
                     bool overflow) {
  expect_sum("alu_add", a, b, alu_add(a, b), value, carry_out, overflow);
  expect_sum("arithmetic_add",
             a,
             b,
             arithmetic_add(a, b),
             value,
             carry_out,
             overflow);
}

static void add_with_carry_case(uint32_t a,
                                uint32_t b,
                                uint32_t value,
                                bool carry_out,
                                bool overflow) {
  expect_sum("alu_add_with_carry",
             a,
             b,
             alu_add_with_carry(a, b, true),
             value,
             carry_out,
             overflow);
  expect_sum("arithmetic_add_with_carry",
             a,
             b,
             arithmetic_add_with_carry(a, b, true),
             value,
             carry_out,
             overflow);
}

/* carry_out 1 means no borrow (a >= b, unsigned). */
static void subtract_case(uint32_t a,
                          uint32_t b,
                          uint32_t value,
                          bool carry_out,
                          bool overflow) {
  expect_sum("alu_subtract",
             a,
             b,
             alu_subtract(a, b),
             value,
             carry_out,
             overflow);
  expect_sum("arithmetic_subtract",
             a,
             b,
             arithmetic_subtract(a, b),
             value,
             carry_out,
             overflow);
}

static void less_than_case(uint32_t a, uint32_t b, bool less) {
  check_word("alu_set_on_less_than", a, b, alu_set_on_less_than(a, b), less);
  check_word("arithmetic_set_on_less_than",
             a,
             b,
             arithmetic_set_on_less_than(a, b),
             less);
}

static void less_than_unsigned_case(uint32_t a, uint32_t b, bool less) {
  check_word("alu_set_on_less_than_unsigned",
             a,
             b,
             alu_set_on_less_than_unsigned(a, b),
             less);
  check_word("arithmetic_set_on_less_than_unsigned",
             a,
             b,
             arithmetic_set_on_less_than_unsigned(a, b),
             less);
}

static void shift_left_case(uint32_t value, uint32_t amount, uint32_t result) {
  check_word("alu_shift_left_logical",
             value,
             amount,
             alu_shift_left_logical(value, amount),
             result);
  check_word("arithmetic_shift_left_logical",
             value,
             amount,
             arithmetic_shift_left_logical(value, amount),
             result);
}

static void shift_right_case(uint32_t value, uint32_t amount, uint32_t result) {
  check_word("alu_shift_right_logical",
             value,
             amount,
             alu_shift_right_logical(value, amount),
             result);
  check_word("arithmetic_shift_right_logical",
             value,
             amount,
             arithmetic_shift_right_logical(value, amount),
             result);
}

static void shift_right_arithmetic_case(uint32_t value,
                                        uint32_t amount,
                                        uint32_t result) {
  check_word("alu_shift_right_arithmetic",
             value,
             amount,
             alu_shift_right_arithmetic(value, amount),
             result);
  check_word("arithmetic_shift_right_arithmetic",
             value,
             amount,
             arithmetic_shift_right_arithmetic(value, amount),
             result);
}

static void multiply_case(uint32_t a, uint32_t b, uint32_t high, uint32_t low) {
  expect_pair("alu_multiply", a, b, alu_multiply(a, b), high, low);
  expect_pair("arithmetic_multiply",
              a,
              b,
              arithmetic_multiply(a, b),
              high,
              low);
}

static void multiply_unsigned_case(uint32_t a,
                                   uint32_t b,
                                   uint32_t high,
                                   uint32_t low) {
  expect_pair("alu_multiply_unsigned",
              a,
              b,
              alu_multiply_unsigned(a, b),
              high,
              low);
  expect_pair("arithmetic_multiply_unsigned",
              a,
              b,
              arithmetic_multiply_unsigned(a, b),
              high,
              low);
}

/* high is the remainder, low the quotient. */
static void divide_case(uint32_t a,
                        uint32_t b,
                        uint32_t remainder,
                        uint32_t quotient) {
  expect_pair("alu_divide", a, b, alu_divide(a, b), remainder, quotient);
  expect_pair("arithmetic_divide",
              a,
              b,
              arithmetic_divide(a, b),
              remainder,
              quotient);
}

static void divide_unsigned_case(uint32_t a,
                                 uint32_t b,
                                 uint32_t remainder,
                                 uint32_t quotient) {
  expect_pair("alu_divide_unsigned",
              a,
              b,
              alu_divide_unsigned(a, b),
              remainder,
              quotient);
  expect_pair("arithmetic_divide_unsigned",
              a,
              b,
              arithmetic_divide_unsigned(a, b),
              remainder,
              quotient);
}

/* The divides MIPS leaves undefined (a zero divisor, and 0x80000000 / -1),
   pinned to what the bit-level ALU returns.  run.c never calls them, and the
   host's C division has no defined result, so the arithmetic_* versions are
   checked only when they are that ALU. */
static void undefined_divide_case(uint32_t a,
                                  uint32_t b,
                                  uint32_t remainder,
                                  uint32_t quotient) {
  expect_pair("alu_divide", a, b, alu_divide(a, b), remainder, quotient);
#ifdef SPIM_SOFTWARE_ALU
  expect_pair("arithmetic_divide",
              a,
              b,
              arithmetic_divide(a, b),
              remainder,
              quotient);
#endif
}

static void undefined_divide_unsigned_case(uint32_t a,
                                           uint32_t b,
                                           uint32_t remainder,
                                           uint32_t quotient) {
  expect_pair("alu_divide_unsigned",
              a,
              b,
              alu_divide_unsigned(a, b),
              remainder,
              quotient);
#ifdef SPIM_SOFTWARE_ALU
  expect_pair("arithmetic_divide_unsigned",
              a,
              b,
              arithmetic_divide_unsigned(a, b),
              remainder,
              quotient);
#endif
}

static void check_named_cases(void) {
  /* add: signed overflow at the top of the range, and its neighbours. */
  add_case(0x7fffffff, 1, 0x80000000, false, true);
  add_case(0x7ffffffe, 1, 0x7fffffff, false, false);
  add_case(0x80000000, 0x80000000, 0, true, true);
  add_case(0xffffffff, 1, 0, true, false); /* -1 + 1: carry, no overflow */
  add_case(0xffffffff, 2, 1, true, false); /* addu wraps the same bits */
  /* With a carry in: 0x7fffffff + 0 + 1 overflows; -1 + INT_MIN + 1 is
     INT_MIN, in range, though -1 + INT_MIN alone overflows. */
  add_with_carry_case(0x7fffffff, 0, 0x80000000, false, true);
  add_with_carry_case(0xffffffff, 0x80000000, 0x80000000, true, false);

  /* sub: overflow at the bottom of the range; carry out 1 = no borrow. */
  subtract_case(0x80000000, 1, 0x7fffffff, true, true);
  subtract_case(0x80000001, 1, 0x80000000, true, false);
  subtract_case(0, 1, 0xffffffff, false, false);
  subtract_case(0x7fffffff, 0xffffffff, 0x80000000, false, true);
  subtract_case(5, 5, 0, true, false);

  /* slt when a - b overflows, and sltu across the sign bit. */
  less_than_case(0x80000000, 1, true);
  less_than_case(1, 0x80000000, false);
  less_than_case(0x7fffffff, 0xffffffff, false);
  less_than_case(0xffffffff, 0, true);
  less_than_unsigned_case(0x7fffffff, 0x80000000, true);
  less_than_unsigned_case(0x80000000, 0x7fffffff, false);
  less_than_unsigned_case(0xffffffff, 0, false);

  /* Shifts by 0 and 31; the amount's low five bits only. */
  shift_left_case(0x12345678, 0, 0x12345678);
  shift_left_case(1, 31, 0x80000000);
  shift_left_case(0xffffffff, 31, 0x80000000);
  shift_left_case(1, 32, 1);
  shift_right_case(0x80000000, 31, 1);
  shift_right_case(0xffffffff, 0, 0xffffffff);
  shift_right_arithmetic_case(0x80000000, 31, 0xffffffff);
  shift_right_arithmetic_case(0x80000000, 1, 0xc0000000);
  shift_right_arithmetic_case(0xfffffff0, 4, 0xffffffff);
  shift_right_arithmetic_case(0x7fffffff, 31, 0);

  /* Full 64-bit products at the extremes. */
  multiply_case(0x80000000, 0xffffffff, 0, 0x80000000); /* INT_MIN * -1 */
  multiply_case(0x80000000, 0x80000000, 0x40000000, 0); /* 2^62 */
  multiply_case(0x7fffffff, 0x7fffffff, 0x3fffffff, 1);
  multiply_case(0x7fffffff, 0x80000000, 0xc0000000, 0x80000000);
  multiply_case(0xffffffff, 0xffffffff, 0, 1); /* -1 * -1 */
  multiply_unsigned_case(0xffffffff, 0xffffffff, 0xfffffffe, 1);
  multiply_unsigned_case(0x80000000, 2, 1, 0);

  /* Division truncates toward zero; the remainder takes the dividend's
     sign. */
  divide_case(7, 2, 1, 3);
  divide_case(0xfffffff9, 2, 0xffffffff, 0xfffffffd); /* -7 / 2 */
  divide_case(7, 0xfffffffe, 1, 0xfffffffd);          /* 7 / -2 */
  divide_case(0xfffffff9, 0xfffffffe, 0xffffffff, 3); /* -7 / -2 */
  divide_case(0x80000000, 1, 0, 0x80000000);
  divide_unsigned_case(0xffffffff, 2, 1, 0x7fffffff);

  /* Undefined on MIPS.  A restoring divider subtracts a zero divisor at
     every step without going negative, so every quotient bit is 1 and the
     remainder is the dividend. */
  undefined_divide_case(0x80000000, 0xffffffff, 0, 0x80000000);
  undefined_divide_unsigned_case(5, 0, 5, 0xffffffff);
  undefined_divide_case(5, 0, 5, 0xffffffff);
  undefined_divide_case(0xfffffffb, 0, 0xfffffffb, 1); /* -5 / 0 */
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
  check_named_cases();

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
