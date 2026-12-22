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


# C source — see rpn-eval.c

# Invocation (whitespace-separated RPN tokens on stdin):
#   echo '3 4 + 2 * 1 3 / -' | spimulator -f rpn-eval.asm      ->  13.666666

# PURPOSE:  The I/O-separated RPN calculator.  Same language and output as
#           rpn.asm, but the ALGORITHM is split from the I/O: `eval` evaluates a
#           NUL-terminated expression BUFFER (tokens come from `advance`, which
#           walks a .data buffer, NOT from syscall 12) and returns the top of the
#           evaluation stack in $f0, recording any error in `status`; `main`
#           slurps stdin into that buffer, calls eval, then prints the value or
#           maps the status to rpn's message + exit code.  Because eval cannot
#           do I/O, an error is reported in `status` instead of printed, so the
#           behavior matches rpn and this shares rpn's golden.
#
#           `status` codes (mirror enum eval_status in rpn-eval.c):
#             0 = OK   1 = overflow   2 = underflow   3 = bad input   4 = empty
#
#           The operand stack is the .data array `opstack` indexed by `depth`
#           (eval's `double stack[STACK_MAX]` local; a non-recursive routine's
#           array behaves like static storage, which keeps the asm legible).
#           This differs from rpn.asm's operand-stack-is-$sp lesson on purpose —
#           here the lesson is the algorithm/I/O split, and eval must be an
#           ordinary function with a normal frame for its saved $ra.
#
#           ONE PROCEDURE PER C FUNCTION: the C's advance, print_double,
#           is_operator and eval are procedures of the same names, reached by
#           `jal`; the C's my_main is main.  Each has its own SYMBOL TABLE; the
#           .data objects have the global one.  A bracket in the comment
#           column (-. | -') joins the instructions of one C statement, its C
#           on the first line.  A C `return 1;` from my_main is the exit
#           syscall (17) with status 1.
#
#           STACK-VISIBLE STYLE: this demo has no persistent scalar C locals on
#           a frame — its state lives in .data GLOBALS (the operand stack
#           `opstack`, the `depth`, the `status`, the read `cursor`/`curchar`).
#           main and eval therefore just carry the standard $ra/$fp frame for
#           their jals; main's slurp write-pointer and eval's fractional_digits
#           are transient scratch registers.  advance is a leaf buffer walker;
#           print_double is a shared display helper; is_operator is a leaf
#           predicate.  The three leaves are register-based.
#           Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable   | memory addr          | register | C type       | bytes | role / notes
#  -------------+----------------------+----------+--------------+-------+---------------------------
#  input[]      | line (.data)         | —        | char[256]    |  256  | my_main's buffer, kept static
#  stack[]      | opstack (.data)      | —        | double[64]   |  512  | eval's operand stack, kept static
#  cursor       | cursor (.data)       | —        | const char * |   4   | read position within the buffer
#  cur          | curchar (.data)      | —        | int          |   4   | lookahead (-1 at end of buffer)
#  depth        | depth (.data)        | —        | int          |   4   | eval's stack depth, kept static
#  status       | status (.data)       | —        | int          |   4   | enum eval_status (codes above)
#  underflowMsg | underflowMsg (.data) | —        | char[17]     |  17   | "stack underflow\n"
#  overflowMsg  | overflowMsg (.data)  | —        | char[16]     |  16   | "stack overflow\n"
#  badMsg       | badMsg (.data)       | —        | char[11]     |  11   | "bad input\n"
#  emptyMsg     | emptyMsg (.data)     | —        | char[7]      |   7   | "empty\n"
#  nanMsg       | nanMsg (.data)       | —        | char[4]      |   4   | print_double's "nan"
#  infMsg       | infMsg (.data)       | —        | char[4]      |   4   | print_double's "inf"
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+---------------------------
#  argc        | —           | $a0      | int       |   4   | unused ((void)argc)
#  argv        | —           | $a1      | char **   |   4   | unused ((void)argv)
#  n           | —           | $t1      | int       |   4   | kept as a write pointer, line + n
#  c           | —           | $v0      | int       |   4   | read_char's result, stored at once
#  value       | —           | $f0      | double    |   8   | eval's return, moved to $f12 to print
#  (cap)       | —           | $t2      | char *    |   4   | line + INPUT_MAX - 1
#  (saved $ra) | -4($fp)     | —        | code addr |   4   | return into the runtime
#  (saved $fp) | -8($fp)     | —        | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: algorithms/rpn/rpn.input
#  stdout:
#  | 13.666666

        .data
