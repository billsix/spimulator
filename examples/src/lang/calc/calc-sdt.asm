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


# C source — see calc-sdt.c


# Invocations (one infix expression per line on stdin):
#   echo '(3 + 4) * 2 - 10 / 4' | spimulator -f calc-sdt.asm   ->  11.500000
#   echo '2 + 3 * 4'           | spimulator -f calc-sdt.asm   ->  14
#   echo '-5 + 3'              | spimulator -f calc-sdt.asm   ->  -2


#PURPOSE:  A TI-83-style infix calculator by syntax-directed translation:
#          recursive descent that EVALUATES WHILE PARSING (no tree).
#            expr   := term   (('+'|'-') term)*
#            term   := factor (('*'|'/') factor)*
#            factor := NUMBER | '-' factor | '(' expr ')'
#
#          ONE PROCEDURE PER C FUNCTION: the C's advance, skip_blanks,
#          print_double, parse_factor, parse_term, parse_expr and my_main are
#          the procedures of the same names (my_main is main), each reached
#          with `jal` and each with its own SYMBOL TABLE above its label; the
#          file-scope globals and string literals have the global one.  A
#          bracket in the comment column (-. | -') joins the instructions of
#          one C statement, its C on the first line.
#
#          STACK-VISIBLE STYLE: `cur` (lookahead) and `had_error` are C
#          `static` GLOBALS in .data (labels `curchar`, `errflag`).  expr and
#          factor are MUTUALLY RECURSIVE, so each call's C locals live in its
#          own frame; a DOUBLE takes an 8-byte, 8-aligned slot read/written
#          with ldc1/sdc1 (every procedure's `value` is at -16($fp), with
#          -12($fp) left as padding), so the actual numeric values are visibly
#          on the stack between calls (a double result rides up in $f0, a
#          double argument down in $f12).  A scratch register holds only a
#          working COPY; the named condition steps of skip_blanks and
#          parse_factor are transient temporaries in $t registers.  Every
#          procedure that `jal`s saves $ra; print_double makes none, so it
#          saves only $fp; advance has no locals and makes no `jal`, so it
#          builds no frame.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr     | register | C type  | bytes | role / notes
#  ------------+-----------------+----------+---------+-------+---------------------------
#  cur         | curchar (.data) | —        | int     |   4   | lookahead char (-1 at EOF)
#  had_error   | errflag (.data) | —        | int     |   4   | set when the current line fails to parse
#  errMsg      | errMsg (.data)  | —        | char[6] |   6   | the string literal "error"
#  nanMsg      | nanMsg (.data)  | —        | char[4] |   4   | the string literal "nan"
#  infMsg      | infMsg (.data)  | —        | char[4] |   4   | the string literal "inf"
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: lang/calc/calc-sdt.input
#  stdout:
#  | 11.500000
#  | 14
#  | -2
#  | 2.500000
#  | -10
#  | error

        .data
curchar:    .word 0
errflag:    .word 0
errMsg:     .asciiz "error"
nanMsg:     .asciiz "nan"
infMsg:     .asciiz "inf"

        .text
        .globl main
# int my_main(int argc, char** argv)
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register    | C type    | bytes | role / notes
#  ------------+-------------+-------------+-----------+-------+---------------------------
#  argc        | —           | $a0         | int       |   4   | unused ((void)argc)
#  argv        | —           | $a1         | char **   |   4   | unused ((void)argv)
#  value       | -16($fp)    | $f12 (copy) | double    |   8   | the line's value, printed
#  (saved $ra) | -4($fp)     | —           | code addr |   4   | jal advance / skip_blanks / parse_expr / print_double
#  (saved $fp) | -8($fp)     | —           | frame ptr |   4   | caller's frame pointer
main:
        # prologue: main's 16-byte frame (main makes a jal, so it saves $ra)
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16

        jal  advance                 # advance();  prime the first lookahead
main_loop:
        lw   $t0, curchar            # -.  while (cur != -1)
        li   $t1, -1                 #  |
        beq  $t0, $t1, main_done     # -'  (leave the loop at EOF)
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == '\n')  (a blank line)
        li   $t1, 10                 #  |
        bne  $t0, $t1, ml_not_blank  # -'
        jal  advance                 # advance();
        j    main_loop               # continue;
