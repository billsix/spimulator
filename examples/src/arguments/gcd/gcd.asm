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


# C source — see gcd.c
# Invocation:
#   spimulator -f gcd.asm 1071 462


#PURPOSE:  Compute gcd(A, B) by the Euclidean algorithm with A and
#          B from argv[1] and argv[2].  First demo with TWO numeric
#          args, so atoi runs twice in sequence.
#
#          ONE PROCEDURE PER C FUNCTION: the C's gcd is the procedure
#          gcd below, which main calls with `jal`, and the C's my_main
#          is main.  Each has its own SYMBOL TABLE; the usage string
#          has the global one.  A bracket in the comment column
#          (-. | -') joins the instructions of one C statement, its C
#          on the first line.
#
#NOTES:    Spim's `div` pseudo-instruction stores quotient in `lo`
#          and remainder in `hi`.  Euclidean GCD only needs the
#          remainder, so we read `hi` with `mfhi` and ignore `lo`.
#
#          STACK-VISIBLE STYLE: every C local and parameter lives in a
#          stack slot of its procedure's frame; a scratch register
#          holds a copy only while an instruction needs it.  main
#          makes `jal`s (atoi, gcd), so it saves $ra and keeps argv on
#          the stack to reach argv[2] after the first call; gcd makes
#          none, so it saves only $fp.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
# ------------------------------------------------------------------
#  SYMBOL TABLE (global)
#
#  C variable | memory addr      | register | C type   | bytes | role / notes
#  -----------+------------------+----------+----------+-------+--------------------------------
#  usageMsg   | usageMsg (.data) | —        | char[16] |  16   | "usage: gcd A B\n", string literal
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register    | C type    | bytes | role / notes
#  ------------+-------------+-------------+-----------+-------+--------------------------
#  argc        | —           | $a0         | int       |   4   | entry only; tested, then dead
#  argv        | -12($fp)    | $a1 (copy)  | char **   |   4   | saved to fetch argv[2] post-jal
#  a           | -16($fp)    | $t0 (copy)  | int       |   4   | gcd's first operand
#  b           | -20($fp)    | $t1 (copy)  | int       |   4   | gcd's second operand
#  (saved $ra) | -4($fp)     | —           | code addr |   4   | return into the runtime
#  (saved $fp) | -8($fp)     | —           | frame ptr |   4   | caller's frame pointer
#
# ------------------------------------------------------------------
#  SNAPSHOT (input: gcd 1071 462, at gcd_loop iteration 2,
#            inside gcd; a and b loaded, about to compute a % b)
#
#        gcd's stack frame                 scratch
#   +----------------------------+        +------------------------+
#   | -4($fp)  saved $fp         |        | $t0 = 462 (copy of a)
#   | -8($fp)  a     = 462       | <----- | $t0
#   | -12($fp) b     = 147       | <----- | $t1 = 147 (copy of b)
#   | -16($fp) t     = 147       |        +------------------------+
#   +----------------------------+          (t still holds the last
#                                            remainder, 1071 % 462)
#         $sp = $fp - 16
#
#   `div $t0,$t1; mfhi $t2` sets t = 462 % 147 = 21; then a <- b (147)
#   and b <- t (21) are stored.  Iterations run (1071,462) -> (462,147)
#   -> (147,21) -> (21,0); at b = 0 gcd returns a = 21 in $v0, and
#   main prints it.
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  args: 1071 462
#  stdout:
#  | 21

        .data
