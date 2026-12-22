#==============================================================
# print-uint.asm — print_uint, the MIPS side of print-uint.c.
#
# A shared library file: it has no main.  A demo that prints an
# unsigned int loads it before its own file:
#   spimulator -f ../../print-uint.asm -f cksum-1-stdin.asm < cksum-1-stdin.input
# and reaches it with `jal print_uint`, as its C calls print_uint.
# (spim's print_int, syscall 1, prints a signed int, so a value
# of 2^31 or more would come out negative.)
#
# Calling-convention contract:
#   $a0      — the value to print
#   $v0, $a0, $t0..$t3 — clobbered
#   $ra      — preserved; print_uint is a leaf (no jal inside)
#
# Style reference: tasks/reference/mips-asm-teaching-style.md
# (a shared leaf helper, register-based).
#==============================================================

#  SYMBOL TABLE (global)
#
#  C variable | memory addr               | register | C type   | bytes | role / notes
#  -----------+---------------------------+----------+----------+-------+----------------------------------
#  buf[]      | print_uint_buf (.data)    | —        | char[17] |  17   | the C's local buf, plus the NUL syscall 4 needs

        .data
print_uint_buf: .space 17            # 16 digit bytes, then a NUL at [16]

        .text

# void print_uint(unsigned int value)
#
#  SYMBOL TABLE (routine: print_uint — leaf helper, register-based)
#
#  C variable | memory addr | register | C type       | bytes | role / notes
#  -----------+-------------+----------+--------------+-------+-------------------------------------
#  value      | —           | $a0      | unsigned int |   4   | divided down by 10 until it is 0
#  pos        | —           | $t2      | char *       |   4   | &buf[pos], the write cursor (right to left)
#  (digit)    | —           | $t0      | int          |   4   | value % 10, then its ASCII byte
#  (ten)      | —           | $t3      | int          |   4   | the constant divisor 10
        .globl print_uint
print_uint:
        la $t2, print_uint_buf       # -.  int pos = (int)sizeof(buf);
        addi $t2, $t2, 16            #  |  (pos as an address: &buf[16])
        sb $zero, ($t2)              # -'  (the NUL syscall 4 stops at)
        li $t3, 10                   # (ten, for the divu)
print_uint_loop:
        addi $t2, $t2, -1            # pos--;
        divu $a0, $t3                # -.  buf[pos] = (char)('0' +
        mfhi $t0                     #  |        (value % 10u));
        addi $t0, $t0, 48            #  |
        sb $t0, ($t2)                # -'
        mflo $a0                     # value /= 10u;  (the quotient of the divu)
        bnez $a0, print_uint_loop    # while (value != 0);

        move $a0, $t2                # -.  os_write(STDOUT, &buf[pos], ...);
        li $v0, 4                    #  |  (print_string: up to the NUL)
        syscall                      # -'
        jr $ra                       # return;