ml_not_blank:
        lw   $t0, curchar            # -.  if (cur == -1)
        li   $t1, -1                 #  |
        beq  $t0, $t1, main_done     # -'  break;
        sw   $zero, errflag          # had_error = 0;
        jal  parse_expr              # -.  value = parse_expr();
        sdc1 $f0, -16($fp)           # -'
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur != '\n' && cur != -1)
        li   $t1, 10                 #  |
        beq  $t0, $t1, ml_check      #  |  (cur == '\n': no garbage)
        li   $t1, -1                 #  |
        beq  $t0, $t1, ml_check      # -'  (cur == -1: no garbage)
        li   $t2, 1                  # -.  had_error = 1;
        sw   $t2, errflag            # -'  trailing garbage after an expr
ml_check:
        lw   $t0, errflag            # -.  if (had_error)
        beqz $t0, ml_print           # -'  (else: print the value)
        li   $v0, 4                  # -.  print_string("error");
        la   $a0, errMsg             #  |
        syscall                      # -'
ml_recover:
        lw   $t0, curchar            # -.  while (cur != '\n' && cur != -1)
        li   $t1, 10                 #  |
        beq  $t0, $t1, ml_eol        #  |  (leave at '\n')
        li   $t1, -1                 #  |
        beq  $t0, $t1, ml_eol        # -'  (leave at EOF)
        jal  advance                 # advance();  discard the bad line's rest
        j    ml_recover
ml_print:
        ldc1 $f12, -16($fp)          # -.  else print_double(value);
        jal  print_double            # -'
ml_eol:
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
        addiu $sp, $sp, 16           #  |  pop the frame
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

# static void skip_blanks(void)
#
#  SYMBOL TABLE (routine: skip_blanks)
#
#  C variable   | memory addr | register   | C type    | bytes | role / notes
#  -------------+-------------+------------+-----------+-------+---------------------------
#  is_space     | —           | $t1        | int       |   4   | cur == ' '
#  is_tab       | —           | $t2        | int       |   4   | cur == '\t'
#  is_return    | —           | $t3        | int       |   4   | cur == '\r'
#  space_or_tab | —           | $t4        | int       |   4   | is_space or is_tab
#  is_blank     | —           | $t5        | int       |   4   | space_or_tab or is_return
#  (saved $ra)  | -4($fp)     | —          | code addr |   4   | jal advance
#  (saved $fp)  | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  Skips ' ', '\t' and '\r' WITHIN a line (not '\n', which ends an
#  expression).  Each named condition step is used once, right after it is
#  made, so it is a transient temporary in a $t register; $t0 holds one copy
#  of cur for all three tests.
skip_blanks:
        # prologue: skip_blanks' 8-byte frame
        addiu $sp, $sp, -8
        sw   $ra, 4($sp)             # -> -4($fp)
        sw   $fp, 0($sp)             # -> -8($fp)
        addiu $fp, $sp, 8

sb_loop:                             # while (1)
        lw   $t0, curchar            # -.  is_space = cur == ' ';
        seq  $t1, $t0, ' '           # -'
        seq  $t2, $t0, 9             # is_tab = cur == '\t';
        seq  $t3, $t0, 13            # is_return = cur == '\r';
        or   $t4, $t1, $t2           # space_or_tab = is_space || is_tab;
        or   $t5, $t4, $t3           # is_blank = space_or_tab || is_return;
        beqz $t5, sb_done            # if (!is_blank) break;
        jal  advance                 # advance();
        j    sb_loop
sb_done:
        lw   $ra, -4($fp)            # -.  return;  (restore $ra and the
        lw   $fp, -8($fp)            #  |  caller's $fp, pop the frame,
        addiu $sp, $sp, 8            #  |  jump back)
        jr   $ra                     # -'