usageMsg:   .asciiz "usage: gcd A B\n"

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        # ---- prologue: build main's 20-byte stack frame ------------
        addiu $sp, $sp, -20          # allocate the frame
        sw $ra, 16($sp)              # save $ra          -> -4($fp)
        sw $fp, 12($sp)              # save caller's $fp -> -8($fp)
        addiu $fp, $sp, 20           # $fp = top of our frame

        # if (argc != 3) usage;   (argc arrives in $a0)
        li $t0, 3                    # -.  if (argc != 3)
        bne $a0, $t0, usage          # -'

        # argv (in $a1) is needed after the first jal to reach
        # argv[2], so give it a stack home before atoi runs.
        sw $a1, -12($fp)             # argv

        # a = atoi(argv[1]);
        lw $a0, 4($a1)               # -.  a = parse_int(argv[1]);
        jal atoi                     #  |  $v0 = A  ($ra safe in its slot)
        sw $v0, -16($fp)             # -'

        # b = atoi(argv[2]);
        lw $t0, -12($fp)             # -.  b = parse_int(argv[2]);
        lw $a0, 8($t0)               #  |  argv[2]
        jal atoi                     #  |
        sw $v0, -20($fp)             # -'

        # print_int(gcd(a, b));
        lw $a0, -16($fp)             # -.  print_int(gcd(a, b));
        lw $a1, -20($fp)             #  |
        jal gcd                      #  |  $v0 = gcd(a, b)
        move $a0, $v0                #  |
        li $v0, 1                    #  |  1 = print_int (signed decimal)
        syscall                      # -'

        # print_char('\n');
        li $v0, 11                   # -.  print_char('\n');
        li $a0, '\n'                 #  |
        syscall                      # -'

        # ---- epilogue: tear down the frame, return to the runtime --
        li $v0, 0                    # -.  return 0;
        lw $ra, -4($fp)              #  |  restore $ra
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 20           #  |  pop the frame
        jr $ra                       # -'

usage:
        li $v0, 4                    # -.  print_string("usage: gcd A B\n");
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  exit2(1)
        syscall                      # -'


# static int gcd(int a, int b)
#
#  SYMBOL TABLE (routine: gcd)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+--------------------------
#  a           | -8($fp)     | $a0, $t0   | int       |   4   | first operand (arrives in $a0); the result
#  b           | -12($fp)    | $a1, $t1   | int       |   4   | second operand (arrives in $a1)
#  t           | -16($fp)    | $t2 (copy) | int       |   4   | a % b, the next b
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  gcd makes no `jal`, so it keeps its return address in $ra and saves
#  only $fp.
gcd:
        # prologue: gcd's 16-byte frame
        addiu $sp, $sp, -16
        sw $fp, 12($sp)              # -> -4($fp)
        addiu $fp, $sp, 16
        sw $a0, -8($fp)              # a (arrives in $a0)
        sw $a1, -12($fp)             # b (arrives in $a1)

gcd_loop:
        lw $t1, -12($fp)             # -.  while (b != 0)
        beq $t1, $0, gcd_done        # -'  (leave the loop when b == 0)
        lw $t0, -8($fp)              # -.  t = a % b;
        lw $t1, -12($fp)             #  |
        div $t0, $t1                 #  |  hi = a % b, lo = a / b
        mfhi $t2                     #  |
        sw $t2, -16($fp)             # -'
        lw $t1, -12($fp)             # -.  a = b;
        sw $t1, -8($fp)              # -'
        lw $t2, -16($fp)             # -.  b = t;
        sw $t2, -12($fp)             # -'
        j gcd_loop

gcd_done:
        lw $v0, -8($fp)              # -.  return a;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr $ra                       # -'


# ---------- atoi subroutine -----------------------------------------
# Shared leaf helper (string -> signed int), kept register-based: arg
# in $a0, return in $v0, calls nothing, so it needs no frame.
#
#  SYMBOL TABLE (routine: atoi — leaf helper, register-based)
#
#  C variable | memory addr | register | C type | bytes | role / notes
#  -----------+-------------+----------+--------+-------+------------------------------
#  (arg) str  | —           | $a0      | char * |   4   | address of the string, walked
#  value      | —           | $v0      | int    |   4   | accumulator; becomes the return
#  sign       | —           | $t1      | int    |   4   | +1 or -1
#  digit      | —           | $t0      | int    |   4   | one byte decoded to 0..9
#  ten        | —           | $t2      | int    |   4   | constant multiplier
#
# Input:  $a0 = address of null-terminated decimal string
# Output: $v0 = parsed signed int
# Trashes: $t0..$t2
atoi:
        li $v0, 0                    # value = 0
        li $t1, 1                    # sign = +1

        lb $t0, ($a0)
        bne $t0, '-', atoi_loop
        li $t1, -1
        addi $a0, $a0, 1

atoi_loop:
        lb $t0, ($a0)
        blt $t0, '0', atoi_done
        bgt $t0, '9', atoi_done
        addi $t0, $t0, -48           # digit value
        li $t2, 10
        mult $v0, $t2
        mflo $v0
        add $v0, $v0, $t0
        addi $a0, $a0, 1
        j atoi_loop

atoi_done:
        mult $v0, $t1                # apply sign
        mflo $v0
        jr $ra
