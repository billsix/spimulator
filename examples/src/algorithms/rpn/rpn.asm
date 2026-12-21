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


# C source — see rpn.c


# Invocations (whitespace-separated RPN tokens on stdin):
#   echo '3 4 + 2 *' | spimulator -f rpn.asm      ->  14
#   echo '1 3 /'     | spimulator -f rpn.asm      ->  0.333333
#   echo '3 4 -'     | spimulator -f rpn.asm      ->  -1


#PURPOSE:  A floating-point reverse-Polish-notation (dc-flavored)
#          calculator.  Reads tokens from stdin: a number is PUSHED,
#          an operator ('+','-','*','/') POPS two values and PUSHES the
#          result.  At EOF the top of stack is printed.  See rpn.c for
#          the portable C reference; both run the SAME algorithm, so the
#          output matches byte-for-byte.
#
#          This is the first example to use the FPU: numbers are doubles,
#          built from the digits with cvt.d.w / mul.d / add.d and divided
#          into place with div.d.  The OPERAND STACK is the real MIPS $sp
#          stack: push = `addi $sp,-8` + `sdc1`, pop = `ldc1` + `addi $sp,8`
#          (each double is 8 bytes).  Reading is byte-at-a-time via syscall
#          12 (read_char, which returns -1 at EOF like getchar()).
#
#          Formatting a double for display is its own deep topic; this
#          demo sidesteps it with a fixed printer (see print_double): an
#          integral value prints as an integer, otherwise as the integer
#          part, '.', and 6 truncated fractional digits.  nan / inf are
#          named.  '-' is always subtract (no negative literals; negative
#          RESULTS print fine).  Underflow -> message + exit 1; divide by
#          zero -> inf/nan, shown (not trapped).
#
#          ONE PROCEDURE PER C FUNCTION: the C's print_double and is_operator
#          are the procedures of the same names below, which main calls with
#          `jal`; the C's my_main is main.  Each has its own SYMBOL TABLE; the
#          .data strings have the global one.  A bracket in the comment
#          column (-. | -') joins the instructions of one C statement, its C
#          on the first line.  A C `return 1;` from my_main is the exit
#          syscall (17) with status 1.
#
#          REGISTER-BASED ON PURPOSE: the whole RPN ladder is exempt from the
#          stack-visible style, because $sp is the operand stack.  main keeps
#          its C locals in registers ($ra parked in $s0, so its jals are
#          safe); print_double and is_operator are register leaves that never
#          touch $sp.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable   | memory addr          | register | C type   | bytes | role / notes
#  -------------+----------------------+----------+----------+-------+---------------------------
#  underflowMsg | underflowMsg (.data) | —        | char[17] |  17   | main's "stack underflow\n"
#  overflowMsg  | overflowMsg (.data)  | —        | char[16] |  16   | main's "stack overflow\n"
#  badMsg       | badMsg (.data)       | —        | char[11] |  11   | main's "bad input\n"
#  emptyMsg     | emptyMsg (.data)     | —        | char[7]  |   7   | main's "empty\n"
#  nanMsg       | nanMsg (.data)       | —        | char[4]  |   4   | print_double's "nan"
#  infMsg       | infMsg (.data)       | —        | char[4]  |   4   | print_double's "inf"
#
#  SYMBOL TABLE (routine: main)
#
#  C variable          | memory addr | register  | C type    | bytes | role / notes
#  --------------------+-------------+-----------+-----------+-------+---------------------------
#  argc                | —           | $a0       | int       |   4   | unused ((void)argc)
#  argv                | —           | $a1       | char **   |   4   | unused ((void)argv)
#  stack[]             | —           | $sp       | double[]  | 8 each| the $sp stack itself; top at 0($sp)
#  depth               | —           | $s2       | int       |   4   | evaluation-stack depth
#  c                   | —           | $s3       | int       |   4   | lookahead from read_char (-1 at EOF)
#  mantissa            | —           | $f0       | double    |   8   | the digits read so far
#  fractional_digits   | —           | $t2       | int       |   4   | digits after the '.'
#  value               | —           | $f0       | double    |   8   | mantissa scaled in place
#  i                   | —           | $t2       | int       |   4   | counts fractional_digits down
#  right               | —           | $f2       | double    |   8   | popped first (top of stack)
#  left                | —           | $f0       | double    |   8   | popped second
#  result              | —           | $f0       | double    |   8   | left op right, overwrites left
#  (ten)               | —           | $f4       | double    |   8   | the constant 10.0
#  (digit)             | —           | $f2       | double    |   8   | (double)(c - '0'), transient
#  is_space..is_return | —           | $t1..$t4  | int       |   4   | one seq each (transient steps)
#  space_or_newline    | —           | $t5       | int       |   4   | transient step
#  tab_or_return       | —           | $t6       | int       |   4   | transient step
#  is_whitespace       | —           | $t7       | int       |   4   | tested by bnez
#  (saved $ra)         | —           | $s0       | code addr |   4   | return into the runtime
#  (stack base)        | —           | $s1       | int *     |   4   | original $sp, restored at return

        .data
