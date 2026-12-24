#==============================================================
# print-double.asm — print_double, the MIPS side of print-double.c.
#
# A shared library file: it has no main.  A calculator demo loads
# it before its own file:
#   spimulator -f ../../print-double.asm -f rpn.asm < rpn.input
# and reaches it with `jal print_double`, as its C calls
# print_double.
#
# Calling-convention contract:
#   $f12     — the value to print (a double)
#   $v0, $a0, $t0..$t2, $f4, $f6, $f12..$f18 — clobbered
#   $ra      — preserved; print_double is a leaf (no jal inside)
#
# Style reference: tasks/reference/mips-asm-teaching-style.md
# (a shared leaf helper, register-based).
#==============================================================

#  SYMBOL TABLE (global)
#
#  C variable  | memory addr                   | register | C type  | bytes | role / notes
#  ------------+-------------------------------+----------+---------+-------+---------------------------------
#  print_double_nan| print_double_nan (.data)      | —        | char[4] |   4   | string literal print_double prints
#  print_double_inf| print_double_inf (.data)      | —        | char[4] |   4   | string literal print_double prints

        .data
print_double_nan: .asciiz "nan"
print_double_inf: .asciiz "inf"

        .text

# void print_double(double value)
#
#  SYMBOL TABLE (routine: print_double — leaf helper, register-based)
#
#  C variable   | memory addr | register  | C type  | bytes | role / notes
#  -------------+-------------+-----------+---------+-------+---------------------------
#  value        | —           | $f12      | double  |   8   | the number to print (arrives in $f12)
#  doubled      | —           | $f16      | double  |   8   | value + value (the inf test)
#  integer_part | —           | $f4, $t0  | int32_t |   4   | trunc(value)
#  fraction     | —           | $f12      | double  |   8   | value - integer_part, reuses value's register
#  i            | —           | $t2       | int32_t |   4   | counts FRAC_DIGITS (6) down to 0
#  digit        | —           | $f4, $t0  | int32_t |   4   | trunc(fraction)
#
#  nan -> "nan"; sign; inf -> "inf"; else the integer part, and if a
#  fraction remains, '.' + 6 truncated fractional digits.  It makes no
#  `jal` and builds no frame; $f14 holds 0.0, $f18 holds 10.0 and $f6 a
#  (double) copy (working registers, not C variables).
        .globl print_double
print_double:
        c.eq.d $f12, $f12            # -.  if (value != value)
        bc1t print_double_not_nan    # -'  (nan is the only value != itself)
        li   $v0, 4                  # -.  print_string(print_double_nan);
        la   $a0, print_double_nan   #  |
        syscall                      # -'
        jr   $ra                     # return;
print_double_not_nan:
        mtc1 $zero, $f14             # -.  if (value < 0.0)
        cvt.d.w $f14, $f14           #  |  zero = 0.0
        c.lt.d $f12, $f14            #  |
        bc1f print_double_nonneg     # -'
        li   $v0, 11                 # -.  print_char('-');
        li   $a0, '-'                #  |
        syscall                      # -'
        neg.d $f12, $f12             # value = -value;
print_double_nonneg:
        add.d $f16, $f12, $f12       # doubled = value + value;
        c.eq.d $f16, $f12            # -.  if (value != 0.0 && doubled == value)
        bc1f print_double_finite     #  |  doubled == value ?
        c.eq.d $f12, $f14            #  |
        bc1t print_double_finite     # -'  0 is finite (prints "0")
        li   $v0, 4                  # -.  print_string(print_double_inf);
        la   $a0, print_double_inf   #  |
        syscall                      # -'
        jr   $ra                     # return;
print_double_finite:
        li   $t1, 10                 # ten = 10.0  (a working constant)
        mtc1 $t1, $f18
        cvt.d.w $f18, $f18
        trunc.w.d $f4, $f12          # -.  integer_part = (int32_t)value;
        mfc1 $t0, $f4                # -'
        move $a0, $t0                # -.  print_int(integer_part);
        li   $v0, 1                  #  |
        syscall                      # -'
        cvt.d.w $f6, $f4             # -.  fraction = value - integer_part;
        sub.d $f12, $f12, $f6        # -'  (as a double; in $f12)
        c.eq.d $f12, $f14            # -.  if (fraction == 0.0) return;
        bc1t print_double_done       # -'
        li   $v0, 11                 # -.  print_char('.');
        li   $a0, '.'                #  |
        syscall                      # -'
        li   $t2, 6                  # i = 0;  ($t2 counts FRAC_DIGITS down)
print_double_frac_loop:
        blez $t2, print_double_done  # for (i = 0; i < FRAC_DIGITS; i++)
        mul.d $f12, $f12, $f18       # fraction *= 10.0;
        trunc.w.d $f4, $f12          # -.  digit = (int32_t)fraction;
        mfc1 $t0, $f4                # -'
        addi $a0, $t0, 48            # -.  print_char((char)('0' + digit));
        li   $v0, 11                 #  |
        syscall                      # -'
        cvt.d.w $f6, $f4             # -.  fraction -= (double)digit;
        sub.d $f12, $f12, $f6        # -'
        addi $t2, $t2, -1            # i++  (one fewer digit to go)
        j    print_double_frac_loop
print_double_done:
        jr   $ra                     # (end of print_double)