line:           .space 256          # stdin is slurped here, then NUL-terminated
opstack:        .space 512          # evaluation stack: 64 doubles (8 bytes each)
cursor:         .word 0             # read position within the buffer
curchar:        .word 0             # lookahead character (-1 at end of buffer)
depth:          .word 0             # evaluation-stack depth
status:         .word 0             # 0 ok / 1 overflow / 2 underflow / 3 bad / 4 empty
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
        addiu $sp, $sp, -8
        sw   $ra, 4($sp)             # -> -4($fp)
        sw   $fp, 0($sp)             # -> -8($fp)
        addiu $fp, $sp, 8

        # --- slurp all of stdin into `line`, then NUL-terminate ---
        la   $t1, line               # n = 0;  (write pointer, transient)
        la   $t2, line
        addi $t2, $t2, 255           # cap (reserve the last byte for the NUL)
rd_loop:
        li   $v0, 12                 # -.  c = read_char();
        syscall                      # -'
        li   $t0, -1                 # -.  while (c != -1)
        beq  $v0, $t0, rd_done       # -'  EOF
        bge  $t1, $t2, rd_loop       # if (n < INPUT_MAX - 1)  (else drop it)
        sb   $v0, 0($t1)             # -.  input[n++] = (char)c;
        addi $t1, $t1, 1             # -'
        j    rd_loop
rd_done:
        sb   $zero, 0($t1)           # input[n] = '\0';

        la   $a0, line               # -.  value = eval(input);
        jal  eval                    # -'  value -> $f0, status set

        lw   $t0, status             # -.  (status == EVAL_OK: print the value)
        beqz $t0, m_value            # -'
        li   $t1, 1                  # -.  if (status == EVAL_OVERFLOW)
        beq  $t0, $t1, m_overflow    # -'
        li   $t1, 2                  # -.  if (status == EVAL_UNDERFLOW)
        beq  $t0, $t1, m_underflow   # -'
        li   $t1, 3                  # -.  if (status == EVAL_BAD_INPUT)
        beq  $t0, $t1, m_bad         # -'
        la   $a0, emptyMsg           # -.  print_string("empty\n");
        j    m_error                 # -'  else 4 = EVAL_EMPTY
m_overflow:
        la   $a0, overflowMsg        # -.  print_string("stack overflow\n");
        j    m_error                 # -'
m_underflow:
        la   $a0, underflowMsg       # -.  print_string("stack underflow\n");
        j    m_error                 # -'
m_bad:
        la   $a0, badMsg             # print_string("bad input\n");  (falls in)
m_error:
        li   $v0, 4                  # -.  print_string(the message above);
        syscall                      # -'
        li   $a0, 1                  # -.  return 1;
        li   $v0, 17                 #  |  exit(1)
        syscall                      # -'
m_value:
        mov.d $f12, $f0              # -.  print_double(value);
        jal  print_double            # -'
        li   $v0, 11                 # -.  print_char('\n');
        li   $a0, 10                 #  |
        syscall                      # -'
        li   $v0, 0                  # -.  return 0;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# double eval(const char* expression)
