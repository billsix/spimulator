/* SPIM S20 MIPS simulator.
   The integer ALU: a bit-level model built from gates (alu.c), and the
   arithmetic the simulator runs, which is either that model or the host's.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef ALU_H
#define ALU_H

#include <stdint.h> /* for uint32_t */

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

/* The arithmetic run.c executes, in alu.c.  A build with SPIM_SOFTWARE_ALU
   set (meson -Dsoftware_alu=true) runs every integer instruction on the
   bit-level ALU above; the default build uses the host's operators, as SPIM
   did before the ALU existed: ckd_add/ckd_sub for signed overflow, and the
   16-bit-halves multiply.  Each function holds both versions, chosen by an
   #ifdef in its body, and both give the same bits for every input. */
alu_sum arithmetic_add_with_carry(uint32_t a, uint32_t b, bool carry_in);
alu_sum arithmetic_add(uint32_t a, uint32_t b);
alu_sum arithmetic_subtract_with_carry(uint32_t a, uint32_t b, bool carry_in);
alu_sum arithmetic_subtract(uint32_t a, uint32_t b);
uint32_t arithmetic_and(uint32_t a, uint32_t b);
uint32_t arithmetic_or(uint32_t a, uint32_t b);
uint32_t arithmetic_xor(uint32_t a, uint32_t b);
uint32_t arithmetic_nor(uint32_t a, uint32_t b);
bool arithmetic_set_on_less_than(uint32_t a, uint32_t b);
bool arithmetic_set_on_less_than_unsigned(uint32_t a, uint32_t b);
uint32_t arithmetic_shift_left_logical(uint32_t value, uint32_t amount);
uint32_t arithmetic_shift_right_logical(uint32_t value, uint32_t amount);
uint32_t arithmetic_shift_right_arithmetic(uint32_t value, uint32_t amount);
alu_pair arithmetic_multiply(uint32_t multiplicand, uint32_t multiplier);
alu_pair arithmetic_multiply_unsigned(uint32_t multiplicand,
                                      uint32_t multiplier);
alu_pair arithmetic_divide(uint32_t dividend, uint32_t divisor);
alu_pair arithmetic_divide_unsigned(uint32_t dividend, uint32_t divisor);

#endif
