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


# C source — see fizzbuzz.c
# Invocations:
#   spimulator -f fizzbuzz.asm             # 1..100 (default)
#   spimulator -f fizzbuzz.asm 30          # 1..30


#PURPOSE:  FizzBuzz with upper bound from argv.  Default N=100.  Modulo via
#          `div`+`mfhi`, a multi-way branch cascade (15 check first), mixed
#          string/int output.
#
#          STACK-VISIBLE STYLE: the C locals `n` (upper bound) and `i` (loop
#          counter) live in stack slots; a scratch register holds only a working
#          COPY (and the three remainders are transients in $t2-$t4).  argc/argv are
#          used once at entry, so they stay in $a0/$a1.  main makes `jal atoi`,
#          so it saves $ra.  atoi is a shared leaf helper.
#          The C has one function, my_main, which is main here.  A bracket in
#          the comment column (-. | -') joins the instructions of one C
#          statement, its C on the first line.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr         | register | C type   | bytes | role / notes
#  ------------+---------------------+----------+----------+-------+--------------------------------
#  fizzMsg     | fizzMsg (.data)     | —        | char[5]  |   5   | "Fizz", string literal
#  buzzMsg     | buzzMsg (.data)     | —        | char[5]  |   5   | "Buzz", string literal
#  fizzBuzzMsg | fizzBuzzMsg (.data) | —        | char[9]  |   9   | "FizzBuzz", string literal
#  nlMsg       | nlMsg (.data)       | —        | char[2]  |   2   | "\n", printed for print_char('\n')
#  usageMsg    | usageMsg (.data)    | —        | char[21] |  21   | "usage: fizzbuzz [N]\n", string literal
#
#  SYMBOL TABLE (routine: main)
#
#  C variable   | memory addr | register   | C type    | bytes | role / notes
#  -------------+-------------+------------+-----------+-------+---------------------------
#  argc         | —           | $a0        | int       |   4   | entry only; 1 -> default, 2 -> parse N
#  argv         | —           | $a1        | char **   |   4   | entry only; argv[1] for atoi
#  n            | -12($fp)    | $t1 (copy) | int       |   4   | upper bound (argv[1] or 100)
#  i            | -16($fp)    | $t0 (copy) | int       |   4   | loop counter 1..n
#  remainder_15 | —           | $t2        | int       |   4   | i % 15, tested first
#  remainder_3  | —           | $t3        | int       |   4   | i % 3
#  remainder_5  | —           | $t4        | int       |   4   | i % 5
#  (saved $ra)  | -4($fp)     | —          | code addr |   4   | jal atoi
#  (saved $fp)  | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  args: 15
#  stdout:
#  | 1
#  | 2
#  | Fizz
#  | 4
#  | Buzz
#  | Fizz
#  | 7
#  | 8
#  | Fizz
#  | Buzz
#  | 11
#  | Fizz
#  | 13
#  | 14
#  | FizzBuzz

        .data
fizzMsg:        .asciiz "Fizz"
buzzMsg:        .asciiz "Buzz"
fizzBuzzMsg:    .asciiz "FizzBuzz"
nlMsg:          .asciiz "\n"
usageMsg:       .asciiz "usage: fizzbuzz [N]\n"

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -16
        sw $ra, 12($sp)              # -> -4($fp)
        sw $fp, 8($sp)               # -> -8($fp)
        addiu $fp, $sp, 16

        li $t0, 100                  # -.  int n = 100;
        sw $t0, -12($fp)             # -'  (the default)

        # argc dispatch   (argc arrives in $a0)
        li $t0, 1                    # -.  if (argc == 2) / else if (argc > 2)
        beq $a0, $t0, run            #  |  argc == 1 -> default
        li $t0, 2                    #  |
        bne $a0, $t0, usage          # -'  argc != 2 -> usage
        lw $a0, 4($a1)               # -.  n = parse_int(argv[1]);
        jal atoi                     #  |
        sw $v0, -12($fp)             # -'

run:
        li $t0, 1                    # -.  i = 1
        sw $t0, -16($fp)             # -'

loop:
        lw $t0, -16($fp)             # -.  for (i = 1; i <= n; i++)
        lw $t1, -12($fp)             #  |
        bgt $t0, $t1, done           # -'  (leave the loop when i > n)

        # remainder_15 = i % 15; remainder_3 = i % 3; remainder_5 = i % 5
        lw $t0, -16($fp)             # -.  remainder_15 = i % 15;
        li $t1, 15                   #  |
        div $t0, $t1                 #  |
        mfhi $t2                     # -'
        li $t1, 3                    # -.  remainder_3 = i % 3;
        div $t0, $t1                 #  |
        mfhi $t3                     # -'
        li $t1, 5                    # -.  remainder_5 = i % 5;
        div $t0, $t1                 #  |
        mfhi $t4                     # -'

        # if (remainder_15 == 0)
        bnez $t2, try3               # if (remainder_15 == 0)
        la $a0, fizzBuzzMsg          # -.  print_string("FizzBuzz");
        li $v0, 4                    #  |
        syscall                      # -'
        j newline
try3:
        bnez $t3, try5               # else if (remainder_3 == 0)
        la $a0, fizzMsg              # -.  print_string("Fizz");
        li $v0, 4                    #  |
        syscall                      # -'
        j newline
try5:
        bnez $t4, printNum           # else if (remainder_5 == 0)
        la $a0, buzzMsg              # -.  print_string("Buzz");
        li $v0, 4                    #  |
        syscall                      # -'
        j newline
printNum:
        lw $a0, -16($fp)             # -.  print_int(i);
        li $v0, 1                    #  |
        syscall                      # -'

newline:
        la $a0, nlMsg                # -.  print_char('\n');
        li $v0, 4                    #  |  (as the string "\n")
        syscall                      # -'

        lw $t0, -16($fp)             # -.  i++
        addi $t0, $t0, 1             #  |
        sw $t0, -16($fp)             # -'
        j loop

done:
        li $v0, 0                    # -.  return 0;  (__start passes it
                                     #  |  through syscall 17)
        lw $ra, -4($fp)              #  |
        lw $fp, -8($fp)              #  |
        addiu $sp, $sp, 16           #  |
        jr $ra                       # -'

usage:
        li $v0, 4                    # -.  print_string("usage: fizzbuzz ...");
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
