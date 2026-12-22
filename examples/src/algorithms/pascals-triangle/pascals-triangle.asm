# Copyright (c) 2021-2026 William Emerison Six
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.


# C source — see pascals-triangle.c


# Invocations:
#   spimulator -f pascals-triangle.asm        # 10 rows (default)
#   spimulator -f pascals-triangle.asm 6      # 6 rows


#PURPOSE:  Print first N rows of Pascal's triangle.  Default N=10.  Right-to-left
#          in-place row update: each row[j] = old row[j] + old row[j-1].
#
#          STACK-VISIBLE STYLE: the C locals `rows`, the outer counter `n`, and
#          the inner counter `j` live in stack slots; a scratch register holds
#          only a working COPY (element addresses are transient).  The row array
#          is file-scope data, so it stays in .data.  main makes `jal atoi`, so
#          it saves $ra.
#          The C has one function, my_main, which is main here.  A bracket in
#          the comment column (-. | -') joins the instructions of one C
#          statement, its C on the first line.  Both of the C's usage branches
#          print the one usageMsg below.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type   | bytes | role / notes
#  ------------+------------------+----------+----------+-------+------------------------------------------
#  row[]       | row (.data)      | —        | int[35]  | 140   | file-scope row buffer (first cell is 1)
#  usageMsg    | usageMsg (.data) | —        | char[46] |  46   | the usage line, string literal
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  rows        | -12($fp)    | $t1 (copy) | int       |   4   | number of rows (argv[1] or 10)
#  n           | -16($fp)    | $t0 (copy) | int       |   4   | outer loop: current row index
#  j           | -20($fp)    | $t0 (copy) | int       |   4   | inner loop: update + print index
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal atoi
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  No #CANONICAL block: each row line ends with a trailing space, which a
#  comment-based anchor can't carry.  Gated by before/after output equivalence.

        .data
row:    .word 1
        .space 136                   # 34 more .word cells, zero-init (4*34 = 136)
usageMsg:   .asciiz "usage: pascals-triangle [N]   (1 <= N <= 34)\n"

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -24
        sw $ra, 20($sp)              # -> -4($fp)
        sw $fp, 16($sp)              # -> -8($fp)
        addiu $fp, $sp, 24

        li $t0, 10                   # -.  int rows = DEFAULT_ROWS;
        sw $t0, -12($fp)             # -'  (10)

        li $t0, 1                    # -.  if (argc == 2) / else if (argc > 2)
        beq $a0, $t0, run            #  |  argc == 1: keep the default
        li $t0, 2                    #  |
        bne $a0, $t0, usage          # -'  any other argc but 2: usage
        lw $a0, 4($a1)               # -.  rows = parse_int(argv[1]);
        jal atoi                     #  |
        sw $v0, -12($fp)             # -'
        lw $t0, -12($fp)             # -.  if (rows < 1 || rows > MAX_ROWS)
        blez $t0, usage              #  |  rows < 1
        li $t1, 34                   #  |
        bgt $t0, $t1, usage          # -'  rows > 34

run:
        li $t0, 0                    # -.  n = 0
        sw $t0, -16($fp)             # -'

outer:
        lw $t0, -16($fp)             # -.  for (n = 0; n < rows; n++)
        lw $t1, -12($fp)             #  |
        bge $t0, $t1, done           # -'  (leave the loop when n >= rows)

        # right-to-left update: j = n
        lw $t0, -16($fp)             # -.  j = n
        sw $t0, -20($fp)             # -'
inner_update:
        lw $t0, -20($fp)             # -.  for (j = n; j > 0; j--)
        blez $t0, after_update       # -'  (leave the loop when j <= 0)
        sll $t1, $t0, 2              # -.  row[j] += row[j - 1];
        la $t2, row                  #  |
        add $t2, $t2, $t1            #  |  &row[j]
        lw $t3, 0($t2)               #  |  row[j]
        lw $t4, -4($t2)              #  |  row[j - 1], 4 bytes back
        add $t3, $t3, $t4            #  |
        sw $t3, 0($t2)               # -'
        lw $t0, -20($fp)             # -.  j--
        addi $t0, $t0, -1            #  |
        sw $t0, -20($fp)             # -'
        j inner_update

after_update:
        # print this row
        li $t0, 0                    # -.  j = 0
        sw $t0, -20($fp)             # -'
print_loop:
        lw $t0, -20($fp)             # -.  for (j = 0; j <= n; j++)
        lw $t1, -16($fp)             #  |
        bgt $t0, $t1, after_print    # -'  (leave the loop when j > n)
        sll $t1, $t0, 2              # -.  print_int(row[j]);
        la $t2, row                  #  |
        add $t2, $t2, $t1            #  |  &row[j]
        lw $a0, 0($t2)               #  |  row[j]
        li $v0, 1                    #  |
        syscall                      # -'
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, -20($fp)             # -.  j++
        addi $t0, $t0, 1             #  |
        sw $t0, -20($fp)             # -'
        j print_loop

after_print:
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, -16($fp)             # -.  n++
        addi $t0, $t0, 1             #  |
        sw $t0, -16($fp)             # -'
        j outer

done:
        li $v0, 0                    # -.  return 0;  (__start passes it
                                     #  |  through syscall 17)
        lw $ra, -4($fp)              #  |
        lw $fp, -8($fp)              #  |
        addiu $sp, $sp, 24           #  |
        jr $ra                       # -'

usage:
        li $v0, 4                    # -.  print_string("usage: ...");
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  exit2(1)
        syscall                      # -'


# ---------- atoi subroutine (shared leaf helper, register-based) ----
atoi:
        li $v0, 0
        li $t1, 1
        lb $t0, ($a0)
        bne $t0, '-', atoi_loop
        li $t1, -1
        addi $a0, $a0, 1
atoi_loop:
        lb $t0, ($a0)
        blt $t0, '0', atoi_done
        bgt $t0, '9', atoi_done
        addi $t0, $t0, -48
        li $t2, 10
        mult $v0, $t2
        mflo $v0
        add $v0, $v0, $t0
        addi $a0, $a0, 1
        j atoi_loop
atoi_done:
        mult $v0, $t1
        mflo $v0
        jr $ra
