/* PURPOSE: Print a double deterministically, the same way in C and
 *          in spim.
 *
 *          Formatting a double for display is its own deep topic;
 *          the calculator demos sidestep it with this fixed printer,
 *          so the C and the asm print the same digits: an
 *          integral value prints as an integer, otherwise as the
 *          integer part, '.', and exactly FRAC_DIGITS truncated
 *          fractional digits.  The integer part must fit in an int.
 *
 *          The spim equivalent is print_double in print-double.asm,
 *          which a demo loads with `-f ../../print-double.asm`
 *          before its own file.  algorithms/rpn/rpn-3-float and
 *          lang/calc/calc-6-float, the rungs that introduce the
 *          printer, keep a private copy of their own.
 */

#include "io.h"
#include "print-double.h"

/* The fractional digits printed for a non-integral value. */
#define FRAC_DIGITS 6

const char print_double_nan[] = "nan";
const char print_double_inf[] = "inf";

void print_double(double value) {
  int32_t integer_part;
  double fraction;
  int32_t i;
  int32_t digit;
  double doubled;

  if (value != value) {
    print_string(
        print_double_nan); /* NaN is the only value not equal to itself */
    return;
  }
  if (value < 0.0) {
    print_char('-');
    value = -value;
  }
  doubled = value + value;
  if (value != 0.0 && doubled == value) {
    print_string(print_double_inf); /* only 0 and infinity satisfy x + x == x */
    return;
  }
  integer_part = (int32_t)value; /* truncation toward zero; value >= 0 here */
  fraction = value - (double)integer_part;
  print_int(integer_part);
  if (fraction == 0.0) {
    return; /* integral value: no fractional part to show */
  }
  print_char('.');
  for (i = 0; i < FRAC_DIGITS; i++) {
    fraction *= 10.0;
    digit = (int32_t)fraction; /* truncate to the next digit, 0..9 */
    print_char((char)('0' + digit));
    fraction -= (double)digit;
  }
}