underflowMsg:   .asciiz "stack underflow\n"
overflowMsg:    .asciiz "stack overflow\n"
badMsg:         .asciiz "bad input\n"
emptyMsg:       .asciiz "empty\n"
nanMsg:         .asciiz "nan"
infMsg:         .asciiz "inf"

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
        li   $v0, 4                  # -.  print_string("bad input\n");
        la   $a0, badMsg             #  |
        syscall                      # -'
        li   $a0, 1                  # -.  return 1;
        li   $v0, 17                 #  |  exit(1)
        syscall                      # -'

skip_ws:
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        move $s3, $v0                # -'
        j    read_loop               # continue;

# ---- parse a number into $f0, then push it ----
parse_number:
        mtc1 $zero, $f0              # -.  mantissa = 0.0;
        cvt.d.w $f0, $f0             # -'
        li   $t1, 10
        mtc1 $t1, $f4
        cvt.d.w $f4, $f4             # ten = 10.0
        li   $t2, 0                  # fractional_digits = 0;
pn_int:
        li   $t0, '0'                # -.  while (c >= '0' && c <= '9')
        blt  $s3, $t0, pn_after_int  #  |
        li   $t0, '9'                #  |
        bgt  $s3, $t0, pn_after_int  # -'
        addi $t0, $s3, -48           # -.  mantissa = mantissa * 10.0
        mtc1 $t0, $f2                #  |    + (double)(c - '0');
        cvt.d.w $f2, $f2             #  |  digit as a double
        mul.d $f0, $f0, $f4          #  |  mantissa * 10
        add.d $f0, $f0, $f2          # -'  + digit
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        move $s3, $v0                # -'
        j    pn_int
pn_after_int:
        li   $t0, '.'                # -.  if (c == '.')
        bne  $s3, $t0, pn_scale      # -'
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |  consume '.'
        move $s3, $v0                # -'
pn_frac:
        li   $t0, '0'                # -.  while (c >= '0' && c <= '9')
        blt  $s3, $t0, pn_scale      #  |
        li   $t0, '9'                #  |
        bgt  $s3, $t0, pn_scale      # -'
        addi $t0, $s3, -48           # -.  mantissa = mantissa * 10.0
        mtc1 $t0, $f2                #  |    + (double)(c - '0');
        cvt.d.w $f2, $f2             #  |  digit as a double
        mul.d $f0, $f0, $f4          #  |  mantissa * 10
        add.d $f0, $f0, $f2          # -'  + digit
        addi $t2, $t2, 1             # fractional_digits++;
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        move $s3, $v0                # -'
        j    pn_frac
pn_scale:                            # value = mantissa;  (both live in $f0)
        blez $t2, pn_push            # for (i = 0; i < fractional_digits; i++)
        div.d $f0, $f0, $f4          # value = value / 10.0;
        addi $t2, $t2, -1            # i++  (counts fractional_digits down)
        j    pn_scale
