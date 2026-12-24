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


# C source — see rpn-2-ops.c

# Invocation (whitespace-separated tokens on stdin; prints the top at EOF):
#   printf '3 4 + 2 * 1 3 / -\n' | spimulator -f rpn-2-ops.asm   ->  14

# PURPOSE:  Rung 2 of the RPN ladder — the four operators '+','-','*','/'.  An
#           operator pops the top two integers off the $sp stack, applies the op,
#           and pushes the result.  No precedence (RPN); integer '/' truncates
#           (1 3 / -> 0); no error path (well-formed input assumed).
#
#           ONE PROCEDURE PER C FUNCTION: the C's is_operator is the procedure
#           is_operator below, which main calls with `jal`; the C's my_main is
#           main.  Each has its own SYMBOL TABLE.  A bracket in the comment
#           column (-. | -') joins the instructions of one C statement, its C
#           on the first line.
#
#           REGISTER-BASED ON PURPOSE: the whole RPN ladder is exempt from the
#           stack-visible style, because $sp is the operand stack.  main keeps
#           its C locals in registers ($ra parked in $s0, so its jal is safe),
#           and is_operator is a register leaf that never touches $sp.
#           Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (routine: main)
#
#  C variable          | memory addr | register  | C type    | bytes | role / notes
#  --------------------+-------------+-----------+-----------+-------+---------------------------
#  argc                | —           | $a0       | int       |   4   | unused ((void)argc)
#  argv                | —           | $a1       | char **   |   4   | unused ((void)argv)
#  stack[]             | —           | $sp       | int32_t[] | 4 each| the $sp stack itself; top at 0($sp)
#  depth               | —           | $s2       | int32_t   |   4   | evaluation-stack depth
#  c                   | —           | $s3       | int32_t   |   4   | lookahead from read_char (-1 at EOF)
#  value               | —           | $t2       | int32_t   |   4   | the integer being parsed
#  right               | —           | $t5       | int32_t   |   4   | popped first (top of stack)
#  left                | —           | $t4       | int32_t   |   4   | popped second
#  result              | —           | $t4       | int32_t   |   4   | left op right, overwrites left
#  is_space..is_return | —           | $t1..$t4  | int32_t   |   4   | one seq each (transient steps)
#  space_or_newline    | —           | $t5       | int32_t   |   4   | transient step
#  tab_or_return       | —           | $t6       | int32_t   |   4   | transient step
#  is_whitespace       | —           | $t7       | int32_t   |   4   | tested by bnez
#  (saved $ra)         | —           | $s0       | code addr |   4   | return into the runtime
#  (stack base)        | —           | $s1       | int32_t * |   4   | original $sp, restored at return

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        move $s0, $ra                # save return address
        move $s1, $sp                # save original $sp (operand stack base)
        li   $s2, 0                  # depth = 0
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        move $s3, $v0                # -'

read_loop:
        li   $t0, -1                 # -.  while (c != -1)
        beq  $s3, $t0, at_eof        # -'  (leave the loop at EOF)
        seq  $t1, $s3, ' '           # is_space = c == ' ';
        seq  $t2, $s3, 10            # is_newline = c == '\n';
        seq  $t3, $s3, 9             # is_tab = c == '\t';
        seq  $t4, $s3, 13            # is_return = c == '\r';
        or   $t5, $t1, $t2           # space_or_newline = is_space || is_newline
        or   $t6, $t3, $t4           # tab_or_return = is_tab || is_return;
        # is_whitespace = space_or_newline || tab_or_return;
        or   $t7, $t5, $t6
        bnez $t7, skip_ws            # if (is_whitespace) ...
        li   $t0, '0'                # -.  if (c >= '0' && c <= '9')
        blt  $s3, $t0, check_op      #  |
        li   $t0, '9'                #  |
        bgt  $s3, $t0, check_op      #  |
        j    parse_number            # -'  digit -> parse a number
check_op:
        move $a0, $s3                # -.  if (is_operator(c))
        jal  is_operator             #  |
        bnez $v0, do_op              # -'
        j    skip_other              # well-formed input assumed

skip_ws:
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        move $s3, $v0                # -'
        j    read_loop               # continue;
skip_other:
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        move $s3, $v0                # -'
        j    read_loop