#
#  SYMBOL TABLE (routine: eval)
#
#  C variable          | memory addr | register  | C type       | bytes | role / notes
#  --------------------+-------------+-----------+--------------+-------+---------------------------
#  expression          | —           | $a0       | const char * |   4   | stored straight into cursor
#  mantissa            | —           | $f0       | double       |   8   | the digits read so far
#  fractional_digits   | —           | $t2       | int          |   4   | digits after the '.'
#  value               | —           | $f0       | double       |   8   | mantissa scaled in place
#  i                   | —           | $t2       | int          |   4   | counts fractional_digits down
#  right               | —           | $f2       | double       |   8   | popped first (top of stack)
#  left                | —           | $f0       | double       |   8   | popped second
#  result              | —           | $f0       | double       |   8   | left op right; also the return
#  is_space..is_return | —           | $t1..$t4  | int          |   4   | one seq each (transient steps)
#  space_or_newline    | —           | $t5       | int          |   4   | transient step
#  tab_or_return       | —           | $t6       | int          |   4   | transient step
#  is_whitespace       | —           | $t7       | int          |   4   | tested by bnez
#  (ten)               | —           | $f4       | double       |   8   | the constant 10.0
#  (saved $ra)         | -4($fp)     | —         | code addr    |   4   | return into main
#  (saved $fp)         | -8($fp)     | —         | frame ptr    |   4   | caller's frame pointer
#
#  stack[] and depth, eval's locals in the C, are the .data `opstack` and
#  `depth` (global table): a non-recursive routine's array behaves like
#  static storage.  $t3 holds a working copy of depth, $t4 an &stack[depth].
#  On an error eval sets `status` and returns with $f0 unset; the caller
#  reads only `status` then.
eval:
        addiu $sp, $sp, -8
        sw   $ra, 4($sp)             # -> -4($fp)
        sw   $fp, 0($sp)             # -> -8($fp)
        addiu $fp, $sp, 8
        sw   $a0, cursor             # cursor = expression;
        sw   $zero, status           # status = EVAL_OK;
        sw   $zero, depth            # depth = 0
        jal  advance                 # advance();  (prime the first lookahead)

ev_loop:
        lw   $t0, curchar            # -.  while (cur != -1)
        li   $t1, -1                 #  |
        beq  $t0, $t1, ev_eof        # -'

        # --- whitespace: ' '(32) '\n'(10) '\t'(9) '\r'(13) ---
        seq  $t1, $t0, ' '           # is_space = cur == ' ';
        seq  $t2, $t0, 10            # is_newline = cur == '\n';
        seq  $t3, $t0, 9             # is_tab = cur == '\t';
        seq  $t4, $t0, 13            # is_return = cur == '\r';
        or   $t5, $t1, $t2           # space_or_newline = is_space || is_newline
        or   $t6, $t3, $t4           # tab_or_return = is_tab || is_return;
        # is_whitespace = space_or_newline || tab_or_return;
        or   $t7, $t5, $t6
        bnez $t7, ev_ws              # if (is_whitespace) ...

        # --- digit? '0'(48)..'9'(57) ---
        li   $t1, '0'                # -.  if (cur >= '0' && cur <= '9')
        blt  $t0, $t1, ev_op         #  |
        li   $t1, '9'                #  |
        bgt  $t0, $t1, ev_op         #  |
        j    ev_number               # -'

ev_ws:
        jal  advance                 # advance();
        j    ev_loop                 # continue;

ev_op:
        move $a0, $t0                # -.  if (is_operator(cur))
        jal  is_operator             #  |
        bnez $v0, ev_do_op           # -'
        li   $t1, 3                  # -.  status = EVAL_BAD_INPUT;
        sw   $t1, status             # -'  unknown character
        j    ev_ret                  # return 0.0;  ($f0 unset)

# ---- parse a number into $f0, then push it ----
ev_number:
        mtc1 $zero, $f0              # -.  mantissa = 0.0;
        cvt.d.w $f0, $f0             # -'
        li   $t1, 10
        mtc1 $t1, $f4
        cvt.d.w $f4, $f4             # ten = 10.0
        li   $t2, 0                  # fractional_digits = 0;
