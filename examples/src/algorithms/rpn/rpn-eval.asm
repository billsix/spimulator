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
#   echo '3 4 + 2 * 1 3 / -' | spimulator -f ../../print-double.asm -f rpn-eval.asm      ->  13.666666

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
#           `status` codes (mirror the EVAL_* constants in rpn-eval.c):
#             0 = OK   1 = overflow   2 = underflow   3 = bad input   4 = empty
#
#           The operand stack is the .data array `opstack` indexed by `depth`
#           (eval's `double stack[STACK_MAX]` local; only one call of a
#           non-recursive routine runs at a time, so one fixed copy is enough).
#           This differs from rpn.asm's operand-stack-is-$sp lesson on purpose —
#           here the lesson is the algorithm/I/O split, and eval must be an
#           ordinary function with a normal frame for its saved $ra.
#
#           ONE PROCEDURE PER C FUNCTION: the C's advance, is_operator and
#           eval are procedures of the same names, reached by `jal`; the C's
#           my_main is main.  print_double, from print-double.c, is the
#           shared ../../print-double.asm, loaded first.  Each has its own SYMBOL TABLE; the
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
#           print_double is the shared display helper; is_operator is a leaf
#           predicate.  The three leaves are register-based.
#           Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable   | memory addr          | register | C type       | bytes | role / notes
#  -------------+----------------------+----------+--------------+-------+---------------------------
#  input[]      | line (.data)         | —        | char[256]    |  256  | my_main's buffer, kept in .data
#  stack[]      | opstack (.data)      | —        | double[64]   |  512  | eval's operand stack, kept in .data
#  cursor       | cursor (.data)       | —        | const char * |   4   | read position within the buffer
#  cur          | curchar (.data)      | —        | int32_t      |   4   | lookahead (-1 at end of buffer)
#  depth        | depth (.data)        | —        | int32_t      |   4   | eval's stack depth, kept in .data
#  status       | status (.data)       | —        | int32_t      |   4   | EVAL_* (codes above)
#  underflowMsg | underflowMsg (.data) | —        | char[17]     |  17   | "stack underflow\n"
#  overflowMsg  | overflowMsg (.data)  | —        | char[16]     |  16   | "stack overflow\n"
#  badMsg       | badMsg (.data)       | —        | char[11]     |  11   | "bad input\n"
#  emptyMsg     | emptyMsg (.data)     | —        | char[7]      |   7   | "empty\n"
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+---------------------------
#  argc        | —           | $a0      | int       |   4   | unused ((void)argc)
#  argv        | —           | $a1      | char **   |   4   | unused ((void)argv)
#  n           | —           | $t1      | int32_t   |   4   | kept as a write pointer, line + n
#  c           | —           | $v0      | int32_t   |   4   | read_char's result, stored at once
#  value       | —           | $f0      | double    |   8   | eval's return, moved to $f12 to print
#  (cap)       | —           | $t2      | char *    |   4   | line + INPUT_MAX - 1
#  (saved $ra) | -4($fp)     | —        | code addr |   4   | return into the runtime
#  (saved $fp) | -8($fp)     | —        | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  load: ../../print-double.asm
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
        sb   $v0, 0($t1)             # -.  input[n] = (char)c; n++;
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
        la   $a0, emptyMsg           # -.  print_string(emptyMsg);
        j    m_error                 # -'  else 4 = EVAL_EMPTY
m_overflow:
        la   $a0, overflowMsg        # -.  print_string(overflowMsg);
        j    m_error                 # -'
m_underflow:
        la   $a0, underflowMsg       # -.  print_string(underflowMsg);
        j    m_error                 # -'
m_bad:
        la   $a0, badMsg             # print_string(badMsg);  (falls in)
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
#  fractional_digits   | —           | $t2       | int32_t      |   4   | digits after the '.'
#  value               | —           | $f0       | double       |   8   | mantissa scaled in place
#  i                   | —           | $t2       | int32_t      |   4   | counts fractional_digits down
#  right               | —           | $f2       | double       |   8   | popped first (top of stack)
#  left                | —           | $f0       | double       |   8   | popped second
#  result              | —           | $f0       | double       |   8   | left op right; also the return
#  is_space..is_return | —           | $t1..$t4  | int32_t      |   4   | one seq each (transient steps)
#  space_or_newline    | —           | $t5       | int32_t      |   4   | transient step
#  tab_or_return       | —           | $t6       | int32_t      |   4   | transient step
#  is_whitespace       | —           | $t7       | int32_t      |   4   | tested by bnez
#  (ten)               | —           | $f4       | double       |   8   | the constant 10.0
#  (saved $ra)         | -4($fp)     | —         | code addr    |   4   | return into main
#  (saved $fp)         | -8($fp)     | —         | frame ptr    |   4   | caller's frame pointer
#
#  stack[] and depth, eval's locals in the C, are the .data `opstack` and
#  `depth` (global table): only one call of a non-recursive routine runs
#  at a time, so one fixed copy is enough.  $t3 holds a working copy of depth, $t4 an &stack[depth].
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
        sll  $t1, $t3, 3             # -.  stack[depth] = value; depth++;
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
        addi $t3, $t3, -1            # -.  depth--; right = stack[depth];
        sll  $t1, $t3, 3             #  |  depth * 8
        la   $t4, opstack            #  |
        add  $t4, $t4, $t1           #  |  &stack[depth]
        ldc1 $f2, 0($t4)             # -'
        addi $t3, $t3, -1            # -.  depth--; left = stack[depth];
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
        lw   $t3, depth              # -.  stack[depth] = result; depth++;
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


# void advance(void)
#
#  SYMBOL TABLE (routine: advance — leaf, register-based)
#
#  C variable | memory addr | register   | C type       | bytes | role / notes
#  -----------+-------------+------------+--------------+-------+---------------------------
#  (cursor)   | —           | $t0 (copy) | const char * |   4   | working copy of the global cursor
#  (*cursor)  | —           | $t1        | int32_t      |   4   | the byte under the cursor
#
#  advance has no C locals and makes no `jal`; it reads and writes only
#  the globals `cursor` and `cur` (curchar), and returns on $ra.
advance:
        lw   $t0, cursor             # -.  if (*cursor == '\0')
        lbu  $t1, 0($t0)             #  |
        beqz $t1, adv_eof            # -'
        sw   $t1, curchar            # cur = (uint8_t)*cursor;
        addi $t0, $t0, 1             # -.  cursor++;
        sw   $t0, cursor             # -'
        jr   $ra                     # return;
adv_eof:
        li   $t1, -1                 # -.  cur = -1;
        sw   $t1, curchar            # -'
        jr   $ra                     # return;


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