# ---- parse an integer into $t2, then push it ----
parse_number:
        li   $t2, 0                  # value = 0
        li   $t3, 10                 # (the constant 10, for the multiply)
pn_loop:
        li   $t0, '0'                # -.  while (c >= '0' && c <= '9')
        blt  $s3, $t0, pn_push       #  |
        li   $t0, '9'                #  |
        bgt  $s3, $t0, pn_push       # -'
        addi $t0, $s3, -48           # -.  value = value * 10 + (c - '0');
        mul  $t2, $t2, $t3           #  |  value * 10
        add  $t2, $t2, $t0           # -'
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        move $s3, $v0                # -'
        j    pn_loop
pn_push:
        addi $sp, $sp, -4            # -.  stack[depth] = value;
        sw   $t2, 0($sp)             # -'  push the integer (4 bytes)
        addi $s2, $s2, 1             # depth++;
        j    read_loop               # continue;  (c holds the lookahead)

# ---- apply a binary operator: pop two, apply, push one ----
do_op:
        lw   $t5, 0($sp)             # -.  depth--;  right = stack[depth];
        addi $sp, $sp, 4             # -'  pop
        lw   $t4, 0($sp)             # -.  depth--;  left = stack[depth];
        addi $sp, $sp, 4             # -'  pop
        addi $s2, $s2, -2            # (both depth-- at once)
        li   $t0, '+'                # -.  if (c == '+')
        beq  $s3, $t0, op_add        # -'
        li   $t0, '-'                # -.  else if (c == '-')
        beq  $s3, $t0, op_sub        # -'
        li   $t0, '*'                # -.  else if (c == '*')
        beq  $s3, $t0, op_mul        # -'
        div  $t4, $t4, $t5           # else result = left / right;  (truncating)
        j    op_store
op_add:
        add  $t4, $t4, $t5           # result = left + right;
        j    op_store
op_sub:
        sub  $t4, $t4, $t5           # result = left - right;
        j    op_store
op_mul:
        mul  $t4, $t4, $t5           # result = left * right;
op_store:
        addi $sp, $sp, -4            # -.  stack[depth] = result;
        sw   $t4, 0($sp)             # -'  push
        addi $s2, $s2, 1             # depth++;
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        move $s3, $v0                # -'
        j    read_loop               # continue;

# ---- end of input: print the top of stack ----
at_eof:
        lw   $a0, 0($sp)             # -.  print_int(stack[depth - 1]);
        li   $v0, 1                  #  |  top of stack
        syscall                      # -'
        li   $v0, 11                 # -.  print_char('\n');
        li   $a0, 10                 #  |
        syscall                      # -'
        move $sp, $s1                # -.  return 0;
        move $ra, $s0                #  |  restore original $sp and $ra
        li   $v0, 0                  #  |
        jr   $ra                     # -'


# int32_t is_operator(int32_t character)
#
#  SYMBOL TABLE (routine: is_operator — leaf, register-based)
#
#  C variable         | memory addr | register  | C type  | bytes | role / notes
#  -------------------+-------------+-----------+---------+-------+---------------------------
#  character          | —           | $a0       | int32_t |   4   | the character to classify
#  is_plus..is_divide | —           | $t1..$t4  | int32_t |   4   | one seq each (transient steps)
#  plus_or_minus      | —           | $t5       | int32_t |   4   | transient step
#  times_or_divide    | —           | $t6       | int32_t |   4   | transient step
#  result             | —           | $v0       | int32_t |   4   | 1 for + - * /, else 0; returned
#
#  is_operator never touches $sp, which is main's operand stack: it makes
#  no `jal` and has no frame, and returns on the untouched $ra.
is_operator:
        seq  $t1, $a0, '+'           # is_plus = character == '+';
        seq  $t2, $a0, '-'           # is_minus = character == '-';
        seq  $t3, $a0, '*'           # is_times = character == '*';
        seq  $t4, $a0, '/'           # is_divide = character == '/';
        or   $t5, $t1, $t2           # plus_or_minus = is_plus || is_minus;
        or   $t6, $t3, $t4           # times_or_divide = is_times || is_divide;
        # result = plus_or_minus || times_or_divide;
        or   $v0, $t5, $t6
        jr   $ra                     # return result;