# static void print_double(double value)
#
#  SYMBOL TABLE (routine: print_double)
#
#  C variable   | memory addr | register   | C type    | bytes | role / notes
#  -------------+-------------+------------+-----------+-------+---------------------------
#  value        | -16($fp)    | $f12, $f0  | double    |   8   | the number to print (arrives in $f12)
#  fraction     | -24($fp)    | $f0 (copy) | double    |   8   | what is left after the printed digits
#  doubled      | -32($fp)    | $f4 (copy) | double    |   8   | value + value (the inf test)
#  integer_part | -36($fp)    | $t0 (copy) | int       |   4   | (int)value, printed first
#  i            | -40($fp)    | $t0 (copy) | int       |   4   | fractional-digit index
#  digit        | -44($fp)    | $t0 (copy) | int       |   4   | (int)fraction, printed as '0' + digit
#  (saved $fp)  | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  A fixed, deterministic format (the same printer as rpn.asm and
#  calc-6-float.asm): nan -> "nan"; the sign; inf -> "inf"; else the integer
#  part and, if a fraction remains, '.' + FRAC_DIGITS (6) truncated digits.
#  $t0 holds integer_part, i and digit at different moments.  print_double
#  makes no `jal`, so it saves only $fp; -8($fp) and -48($fp) are padding
#  that keeps each double 8-aligned.
print_double:
        # prologue: print_double's 48-byte frame
        addiu $sp, $sp, -48
        sw   $fp, 44($sp)            # -> -4($fp)
        addiu $fp, $sp, 48
        sdc1 $f12, -16($fp)          # value (arrives in $f12)

        ldc1 $f0, -16($fp)           # -.  if (value != value)
        c.eq.d $f0, $f0              #  |  nan is the only value != itself
        bc1t pd_not_nan              # -'
        li   $v0, 4                  # -.  print_string("nan");
        la   $a0, nanMsg             #  |
        syscall                      # -'
        j    pd_return               # return;
pd_not_nan:
        ldc1 $f0, -16($fp)           # -.  if (value < 0.0)
        mtc1 $zero, $f2              #  |
        cvt.d.w $f2, $f2             #  |  0.0
        c.lt.d $f0, $f2              #  |
        bc1f pd_nonneg               # -'
        li   $v0, 11                 # -.  print_char('-');
        li   $a0, '-'                #  |
        syscall                      # -'
        ldc1 $f0, -16($fp)           # -.  value = -value;
        neg.d $f0, $f0               #  |
        sdc1 $f0, -16($fp)           # -'
pd_nonneg:
        ldc1 $f0, -16($fp)           # -.  doubled = value + value;
        add.d $f0, $f0, $f0          #  |
        sdc1 $f0, -32($fp)           # -'
        ldc1 $f0, -16($fp)           # -.  if (value != 0.0 && doubled == value)
        mtc1 $zero, $f2              #  |
        cvt.d.w $f2, $f2             #  |  0.0
        c.eq.d $f0, $f2              #  |
        bc1t pd_finite               #  |  (value == 0.0: finite)
        ldc1 $f4, -32($fp)           #  |
        c.eq.d $f4, $f0              #  |
        bc1f pd_finite               # -'  (doubled != value: finite)
        li   $v0, 4                  # -.  print_string("inf");
        la   $a0, infMsg             #  |
        syscall                      # -'
        j    pd_return               # return;
pd_finite:
        ldc1 $f0, -16($fp)           # -.  integer_part = (int)value;
        trunc.w.d $f4, $f0           #  |
        mfc1 $t0, $f4                #  |
        sw   $t0, -36($fp)           # -'
        ldc1 $f0, -16($fp)           # -.  fraction = value -
        lw   $t0, -36($fp)           #  |      (double)integer_part;
        mtc1 $t0, $f4                #  |
        cvt.d.w $f4, $f4             #  |  (double)integer_part
        sub.d $f0, $f0, $f4          #  |
        sdc1 $f0, -24($fp)           # -'
        lw   $a0, -36($fp)           # -.  print_int(integer_part);
        li   $v0, 1                  #  |
        syscall                      # -'
        ldc1 $f0, -24($fp)           # -.  if (fraction == 0.0)
        mtc1 $zero, $f2              #  |
        cvt.d.w $f2, $f2             #  |  0.0
        c.eq.d $f0, $f2              #  |
        bc1t pd_return               # -'  return;  (an integral value)
        li   $v0, 11                 # -.  print_char('.');
        li   $a0, '.'                #  |
        syscall                      # -'
        sw   $zero, -40($fp)         # i = 0