pn_int:
        lw   $t0, curchar            # -.  while (cur >= '0' && cur <= '9')
        li   $t1, '0'                #  |
        blt  $t0, $t1, pn_after_int  #  |
        li   $t1, '9'                #  |
        bgt  $t0, $t1, pn_after_int  # -'
        addi $t0, $t0, -48           # -.  mantissa = mantissa * 10.0
        mtc1 $t0, $f2                #  |    + (double)(cur - '0');
        cvt.d.w $f2, $f2             #  |  digit as a double
        mul.d $f0, $f0, $f4          #  |  mantissa * 10
        add.d $f0, $f0, $f2          # -'  + digit
        jal  advance                 # advance();
        j    pn_int
pn_after_int:
        lw   $t0, curchar            # -.  if (cur == '.')
        li   $t1, '.'                #  |
        bne  $t0, $t1, pn_scale      # -'
        jal  advance                 # advance();  (consume '.')
pn_frac:
        lw   $t0, curchar            # -.  while (cur >= '0' && cur <= '9')
        li   $t1, '0'                #  |
        blt  $t0, $t1, pn_scale      #  |
        li   $t1, '9'                #  |
        bgt  $t0, $t1, pn_scale      # -'
        addi $t0, $t0, -48           # -.  mantissa = mantissa * 10.0
        mtc1 $t0, $f2                #  |    + (double)(cur - '0');
        cvt.d.w $f2, $f2             #  |  digit as a double
        mul.d $f0, $f0, $f4          #  |  mantissa * 10
        add.d $f0, $f0, $f2          # -'  + digit
        addi $t2, $t2, 1             # fractional_digits++;
        jal  advance                 # advance();
        j    pn_frac
pn_scale:                            # value = mantissa;  (both live in $f0)
        blez $t2, pn_push            # for (i = 0; i < fractional_digits; i++)
        div.d $f0, $f0, $f4          # value = value / 10.0;
        addi $t2, $t2, -1            # i++  (counts fractional_digits down)
        j    pn_scale
pn_push:
        lw   $t3, depth              # -.  if (depth >= STACK_MAX)
        li   $t1, 64                 #  |  STACK_MAX is 64
        blt  $t3, $t1, pn_store      # -'
        li   $t1, 1                  # -.  status = EVAL_OVERFLOW;
        sw   $t1, status             # -'
        j    ev_ret                  # return 0.0;  ($f0 unset)
pn_store:
        sll  $t1, $t3, 3             # -.  stack[depth++] = value;
        la   $t4, opstack            #  |  depth * 8
        add  $t4, $t4, $t1           #  |  &stack[depth]
        sdc1 $f0, 0($t4)             #  |
        addi $t3, $t3, 1             #  |  depth++
        sw   $t3, depth              # -'
        j    ev_loop                 # continue;  (cur holds the lookahead)

# ---- apply a binary operator ----
ev_do_op:
        lw   $t3, depth              # -.  if (depth < 2)
        li   $t1, 2                  #  |
        blt  $t3, $t1, ev_underflow  # -'  need two operands
        addi $t3, $t3, -1            # -.  right = stack[--depth];
        sll  $t1, $t3, 3             #  |  depth * 8
        la   $t4, opstack            #  |
        add  $t4, $t4, $t1           #  |  &stack[depth]
        ldc1 $f2, 0($t4)             # -'
        addi $t3, $t3, -1            # -.  left = stack[--depth];
        sll  $t1, $t3, 3             #  |
        la   $t4, opstack            #  |
        add  $t4, $t4, $t1           #  |
        ldc1 $f0, 0($t4)             # -'
        sw   $t3, depth              # (store both --depth back)
        lw   $t0, curchar            # -.  if (cur == '+')
        li   $t1, '+'                #  |
        beq  $t0, $t1, ev_add        # -'
        li   $t1, '-'                # -.  else if (cur == '-')
        beq  $t0, $t1, ev_sub        # -'
        li   $t1, '*'                # -.  else if (cur == '*')
        beq  $t0, $t1, ev_mul        # -'
        div.d $f0, $f0, $f2          # else result = left / right;  (inf/nan)
        j    ev_store
