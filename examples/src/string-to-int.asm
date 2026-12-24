#==============================================================
# string-to-int.asm — parse_int, the MIPS side of string-to-int.c.
#
# A shared library file: it has no main.  A demo that turns argv
# strings into numbers loads it before its own file:
#   spimulator -f ../../string-to-int.asm -f gcd.asm 48 18
# and reaches it with `jal parse_int`, as its C calls parse_int.
# spim's symbol table accumulates across -f files, so the jal
# resolves at load time.
#
# Calling-convention contract:
#   $a0      — the string's address
#   $v0      — the parsed int
#   $t0..$t2 — clobbered
#   $ra      — preserved; parse_int is a leaf (no jal inside)
#
# Style reference: tasks/reference/mips-asm-teaching-style.md
# (a shared leaf helper, register-based).
#==============================================================

        .text

# int32_t parse_int(const char* string)
#
#  SYMBOL TABLE (routine: parse_int — leaf helper, register-based)
#
#  C variable | memory addr | register | C type       | bytes | role / notes
#  -----------+-------------+----------+--------------+-------+------------------------------
#  string     | —           | $a0      | const char * |   4   | walked forward one byte per digit
#  value      | —           | $v0      | int32_t      |   4   | accumulator; becomes the return
#  sign       | —           | $t1      | int32_t      |   4   | +1 or -1
#  (*string)  | —           | $t0      | char         |   1   | one byte, then its digit 0..9
#  (ten)      | —           | $t2      | int32_t      |   4   | the constant multiplier 10
        .globl parse_int
parse_int:
        li $t1, 1                    # int32_t sign = 1;
        lb $t0, ($a0)                # -.  if (*string == '-')
        bne $t0, '-', parse_int_digits # -'
        li $t1, -1                   # sign = -1;
        addi $a0, $a0, 1             # string++;

parse_int_digits:
        li $v0, 0                    # value = 0;
parse_int_loop:
        lb $t0, ($a0)                # -.  while (*string >= '0' &&
        blt $t0, '0', parse_int_done #  |         *string <= '9')
        bgt $t0, '9', parse_int_done # -'
        addi $t0, $t0, -48           # -.  value = value * 10 + (*string - '0');
        li $t2, 10                   #  |
        mult $v0, $t2                #  |
        mflo $v0                     #  |
        add $v0, $v0, $t0            # -'
        addi $a0, $a0, 1             # string++;
        j parse_int_loop

parse_int_done:
        mult $v0, $t1                # -.  return sign * value;
        mflo $v0                     #  |
        jr $ra                       # -'