pd_frac_loop:
        lw   $t0, -40($fp)           # -.  for (i = 0; i < FRAC_DIGITS; i++)
        li   $t1, 6                  #  |  FRAC_DIGITS
        bge  $t0, $t1, pd_return     # -'  (leave the loop when i >= 6)
        ldc1 $f0, -24($fp)           # -.  fraction *= 10.0;
        li   $t1, 10                 #  |
        mtc1 $t1, $f2                #  |
        cvt.d.w $f2, $f2             #  |  10.0
        mul.d $f0, $f0, $f2          #  |
        sdc1 $f0, -24($fp)           # -'
        ldc1 $f0, -24($fp)           # -.  digit = (int)fraction;
        trunc.w.d $f4, $f0           #  |
        mfc1 $t0, $f4                #  |
        sw   $t0, -44($fp)           # -'
        lw   $t0, -44($fp)           # -.  print_char((char)('0' + digit));
        addi $a0, $t0, 48            #  |
        li   $v0, 11                 #  |
        syscall                      # -'
        ldc1 $f0, -24($fp)           # -.  fraction -= (double)digit;
        lw   $t0, -44($fp)           #  |
        mtc1 $t0, $f4                #  |
        cvt.d.w $f4, $f4             #  |  (double)digit
        sub.d $f0, $f0, $f4          #  |
        sdc1 $f0, -24($fp)           # -'
        lw   $t0, -40($fp)           # -.  i++
        addi $t0, $t0, 1             #  |
        sw   $t0, -40($fp)           # -'
        j    pd_frac_loop
pd_return:
        lw   $fp, -4($fp)            # -.  return;  (restore caller's $fp,
        addiu $sp, $sp, 48           #  |  pop the frame, jump back)
        jr   $ra                     # -'


# static double parse_factor(void)
#
#  SYMBOL TABLE (routine: parse_factor)
#
#  C variable        | memory addr | register   | C type    | bytes | role / notes
#  ------------------+-------------+------------+-----------+-------+---------------------------
#  at_least_zero     | —           | $t1        | int       |   4   | cur >= '0'
#  at_most_nine      | —           | $t2        | int       |   4   | cur <= '9'
#  is_digit          | —           | $t3        | int       |   4   | at_least_zero and at_most_nine
#  is_point          | —           | $t4        | int       |   4   | cur == '.'
#  starts_number     | —           | $t5        | int       |   4   | is_digit or is_point
#  value             | -16($fp)    | $f0 (copy) | double    |   8   | the parenthesised or scaled value
#  mantissa          | -24($fp)    | $f0 (copy) | double    |   8   | every digit read, as one whole number
#  fractional_digits | -28($fp)    | $t1 (copy) | int       |   4   | digits read after the '.'
#  seen_digit        | -32($fp)    | $t0 (copy) | int       |   4   | 1 once any digit is read
#  i                 | -36($fp)    | $t0 (copy) | int       |   4   | scaling-loop index
#  (-result)         | —           | $f0        | double    |   8   | transient -parse_factor()
#  (saved $ra)       | -4($fp)     | —          | code addr |   4   | jal skip_blanks / advance / parse_expr / parse_factor
#  (saved $fp)       | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  factor: NUMBER, '-' factor (recursing into itself), or '(' expr ')'
#  (recursing into parse_expr).  NUMBER is DIGITS with an optional
#  '.'-fraction (a lone '.' is an error): every digit goes into mantissa,
#  then value is mantissa divided by 10 once per fractional digit.  Any
#  other character sets had_error and returns 0.0.  The five named
#  condition steps are transient temporaries in $t1..$t5.  Returns in $f0;
#  -40($fp) is padding that keeps the frame a multiple of 8.
parse_factor:
        # prologue: parse_factor's 40-byte frame
        addiu $sp, $sp, -40
        sw   $ra, 36($sp)            # -> -4($fp)
        sw   $fp, 32($sp)            # -> -8($fp)
        addiu $fp, $sp, 40

        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == '-')
        li   $t1, '-'                #  |  unary minus
        bne  $t0, $t1, pf_not_neg    # -'
        jal  advance                 # advance();
        jal  parse_factor            # -.  return -parse_factor();
        neg.d $f0, $f0               #  |  additive inverse, transient in $f0
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 40           #  |  pop the frame
        jr   $ra                     # -'
pf_not_neg:
        lw   $t0, curchar            # -.  if (cur == '(')
        li   $t1, '('                #  |
        bne  $t0, $t1, pf_not_paren  # -'
        jal  advance                 # advance();  consume '('
        jal  parse_expr              # -.  value = parse_expr();
        sdc1 $f0, -16($fp)           # -'
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == ')')
        li   $t1, ')'                #  |
        bne  $t0, $t1, pf_paren_err  # -'
        jal  advance                 # advance();  consume ')'
        j    pf_paren_ret            # (skip the else)
pf_paren_err:
        li   $t0, 1                  # -.  else had_error = 1;
        sw   $t0, errflag            # -'  unbalanced parenthesis