ev_add:
        add.d $f0, $f0, $f2          # result = left + right;
        j    ev_store
ev_sub:
        sub.d $f0, $f0, $f2          # result = left - right;
        j    ev_store
ev_mul:
        mul.d $f0, $f0, $f2          # result = left * right;
ev_store:
        lw   $t3, depth              # -.  stack[depth++] = result;
        sll  $t1, $t3, 3             #  |
        la   $t4, opstack            #  |
        add  $t4, $t4, $t1           #  |  &stack[depth]
        sdc1 $f0, 0($t4)             #  |
        addi $t3, $t3, 1             #  |  depth++
        sw   $t3, depth              # -'
        jal  advance                 # advance();
        j    ev_loop                 # continue;

ev_underflow:
        li   $t1, 2                  # -.  status = EVAL_UNDERFLOW;
        sw   $t1, status             # -'
        j    ev_ret                  # return 0.0;  ($f0 unset)

# ---- end of input: return the top of stack ----
ev_eof:
        lw   $t3, depth              # -.  if (depth < 1)
        li   $t1, 1                  #  |
        blt  $t3, $t1, ev_empty      # -'  need at least one value
        addi $t3, $t3, -1            # -.  return stack[depth - 1];
        sll  $t1, $t3, 3             #  |
        la   $t4, opstack            #  |
        add  $t4, $t4, $t1           #  |  &stack[depth - 1]
        ldc1 $f0, 0($t4)             #  |  top of stack -> $f0
        j    ev_ret                  # -'
ev_empty:
        li   $t1, 4                  # -.  status = EVAL_EMPTY;
        sw   $t1, status             # -'  (then return 0.0, $f0 unset)
ev_ret:
        lw   $ra, -4($fp)            # restore $ra
        lw   $fp, -8($fp)            # restore caller's $fp
        addiu $sp, $sp, 8            # pop the frame
        jr   $ra


# static void advance(void)
#
#  SYMBOL TABLE (routine: advance — leaf, register-based)
#
#  C variable | memory addr | register   | C type       | bytes | role / notes
#  -----------+-------------+------------+--------------+-------+---------------------------
#  (cursor)   | —           | $t0 (copy) | const char * |   4   | working copy of the global cursor
#  (*cursor)  | —           | $t1        | int          |   4   | the byte under the cursor
#
#  advance has no C locals and makes no `jal`; it reads and writes only
#  the globals `cursor` and `cur` (curchar), and returns on $ra.
advance:
        lw   $t0, cursor             # -.  if (*cursor == '\0')
        lbu  $t1, 0($t0)             #  |
        beqz $t1, adv_eof            # -'
        sw   $t1, curchar            # cur = (unsigned char)*cursor;
        addi $t0, $t0, 1             # -.  cursor++;
        sw   $t0, cursor             # -'
        jr   $ra                     # return;
adv_eof:
        li   $t1, -1                 # -.  cur = -1;
        sw   $t1, curchar            # -'
        jr   $ra                     # return;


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
#  A shared display helper, kept register-based: it makes only syscalls,
#  has no frame, and returns on $ra.  The fixed format: nan -> "nan";
#  sign;  inf -> "inf";  else the integer part, and if there is a
#  fraction, '.' + 6 truncated fractional digits.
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
#  A small leaf predicate, kept register-based: its locals are named
#  condition steps (transient temporaries); it makes no `jal`, has no
#  frame, and returns on $ra.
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
