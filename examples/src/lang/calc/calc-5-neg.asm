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


# C source — see calc-5-neg.c

# Invocation (one expression per line on stdin):
#   printf '-2*3\n' | spimulator -f calc-5-neg.asm   ->  -6

# PURPOSE:  Rung 5 of the calculator ladder — unary minus / negative numbers.
#           factor := DIGITS | '-' factor | '(' expr ')'.
#
#           ONE PROCEDURE PER C FUNCTION: the C's advance, parse_number,
#           parse_factor, parse_term, parse_expr and my_main are the procedures
#           of the same names (my_main is main), each reached with `jal` and
#           each with its own SYMBOL TABLE above its label; the file-scope
#           lookahead `cur` has the global one.  A bracket in the comment
#           column (-. | -') joins the instructions of one C statement, its C
#           on the first line.
#
#           STACK-VISIBLE STYLE: the lookahead char `cur` is a C `static`
#           GLOBAL, so it lives in .data (label `curchar`), shared by every
#           procedure — not on any frame.  Each C local lives in a stack slot
#           of its procedure's frame (every procedure's `value` is at
#           -12($fp): parse_expr / parse_term the running value, parse_factor
#           the parenthesised value, parse_number the digit value).  The
#           unary-minus path negates parse_factor's transient result in $v0 (no
#           slot needed).  A scratch register holds only a working COPY; every
#           procedure that `jal`s saves $ra; advance has no locals and makes no
#           `jal`, so it builds no frame.
#           Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr     | register | C type | bytes | role / notes
#  ------------+-----------------+----------+--------+-------+---------------------------
#  cur         | curchar (.data) | —        | int    |   4   | lookahead char (-1 at EOF)
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: lang/calc/calc-5-neg.input
#  stdout:
#  | -5
#  | -2
#  | -10
#  | -6

        .data
curchar:    .word 0

        .text
        .globl main
# int my_main(int argc, char** argv)
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | unused ((void)argc)
#  argv        | —           | $a1        | char **   |   4   | unused ((void)argv)
#  value       | -12($fp)    | $a0 (copy) | int       |   4   | the line's value, printed
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal advance / parse_expr
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
main:
        # prologue: main's 12-byte frame (main makes a jal, so it saves $ra)
        addiu $sp, $sp, -12
        sw   $ra, 8($sp)             # -> -4($fp)
        sw   $fp, 4($sp)             # -> -8($fp)
        addiu $fp, $sp, 12

        jal  advance                 # advance();  prime the first lookahead
main_loop:
        lw   $t0, curchar            # -.  while (cur != -1)
        li   $t1, -1                 #  |
        beq  $t0, $t1, main_done     # -'  (leave the loop at EOF)
        lw   $t0, curchar            # -.  if (cur == '\n')  (a blank line)
        li   $t1, 10                 #  |
        bne  $t0, $t1, ml_expr       # -'
        jal  advance                 # advance();
        j    main_loop               # continue;
ml_expr:
        jal  parse_expr              # -.  value = parse_expr();
        sw   $v0, -12($fp)           # -'
        lw   $a0, -12($fp)           # -.  print_int(value);
        li   $v0, 1                  #  |
        syscall                      # -'
        li   $v0, 11                 # -.  print_char('\n');
        li   $a0, 10                 #  |
        syscall                      # -'
        lw   $t0, curchar            # -.  if (cur == '\n')
        li   $t1, 10                 #  |
        bne  $t0, $t1, main_loop     # -'
        jal  advance                 # advance();
        j    main_loop
main_done:
        li   $v0, 0                  # -.  return 0;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# static void advance(void)
#
#  SYMBOL TABLE (routine: advance — leaf, register-based)
#
#  C variable  | memory addr | register | C type | bytes | role / notes
#  ------------+-------------+----------+--------+-------+---------------------------
#  (the byte)  | —           | $v0      | int    |   4   | read_char()'s result, stored to cur
#
#  advance has no C locals and makes no `jal` (a syscall keeps $ra), so it
#  builds no frame.
advance:
        li   $v0, 12                 # -.  cur = read_char();
        syscall                      #  |  read_char (-1 at EOF)
        sw   $v0, curchar            # -'
        jr   $ra                     # return;


# static int parse_factor(void)
#
#  SYMBOL TABLE (routine: parse_factor)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  value       | -12($fp)    | $v0 (copy) | int       |   4   | the parenthesised value, held across ')'
#  (-result)   | —           | $v0        | int       |   4   | transient -parse_factor()
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal advance / parse_expr / parse_number
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  factor: DIGITS, '-' factor (recursing into itself), or '(' expr ')'
#  (recursing into parse_expr).
#  Returns in $v0.
parse_factor:
        # prologue: parse_factor's 12-byte frame
        addiu $sp, $sp, -12
        sw   $ra, 8($sp)             # -> -4($fp)
        sw   $fp, 4($sp)             # -> -8($fp)
        addiu $fp, $sp, 12

        lw   $t0, curchar            # -.  if (cur == '-')
        li   $t1, '-'                #  |  unary minus
        bne  $t0, $t1, pf_not_neg    # -'
        jal  advance                 # advance();
        jal  parse_factor            # -.  return -parse_factor();
        neg  $v0, $v0                #  |  additive inverse, transient in $v0
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'
pf_not_neg:
        lw   $t0, curchar            # -.  if (cur == '(')
        li   $t1, '('                #  |
        bne  $t0, $t1, pf_number     # -'
        jal  advance                 # advance();  consume '('
        jal  parse_expr              # -.  value = parse_expr();
        sw   $v0, -12($fp)           # -'
        lw   $t0, curchar            # -.  if (cur == ')')
        li   $t1, ')'                #  |
        bne  $t0, $t1, pf_paren_ret  # -'  (well-formed input assumed)
        jal  advance                 # advance();  consume ')'