pf_paren_ret:
        ldc1 $f0, -16($fp)           # -.  return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 40           #  |  pop the frame
        jr   $ra                     # -'
pf_not_paren:
        lw   $t0, curchar            # -.  at_least_zero = cur >= '0';
        sge  $t1, $t0, '0'           # -'
        sle  $t2, $t0, '9'           # at_most_nine = cur <= '9';
        # is_digit = at_least_zero && at_most_nine;
        and  $t3, $t1, $t2           # is_digit
        seq  $t4, $t0, '.'           # is_point = cur == '.';
        or   $t5, $t3, $t4           # starts_number = is_digit || is_point;
        beqz $t5, pf_bad             # if (starts_number)  (else: pf_bad)
        mtc1 $zero, $f0              # -.  mantissa = 0.0;
        cvt.d.w $f0, $f0             #  |
        sdc1 $f0, -24($fp)           # -'
        sw   $zero, -28($fp)         # fractional_digits = 0;
        sw   $zero, -32($fp)         # seen_digit = 0;
pfn_int:
        lw   $t0, curchar            # -.  while (cur >= '0' && cur <= '9')
        li   $t1, '0'                #  |
        blt  $t0, $t1, pfn_after_int #  |  (leave when cur < '0')
        li   $t1, '9'                #  |
        bgt  $t0, $t1, pfn_after_int # -'  (leave when cur > '9')
        ldc1 $f0, -24($fp)           # -.  mantissa = mantissa * 10.0 +
        li   $t1, 10                 #  |      (double)(cur - '0');
        mtc1 $t1, $f4                #  |
        cvt.d.w $f4, $f4             #  |  10.0
        mul.d $f0, $f0, $f4          #  |  mantissa * 10.0
        lw   $t0, curchar            #  |
        addi $t0, $t0, -48           #  |  cur - '0'
        mtc1 $t0, $f2                #  |
        cvt.d.w $f2, $f2             #  |  (double)(cur - '0')
        add.d $f0, $f0, $f2          #  |
        sdc1 $f0, -24($fp)           # -'
        li   $t0, 1                  # -.  seen_digit = 1;
        sw   $t0, -32($fp)           # -'
        jal  advance                 # advance();
        j    pfn_int
pfn_after_int:
        lw   $t0, curchar            # -.  if (cur == '.')
        li   $t1, '.'                #  |
        bne  $t0, $t1, pfn_check     # -'
        jal  advance                 # advance();
pfn_frac:
        lw   $t0, curchar            # -.  while (cur >= '0' && cur <= '9')
        li   $t1, '0'                #  |
        blt  $t0, $t1, pfn_check     #  |  (leave when cur < '0')
        li   $t1, '9'                #  |
        bgt  $t0, $t1, pfn_check     # -'  (leave when cur > '9')
        ldc1 $f0, -24($fp)           # -.  mantissa = mantissa * 10.0 +
        li   $t1, 10                 #  |      (double)(cur - '0');
        mtc1 $t1, $f4                #  |
        cvt.d.w $f4, $f4             #  |  10.0
        mul.d $f0, $f0, $f4          #  |  mantissa * 10.0
        lw   $t0, curchar            #  |
        addi $t0, $t0, -48           #  |  cur - '0'
        mtc1 $t0, $f2                #  |
        cvt.d.w $f2, $f2             #  |  (double)(cur - '0')
        add.d $f0, $f0, $f2          #  |
        sdc1 $f0, -24($fp)           # -'
        lw   $t1, -28($fp)           # -.  fractional_digits++;
        addi $t1, $t1, 1             #  |
        sw   $t1, -28($fp)           # -'
        li   $t0, 1                  # -.  seen_digit = 1;
        sw   $t0, -32($fp)           # -'
        jal  advance                 # advance();
        j    pfn_frac
pfn_check:
        lw   $t0, -32($fp)           # -.  if (!seen_digit)
        bnez $t0, pfn_scale          # -'
        li   $t0, 1                  # -.  had_error = 1;
        sw   $t0, errflag            # -'  a lone '.' is not a number
        mtc1 $zero, $f0              # -.  return 0.0;
        cvt.d.w $f0, $f0             #  |
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 40           #  |  pop the frame
        jr   $ra                     # -'
pfn_scale:
        ldc1 $f0, -24($fp)           # -.  value = mantissa;
        sdc1 $f0, -16($fp)           # -'
        sw   $zero, -36($fp)         # i = 0
