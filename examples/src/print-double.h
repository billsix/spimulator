/* print-double.h — print_double, the deterministic double printer
 * the calculator demos share (print-double.c, print-double.asm).
 *
 * Its own header, not io.h: rpn-3-float and calc-6-float, the
 * rungs that introduce the printer, keep a private static copy,
 * which a declaration in io.h would clash with.
 */

#ifndef PRINT_DOUBLE_H
#define PRINT_DOUBLE_H

/* Print value: "nan", "inf" or "-inf"; an integral value as an
 * integer; otherwise the integer part, '.', and six truncated
 * fractional digits.  The integer part must fit in an int. */
void print_double(double value);

#endif /* PRINT_DOUBLE_H */