pn_push:
        li   $t0, 64                 # -.  if (depth >= STACK_MAX)
        blt  $s2, $t0, pn_do_push    # -'  STACK_MAX is 64
        li   $v0, 4                  # -.  print_string("stack overflow\n");
        la   $a0, overflowMsg        #  |
        syscall                      # -'
        li   $a0, 1                  # -.  return 1;
        li   $v0, 17                 #  |  exit(1)
        syscall                      # -'
pn_do_push:
        addi $sp, $sp, -8            # -.  stack[depth++] = value;
        sdc1 $f0, 0($sp)             #  |  push the double (8 bytes)
        addi $s2, $s2, 1             # -'  depth++
        j    read_loop               # continue;  (c holds the lookahead)

# ---- apply a binary operator: pop two, apply, push one ----
do_op:
        li   $t0, 2                  # -.  if (depth < 2)
        blt  $s2, $t0, underflow     # -'  need two operands
        ldc1 $f2, 0($sp)             # -.  right = stack[--depth];
        addi $sp, $sp, 8             # -'  pop
        ldc1 $f0, 0($sp)             # -.  left = stack[--depth];
        addi $sp, $sp, 8             # -'  pop
        addi $s2, $s2, -2            # (both --depth at once)
        li   $t0, '+'                # -.  if (c == '+')
        beq  $s3, $t0, op_add        # -'
        li   $t0, '-'                # -.  else if (c == '-')
        beq  $s3, $t0, op_sub        # -'
        li   $t0, '*'                # -.  else if (c == '*')
        beq  $s3, $t0, op_mul        # -'
        div.d $f0, $f0, $f2          # else result = left / right;  (inf/nan)
        j    op_store
op_add:
        add.d $f0, $f0, $f2          # result = left + right;
        j    op_store
op_sub:
        sub.d $f0, $f0, $f2          # result = left - right;
        j    op_store
op_mul:
        mul.d $f0, $f0, $f2          # result = left * right;
op_store:
        addi $sp, $sp, -8            # -.  stack[depth++] = result;
        sdc1 $f0, 0($sp)             #  |  push
        addi $s2, $s2, 1             # -'  depth++
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        move $s3, $v0                # -'
        j    read_loop               # continue;

underflow:
        li   $v0, 4                  # -.  print_string("stack underflow\n");
        la   $a0, underflowMsg       #  |
        syscall                      # -'
        li   $a0, 1                  # -.  return 1;
        li   $v0, 17                 #  |  exit(1)
        syscall                      # -'

# ---- end of input: print the top of stack ----
at_eof:
        li   $t0, 1                  # -.  if (depth < 1)
        blt  $s2, $t0, empty         # -'  need at least one value
        ldc1 $f12, 0($sp)            # -.  print_double(stack[depth - 1]);
        addi $sp, $sp, 8             #  |  pop the top into the argument
        addi $s2, $s2, -1            #  |
        jal  print_double            # -'
        li   $v0, 11                 # -.  print_char('\n');
        li   $a0, 10                 #  |
        syscall                      # -'
        move $sp, $s1                # -.  return 0;
        move $ra, $s0                #  |  restore original $sp and $ra
        li   $v0, 0                  #  |
        jr   $ra                     # -'

empty:
        li   $v0, 4                  # -.  print_string("empty\n");
        la   $a0, emptyMsg           #  |
        syscall                      # -'
        li   $a0, 1                  # -.  return 1;
        li   $v0, 17                 #  |  exit(1)
        syscall                      # -'