pfn_div:
        lw   $t0, -36($fp)           # -.  for (i = 0; i < fractional_digits;
        lw   $t1, -28($fp)           #  |       i++)
        bge  $t0, $t1, pfn_return    # -'  (leave when i >= fractional_digits)
        ldc1 $f0, -16($fp)           # -.  value = value / 10.0;
        li   $t1, 10                 #  |
        mtc1 $t1, $f4                #  |
        cvt.d.w $f4, $f4             #  |  10.0
        div.d $f0, $f0, $f4          #  |
        sdc1 $f0, -16($fp)           # -'
        lw   $t0, -36($fp)           # -.  i++
        addi $t0, $t0, 1             #  |
        sw   $t0, -36($fp)           # -'
        j    pfn_div
pfn_return:
        ldc1 $f0, -16($fp)           # -.  return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 40           #  |  pop the frame
        jr   $ra                     # -'
pf_bad:
        li   $t0, 1                  # -.  had_error = 1;
        sw   $t0, errflag            # -'  not a factor's first character
        mtc1 $zero, $f0              # -.  return 0.0;
        cvt.d.w $f0, $f0             #  |
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 40           #  |  pop the frame
        jr   $ra                     # -'


# static double parse_term(void)
#
#  SYMBOL TABLE (routine: parse_term)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  value       | -16($fp)    | $f2 (copy) | double    |   8   | running value, folded left to right
#  (rhs)       | —           | $f0        | double    |   8   | transient operand from parse_factor
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal parse_factor / skip_blanks / advance
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  term: factor, then any run of '*'/'/' factor, folded left to right.
#  Returns in $f0.  -12($fp) is padding that keeps value 8-aligned.
parse_term:
        # prologue: parse_term's 16-byte frame
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16

        jal  parse_factor            # -.  double value = parse_factor();
        sdc1 $f0, -16($fp)           # -'
pt_loop:
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == '*')
        li   $t1, '*'                #  |
        bne  $t0, $t1, pt_not_mul    # -'
        jal  advance                 # advance();
        jal  parse_factor            # -.  value = value * parse_factor();
        ldc1 $f2, -16($fp)           #  |
        mul.d $f0, $f2, $f0          #  |
        sdc1 $f0, -16($fp)           # -'
        j    pt_loop
pt_not_mul:
        lw   $t0, curchar            # -.  else if (cur == '/')
        li   $t1, '/'                #  |
        bne  $t0, $t1, pt_return     # -'
        jal  advance                 # advance();
        jal  parse_factor            # -.  value = value / parse_factor();
        ldc1 $f2, -16($fp)           #  |
        div.d $f0, $f2, $f0          #  |
        sdc1 $f0, -16($fp)           # -'
        j    pt_loop
pt_return:
        ldc1 $f0, -16($fp)           # -.  else return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# static double parse_expr(void)
#
#  SYMBOL TABLE (routine: parse_expr)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  value       | -16($fp)    | $f2 (copy) | double    |   8   | running value, folded left to right
#  (rhs)       | —           | $f0        | double    |   8   | transient operand from parse_term
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal parse_term / skip_blanks / advance
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  expr: term, then any run of '+'/'-' term, folded left to right.
#  Returns in $f0.  -12($fp) is padding that keeps value 8-aligned.
parse_expr:
        # prologue: parse_expr's 16-byte frame
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16

        jal  parse_term              # -.  double value = parse_term();
        sdc1 $f0, -16($fp)           # -'
pe_loop:
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == '+')
        li   $t1, '+'                #  |
        bne  $t0, $t1, pe_not_add    # -'
        jal  advance                 # advance();
        jal  parse_term              # -.  value = value + parse_term();
        ldc1 $f2, -16($fp)           #  |
        add.d $f0, $f2, $f0          #  |
        sdc1 $f0, -16($fp)           # -'
        j    pe_loop
pe_not_add:
        lw   $t0, curchar            # -.  else if (cur == '-')
        li   $t1, '-'                #  |
        bne  $t0, $t1, pe_return     # -'
        jal  advance                 # advance();
        jal  parse_term              # -.  value = value - parse_term();
        ldc1 $f2, -16($fp)           #  |
        sub.d $f0, $f2, $f0          #  |
        sdc1 $f0, -16($fp)           # -'
        j    pe_loop
pe_return:
        ldc1 $f0, -16($fp)           # -.  else return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'