pf_paren_ret:
        lw   $v0, -12($fp)           # -.  return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'
pf_number:
        jal  parse_number            # -.  return parse_number();
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# static int parse_term(void)
#
#  SYMBOL TABLE (routine: parse_term)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  value       | -12($fp)    | $t2 (copy) | int       |   4   | running value, folded left to right
#  (rhs)       | —           | $v0        | int       |   4   | transient operand from parse_factor
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal parse_factor / advance
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  term: factor, then any run of '*'/'/' factor, folded left to right.
#  Returns in $v0.
parse_term:
        # prologue: parse_term's 12-byte frame
        addiu $sp, $sp, -12
        sw   $ra, 8($sp)             # -> -4($fp)
        sw   $fp, 4($sp)             # -> -8($fp)
        addiu $fp, $sp, 12

        jal  parse_factor            # -.  int value = parse_factor();
        sw   $v0, -12($fp)           # -'
pt_loop:
        lw   $t0, curchar            # -.  if (cur == '*')
        li   $t1, '*'                #  |
        bne  $t0, $t1, pt_not_mul    # -'
        jal  advance                 # advance();
        jal  parse_factor            # -.  value = value * parse_factor();
        lw   $t2, -12($fp)           #  |
        mul  $t2, $t2, $v0           #  |
        sw   $t2, -12($fp)           # -'
        j    pt_loop
pt_not_mul:
        lw   $t0, curchar            # -.  else if (cur == '/')
        li   $t1, '/'                #  |
        bne  $t0, $t1, pt_return     # -'
        jal  advance                 # advance();
        jal  parse_factor            # -.  value = value / parse_factor();
        lw   $t2, -12($fp)           #  |
        div  $t2, $t2, $v0           #  |  integer, truncating
        sw   $t2, -12($fp)           # -'
        j    pt_loop
pt_return:
        lw   $v0, -12($fp)           # -.  else return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# static int parse_expr(void)
#
#  SYMBOL TABLE (routine: parse_expr)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  value       | -12($fp)    | $t2 (copy) | int       |   4   | running value, folded left to right
#  (rhs)       | —           | $v0        | int       |   4   | transient operand from parse_term
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal parse_term / advance
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  expr: term, then any run of '+'/'-' term, folded left to right.
#  Returns in $v0.
parse_expr:
        # prologue: parse_expr's 12-byte frame
        addiu $sp, $sp, -12
        sw   $ra, 8($sp)             # -> -4($fp)
        sw   $fp, 4($sp)             # -> -8($fp)
        addiu $fp, $sp, 12

        jal  parse_term            # -.  int value = parse_term();
        sw   $v0, -12($fp)           # -'
pe_loop:
        lw   $t0, curchar            # -.  if (cur == '+')
        li   $t1, '+'                #  |
        bne  $t0, $t1, pe_not_add    # -'
        jal  advance                 # advance();
        jal  parse_term            # -.  value = value + parse_term();
        lw   $t2, -12($fp)           #  |
        add  $t2, $t2, $v0           #  |
        sw   $t2, -12($fp)           # -'
        j    pe_loop
pe_not_add:
        lw   $t0, curchar            # -.  else if (cur == '-')
        li   $t1, '-'                #  |
        bne  $t0, $t1, pe_return     # -'
        jal  advance                 # advance();
        jal  parse_term            # -.  value = value - parse_term();
        lw   $t2, -12($fp)           #  |
        sub  $t2, $t2, $v0           #  |
        sw   $t2, -12($fp)           # -'
        j    pe_loop
pe_return:
        lw   $v0, -12($fp)           # -.  else return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# static int parse_number(void)
#
#  SYMBOL TABLE (routine: parse_number)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  value       | -12($fp)    | $t2 (copy) | int       |   4   | accumulated DIGITS value
#  (a digit)   | —           | $t0        | int       |   4   | transient cur - '0'
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal advance
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  DIGITS; assumes at least one digit (well-formed input).  Returns in $v0.
parse_number:
        # prologue: parse_number's 12-byte frame
        addiu $sp, $sp, -12
        sw   $ra, 8($sp)             # -> -4($fp)
        sw   $fp, 4($sp)             # -> -8($fp)
        addiu $fp, $sp, 12

        li   $t2, 0                  # -.  int value = 0;
        sw   $t2, -12($fp)           # -'
pn_loop:
        lw   $t0, curchar            # -.  while (cur >= '0' && cur <= '9')
        li   $t1, '0'                #  |
        blt  $t0, $t1, pn_done       #  |  (leave when cur < '0')
        li   $t1, '9'                #  |
        bgt  $t0, $t1, pn_done       # -'  (leave when cur > '9')
        lw   $t2, -12($fp)           # -.  value = value * 10 + (cur - '0');
        li   $t3, 10                 #  |
        mul  $t2, $t2, $t3           #  |  value * 10
        lw   $t0, curchar            #  |
        addi $t0, $t0, -48           #  |  cur - '0'
        add  $t2, $t2, $t0           #  |
        sw   $t2, -12($fp)           # -'
        jal  advance                 # advance();
        j    pn_loop
pn_done:
        lw   $v0, -12($fp)           # -.  return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'