# static void print_double(double value)
#
#  SYMBOL TABLE (routine: print_double — leaf, register-based)
#
#  C variable   | memory addr | register  | C type | bytes | role / notes
#  -------------+-------------+-----------+--------+-------+---------------------------
#  value        | —           | $f12      | double |   8   | the argument; negated in place
#  doubled      | —           | $f16      | double |   8   | value + value (the inf test)
#  integer_part | —           | $f4, $t0  | int    |   4   | trunc(value), moved out to print
#  fraction     | —           | $f12      | double |   8   | reuses value's register
#  i            | —           | $t2       | int    |   4   | counts FRAC_DIGITS (6) down
#  digit        | —           | $f4, $t0  | int    |   4   | trunc(fraction), 0..9
#  (zero)       | —           | $f14      | double |   8   | the constant 0.0
#  (ten)        | —           | $f18      | double |   8   | the constant 10.0
#  (as double)  | —           | $f6       | double |   8   | (double)integer_part, (double)digit
#
#  print_double never touches $sp, which is main's operand stack: it makes
#  only syscalls, has no frame, and returns on the untouched $ra.  The fixed
#  format: nan -> "nan";  sign;  inf -> "inf";  else the integer part, and if
#  there is a fraction, '.' + 6 truncated fractional digits.
print_double:
        c.eq.d $f12, $f12            # -.  if (value != value)
        bc1t pd_not_nan              # -'  nan is the only value != itself
        li   $v0, 4                  # -.  print_string("nan");
        la   $a0, nanMsg             #  |
        syscall                      # -'
        jr   $ra                     # return;
pd_not_nan:
        mtc1 $zero, $f14             # -.  if (value < 0.0)
        cvt.d.w $f14, $f14           #  |  zero = 0.0
        c.lt.d $f12, $f14            #  |
        bc1f pd_nonneg               # -'
        li   $v0, 11                 # -.  print_char('-');
        li   $a0, '-'                #  |
        syscall                      # -'
        neg.d $f12, $f12             # value = -value;
pd_nonneg:
        add.d $f16, $f12, $f12       # doubled = value + value;
        c.eq.d $f16, $f12            # -.  if (value != 0.0
        bc1f pd_finite               #  |      && doubled == value)
        c.eq.d $f12, $f14            #  |
        bc1t pd_finite               # -'  0 is finite (prints "0")
        li   $v0, 4                  # -.  print_string("inf");
        la   $a0, infMsg             #  |
        syscall                      # -'
        jr   $ra                     # return;
pd_finite:
        li   $t1, 10
        mtc1 $t1, $f18
        cvt.d.w $f18, $f18           # ten = 10.0
        trunc.w.d $f4, $f12          # -.  integer_part = (int)value;
        mfc1 $t0, $f4                # -'
        move $a0, $t0                # -.  print_int(integer_part);
        li   $v0, 1                  #  |
        syscall                      # -'
        cvt.d.w $f6, $f4             # -.  fraction = value
        sub.d $f12, $f12, $f6        # -'    - (double)integer_part;
        c.eq.d $f12, $f14            # -.  if (fraction == 0.0)
        bc1t pd_done                 # -'  integral -> return
        li   $v0, 11                 # -.  print_char('.');
        li   $a0, '.'                #  |
        syscall                      # -'
        li   $t2, 6                  # i = 0;  ($t2 = FRAC_DIGITS - i)
pd_frac_loop:
        blez $t2, pd_done            # for (...; i < FRAC_DIGITS; ...)
        mul.d $f12, $f12, $f18       # fraction *= 10.0;
        trunc.w.d $f4, $f12          # -.  digit = (int)fraction;
        mfc1 $t0, $f4                # -'
        addi $a0, $t0, 48            # -.  print_char((char)('0' + digit));
        li   $v0, 11                 #  |
        syscall                      # -'
        cvt.d.w $f6, $f4             # -.  fraction -= (double)digit;
        sub.d $f12, $f12, $f6        # -'
        addi $t2, $t2, -1            # i++
        j    pd_frac_loop
pd_done:
        jr   $ra                     # return;


# static int is_operator(int character)
#
#  SYMBOL TABLE (routine: is_operator — leaf, register-based)
#
#  C variable         | memory addr | register  | C type | bytes | role / notes
#  -------------------+-------------+-----------+--------+-------+---------------------------
#  character          | —           | $a0       | int    |   4   | the character to classify
#  is_plus..is_divide | —           | $t1..$t4  | int    |   4   | one seq each (transient steps)
#  plus_or_minus      | —           | $t5       | int    |   4   | transient step
#  times_or_divide    | —           | $t6       | int    |   4   | transient step
#  result             | —           | $v0       | int    |   4   | 1 for + - * /, else 0; returned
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
