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


# C source — see calc-eval-test.c

# Invocation (no input; runs the test battery):
#   spimulator -f calc-eval-test.asm   ->  "<expr> => <result>" per case

# PURPOSE:  Unit tests for the I/O-separated calculator core.  Because the parser
#           walks a .data CHARACTER BUFFER (advance reads `cursor`, not stdin), it
#           can be driven by a table of hardcoded expression strings with no I/O.
#           main loops the `cases` table, printing "<expr> => <result>" for each.
#
#           ONE PROCEDURE PER C FUNCTION: each C function (advance,
#           skip_blanks, print_double, parse_factor, parse_term, parse_expr,
#           eval, my_main) is the procedure of the same name below, reached by
#           `jal`; my_main is main, and eval takes the case string in $a0.
#           Each has its own SYMBOL TABLE; the C globals have the global one.
#           A bracket in the comment column (-. | -') joins the instructions of
#           one C statement, its C on the first line.
#
#           STACK-VISIBLE STYLE: `cursor`, `cur`, `had_error` and the case table
#           are C `static` GLOBALS in .data.  main homes its C locals —
#           case_count, i and value — at -12, -16 and -24($fp); a scratch
#           register holds only a working COPY.  The eval core (eval, advance,
#           skip_blanks, parse_*, print_double) is calc-eval.asm's, verbatim:
#           the parse routines keep their running DOUBLE at the 8-aligned slot
#           -16($fp).  Every routine that `jal`s saves $ra.
#           Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr           | register | C type          | bytes | role / notes
#  ------------+-----------------------+----------+-----------------+-------+---------------------------
#  cursor      | cursor (.data)        | —        | const char *    |   4   | read position within the expression buffer
#  cur         | curchar (.data)       | —        | int             |   4   | lookahead character (-1 at end of the buffer)
#  had_error   | errflag (.data)       | —        | int             |   4   | set when the expression fails to parse
#  cases[]     | cases (.data)         | —        | const char *[8] |  32   | the test battery: one string pointer per case
#  "2+3" ...   | case* (.data)         | —        | char[]          |   —   | the eight case strings cases[] points at
#  " => "      | arrow (.data)         | —        | char[5]         |   5   | string literal printed after each case
#  "error"     | errMsg (.data)        | —        | char[6]         |   6   | string literal main prints for a bad case
#  "nan"/"inf" | nanMsg/infMsg (.data) | —        | char[4] each    |   8   | string literals print_double prints
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | unused ((void)argc)
#  argv        | —           | $a1        | char **   |   4   | unused ((void)argv)
#  case_count  | -12($fp)    | $t1 (copy) | int       |   4   | sizeof(cases) / sizeof(cases[0]) = 8
#  i           | -16($fp)    | $t0 (copy) | int       |   4   | case index
#  value       | -24($fp)    | $f0 (copy) | double    |   8   | eval's result, held across the prints
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into the runtime
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  args:
#  stdout:
#  | 2+3 => 5
#  | 10/4 => 2.500000
#  | (3+4)*2-10/4 => 11.500000
#  | -5+3 => -2
#  | 3*-2 => -6
#  | 2 + 3 * 4 => 14
#  | .5*2 => 1
#  | (2+3 => error

        .data
cursor:     .word 0
curchar:    .word 0
errflag:    .word 0
errMsg:     .asciiz "error"
nanMsg:     .asciiz "nan"
infMsg:     .asciiz "inf"
arrow:      .asciiz " => "
case0:      .asciiz "2+3"
case1:      .asciiz "10/4"
case2:      .asciiz "(3+4)*2-10/4"
case3:      .asciiz "-5+3"
case4:      .asciiz "3*-2"
case5:      .asciiz "2 + 3 * 4"
case6:      .asciiz ".5*2"
case7:      .asciiz "(2+3"
            .align 2
cases:      .word case0, case1, case2, case3, case4, case5, case6, case7

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        # prologue: main's 24-byte frame (main makes a jal, so it saves $ra;
        # value sits at the 8-aligned slot -24($fp), -20($fp) is padding)
        addiu $sp, $sp, -24
        sw   $ra, 20($sp)            # -> -4($fp)
        sw   $fp, 16($sp)            # -> -8($fp)
        addiu $fp, $sp, 24

        li   $t0, 8                  # -.  case_count = (int)(sizeof(cases)
        sw   $t0, -12($fp)           # -'    / sizeof(cases[0]));  (8)
        li   $t0, 0                  # -.  i = 0
        sw   $t0, -16($fp)           # -'
mt_loop:
        lw   $t0, -16($fp)           # -.  for (i = 0; i < case_count; i++)
        lw   $t1, -12($fp)           #  |
        bge  $t0, $t1, mt_done       # -'  (leave the loop when i >= case_count)
        lw   $t0, -16($fp)           # -.  value = eval(cases[i]);
        sll  $t0, $t0, 2             #  |  i * 4
        la   $t1, cases              #  |
        add  $t1, $t1, $t0           #  |  &cases[i]
        lw   $a0, 0($t1)             #  |  cases[i]
        jal  eval                    #  |
        sdc1 $f0, -24($fp)           # -'
        lw   $t0, -16($fp)           # -.  print_string(cases[i]);
        sll  $t0, $t0, 2             #  |  i * 4
        la   $t1, cases              #  |
        add  $t1, $t1, $t0           #  |  &cases[i]
        lw   $a0, 0($t1)             #  |  cases[i]
        li   $v0, 4                  #  |
        syscall                      # -'
        li   $v0, 4                  # -.  print_string(" => ");
        la   $a0, arrow              #  |
        syscall                      # -'
        lw   $t0, errflag            # -.  if (had_error)
        beqz $t0, mt_print           # -'
        li   $v0, 4                  # -.  print_string("error");
        la   $a0, errMsg             #  |
        syscall                      # -'
        j    mt_eol
mt_print:
        ldc1 $f12, -24($fp)          # -.  print_double(value);
        jal  print_double            # -'
mt_eol:
        li   $v0, 11                 # -.  print_char('\n');
        li   $a0, 10                 #  |
        syscall                      # -'
        lw   $t0, -16($fp)           # -.  i++
        addi $t0, $t0, 1             #  |
        sw   $t0, -16($fp)           # -'
        j    mt_loop
mt_done:
        li   $v0, 0                  # -.  return 0;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


# ======== eval core — calc-eval.asm's eval and parse routines, verbatim ========

# static double eval(const char* expression)
#
#  SYMBOL TABLE (routine: eval)
#
#  C variable  | memory addr | register   | C type       | bytes | role / notes
#  ------------+-------------+------------+--------------+-------+---------------------------
#  expression  | -12($fp)    | $t0 (copy) | const char * |   4   | the NUL-terminated expression (arrives in $a0)
#  value       | -24($fp)    | $f0 (copy) | double       |   8   | parse_expr's result, held across skip_blanks
#  (saved $ra) | -4($fp)     | —          | code addr    |   4   | return into the caller
#  (saved $fp) | -8($fp)     | —          | frame ptr    |   4   | caller's frame pointer
#
#  The pure core under test: resets the globals, primes the lookahead, parses, flags
#  trailing garbage.  Returns the value in $f0.  The 24-byte frame keeps
#  value at an 8-aligned slot (-16($fp) is unused padding).
eval:
        addiu $sp, $sp, -24
        sw   $ra, 20($sp)            # -> -4($fp)
        sw   $fp, 16($sp)            # -> -8($fp)
        addiu $fp, $sp, 24
        sw   $a0, -12($fp)           # expression (arrives in $a0)

        lw   $t0, -12($fp)           # -.  cursor = expression;
        sw   $t0, cursor             # -'
        sw   $zero, errflag          # had_error = 0;
        jal  advance                 # advance();  prime the first lookahead
        jal  parse_expr              # -.  value = parse_expr();
        sdc1 $f0, -24($fp)           # -'
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur != -1)
        li   $t1, -1                 #  |
        beq  $t0, $t1, eval_ret      # -'
        li   $t1, 1                  # -.  had_error = 1;  (trailing garbage
        sw   $t1, errflag            # -'  after a complete expression)
eval_ret:
        ldc1 $f0, -24($fp)           # -.  return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


# static void advance(void)
#
#  SYMBOL TABLE (routine: advance — leaf, register-based)
#
#  C variable  | memory addr | register   | C type       | bytes | role / notes
#  ------------+-------------+------------+--------------+-------+---------------------------
#  (none)      | —           | —          | —            |   —   | no parameters or locals: it moves the globals cursor and cur
#
#  advance makes no `jal` and has no locals, so it builds no frame; $t0
#  holds a copy of cursor, $t1 the byte under it.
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


# static void skip_blanks(void)
#
#  SYMBOL TABLE (routine: skip_blanks)
#
#  C variable   | memory addr | register | C type    | bytes | role / notes
#  -------------+-------------+----------+-----------+-------+---------------------------
#  is_space     | —           | $t1      | int       |   4   | cur == ' '; used once, right after it is made
#  is_tab       | —           | $t2      | int       |   4   | cur == '\t'
#  is_return    | —           | $t3      | int       |   4   | cur == '\r'
#  space_or_tab | —           | $t4      | int       |   4   | is_space || is_tab
#  is_blank     | —           | $t5      | int       |   4   | space_or_tab || is_return; the loop's test
#  (saved $ra)  | -4($fp)     | —        | code addr |   4   | return into the caller
#  (saved $fp)  | -8($fp)     | —        | frame ptr |   4   | caller's frame pointer
#
#  Skips ' ' '\t' '\r' (NOT '\n').  Each condition step is a transient
#  temporary, so it stays in a register; skip_blanks makes a `jal`
#  (advance), so it saves $ra.
skip_blanks:
        addiu $sp, $sp, -8
        sw   $ra, 4($sp)             # -> -4($fp)
        sw   $fp, 0($sp)             # -> -8($fp)
        addiu $fp, $sp, 8
sb_loop:                             # while (1) {
        lw   $t0, curchar            # -.  is_space = cur == ' ';
        seq  $t1, $t0, ' '           # -'
        seq  $t2, $t0, 9             # is_tab = cur == '\t';
        seq  $t3, $t0, 13            # is_return = cur == '\r';
        or   $t4, $t1, $t2           # space_or_tab = is_space || is_tab;
        or   $t5, $t4, $t3           # is_blank = space_or_tab || is_return;
        bnez $t5, sb_adv             # if (!is_blank) break;
        lw   $ra, -4($fp)            # -.  return;  (the break leaves the
        lw   $fp, -8($fp)            #  |  loop and the function)
        addiu $sp, $sp, 8            #  |
        jr   $ra                     # -'
sb_adv:
        jal  advance                 # advance();
        j    sb_loop                 # }


# static double parse_factor(void)
#    factor := NUMBER | '-' factor | '(' expr ')'
#
#  SYMBOL TABLE (routine: parse_factor)
#
#  C variable        | memory addr | register   | C type    | bytes | role / notes
#  ------------------+-------------+------------+-----------+-------+---------------------------
#  value             | -16($fp)    | $f0 (copy) | double    |   8   | '(' expr ')': held across skip_blanks/advance; NUMBER: $f0
#  mantissa          | —           | $f0        | double    |   8   | built digit by digit; advance() touches no FP register
#  fractional_digits | —           | $t2        | int       |   4   | digits after the '.'; advance() touches only $t0/$t1
#  seen_digit        | —           | $t3        | int       |   4   | 1 once a digit has been read
#  i                 | —           | —          | int       |   4   | not kept: the scale loop counts $t2 down instead
#  (saved $ra)       | -4($fp)     | —          | code addr |   4   | return into the caller
#  (saved $fp)       | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  Returns the value in $f0.  $f4 holds the constant 10.0 and $f2 the
#  digit as a double (working registers, not C variables).
parse_factor:
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16
        jal  skip_blanks             # skip_blanks();

        lw   $t0, curchar            # -.  if (cur == '-')
        li   $t1, '-'                #  |  unary minus
        bne  $t0, $t1, pf_not_neg    # -'
        jal  advance                 # advance();
        jal  parse_factor            # -.  return -parse_factor();
        neg.d $f0, $f0               #  |
        j    pf_ret                  # -'
pf_not_neg:
        li   $t1, '('                # -.  if (cur == '(')
        bne  $t0, $t1, pf_not_paren  # -'  parenthesized expr
        jal  advance                 # advance();
        jal  parse_expr              # -.  value = parse_expr();
        sdc1 $f0, -16($fp)           # -'  (held across the ')' handling)
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == ')')
        li   $t1, ')'                #  |
        bne  $t0, $t1, pf_paren_err  # -'
        jal  advance                 # advance();
        ldc1 $f0, -16($fp)           # -.  return value;
        j    pf_ret                  # -'
pf_paren_err:
        li   $t0, 1                  # -.  had_error = 1;
        sw   $t0, errflag            # -'  (unbalanced parenthesis)
        ldc1 $f0, -16($fp)           # -.  return value;
        j    pf_ret                  # -'
pf_not_paren:
        mtc1 $zero, $f0              # -.  mantissa = 0.0;
        cvt.d.w $f0, $f0             # -'
        li   $t1, 10                 # ten = 10.0  (a working constant)
        mtc1 $t1, $f4
        cvt.d.w $f4, $f4
        li   $t2, 0                  # fractional_digits = 0;
        li   $t3, 0                  # seen_digit = 0;
pfn_int:
        lw   $t0, curchar            # -.  while (cur >= '0' && cur <= '9')
        li   $t1, '0'                #  |
        blt  $t0, $t1, pfn_after_int #  |
        li   $t1, '9'                #  |
        bgt  $t0, $t1, pfn_after_int # -'
        # mantissa = mantissa * 10.0 + (double)(cur - '0');
        addi $t0, $t0, -48           # -.  mantissa = mantissa * 10.0 + ...
        mtc1 $t0, $f2                #  |  cur - '0'
        cvt.d.w $f2, $f2             #  |  (double)(cur - '0')
        mul.d $f0, $f0, $f4          #  |  mantissa * 10.0
        add.d $f0, $f0, $f2          # -'
        li   $t3, 1                  # seen_digit = 1;
        jal  advance                 # advance();
        j    pfn_int
pfn_after_int:
        lw   $t0, curchar            # -.  if (cur == '.')
        li   $t1, '.'                #  |
        bne  $t0, $t1, pfn_scale     # -'
        jal  advance                 # advance();
pfn_frac:
        lw   $t0, curchar            # -.  while (cur >= '0' && cur <= '9')
        li   $t1, '0'                #  |
        blt  $t0, $t1, pfn_scale     #  |
        li   $t1, '9'                #  |
        bgt  $t0, $t1, pfn_scale     # -'
        # mantissa = mantissa * 10.0 + (double)(cur - '0');
        addi $t0, $t0, -48           # -.  mantissa = mantissa * 10.0 + ...
        mtc1 $t0, $f2                #  |  cur - '0'
        cvt.d.w $f2, $f2             #  |  (double)(cur - '0')
        mul.d $f0, $f0, $f4          #  |  mantissa * 10.0
        add.d $f0, $f0, $f2          # -'
        addi $t2, $t2, 1             # fractional_digits++;
        li   $t3, 1                  # seen_digit = 1;
        jal  advance                 # advance();
        j    pfn_frac
pfn_scale:
        bnez $t3, pfn_div            # if (!seen_digit)
        li   $t0, 1                  # -.  had_error = 1;
        sw   $t0, errflag            # -'  (a lone '.' is not a number)
        mtc1 $zero, $f0              # -.  return 0.0;
        cvt.d.w $f0, $f0             #  |
        j    pf_ret                  # -'
        # value = mantissa;  (both are $f0)
        # for (i = 0; i < fractional_digits; i++) value = value / 10.0;
pfn_div:
        blez $t2, pf_ret             # (counts fractional_digits down to 0)
        div.d $f0, $f0, $f4          # value = value / 10.0;
        addi $t2, $t2, -1            # (one fewer to go)
        j    pfn_div                 # (then return value;)
pf_ret:
        lw   $ra, -4($fp)            # restore $ra
        lw   $fp, -8($fp)            # restore caller's $fp
        addiu $sp, $sp, 16           # pop the frame
        jr   $ra                     # the value is in $f0


# static double parse_term(void)
#    term := factor (('*' | '/') factor)*
#
#  SYMBOL TABLE (routine: parse_term)
#
#  C variable  | memory addr | register        | C type    | bytes | role / notes
#  ------------+-------------+-----------------+-----------+-------+---------------------------
#  value       | -16($fp)    | $f0, $f2 (copy) | double    |   8   | the running product/quotient (8 bytes, sdc1/ldc1)
#  (saved $ra) | -4($fp)     | —               | code addr |   4   | return into the caller
#  (saved $fp) | -8($fp)     | —               | frame ptr |   4   | caller's frame pointer
parse_term:
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16
        jal  parse_factor            # -.  double value = parse_factor();
        sdc1 $f0, -16($fp)           # -'
pt_loop:                             # while (true) {
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == '*')
        li   $t1, '*'                #  |
        beq  $t0, $t1, pt_mul        # -'
        li   $t1, '/'                # -.  else if (cur == '/')
        beq  $t0, $t1, pt_div        # -'
        ldc1 $f0, -16($fp)           # -.  else return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'
pt_mul:
        jal  advance                 # advance();
        jal  parse_factor            # -.  value = value * parse_factor();
        ldc1 $f2, -16($fp)           #  |  value
        mul.d $f0, $f2, $f0          #  |
        sdc1 $f0, -16($fp)           # -'
        j    pt_loop                 # }
pt_div:
        jal  advance                 # advance();
        jal  parse_factor            # -.  value = value / parse_factor();
        ldc1 $f2, -16($fp)           #  |  value
        div.d $f0, $f2, $f0          #  |
        sdc1 $f0, -16($fp)           # -'
        j    pt_loop                 # }


# static double parse_expr(void)
#    expr := term (('+' | '-') term)*
#
#  SYMBOL TABLE (routine: parse_expr)
#
#  C variable  | memory addr | register        | C type    | bytes | role / notes
#  ------------+-------------+-----------------+-----------+-------+---------------------------
#  value       | -16($fp)    | $f0, $f2 (copy) | double    |   8   | the running sum/difference (8 bytes, sdc1/ldc1)
#  (saved $ra) | -4($fp)     | —               | code addr |   4   | return into the caller
#  (saved $fp) | -8($fp)     | —               | frame ptr |   4   | caller's frame pointer
parse_expr:
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16
        jal  parse_term              # -.  double value = parse_term();
        sdc1 $f0, -16($fp)           # -'
pe_loop:                             # while (true) {
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == '+')
        li   $t1, '+'                #  |
        beq  $t0, $t1, pe_add        # -'
        li   $t1, '-'                # -.  else if (cur == '-')
        beq  $t0, $t1, pe_sub        # -'
        ldc1 $f0, -16($fp)           # -.  else return value;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'
pe_add:
        jal  advance                 # advance();
        jal  parse_term              # -.  value = value + parse_term();
        ldc1 $f2, -16($fp)           #  |  value
        add.d $f0, $f2, $f0          #  |
        sdc1 $f0, -16($fp)           # -'
        j    pe_loop                 # }
pe_sub:
        jal  advance                 # advance();
        jal  parse_term              # -.  value = value - parse_term();
        ldc1 $f2, -16($fp)           #  |  value
        sub.d $f0, $f2, $f0          #  |
        sdc1 $f0, -16($fp)           # -'
        j    pe_loop                 # }


# static void print_double(double value)
#
#  SYMBOL TABLE (routine: print_double — leaf helper, register-based)
#
#  C variable   | memory addr | register  | C type | bytes | role / notes
#  -------------+-------------+-----------+--------+-------+---------------------------
#  value        | —           | $f12      | double |   8   | the number to print (arrives in $f12)
#  doubled      | —           | $f16      | double |   8   | value + value (the inf test)
#  integer_part | —           | $f4, $t0  | int    |   4   | trunc(value)
#  fraction     | —           | $f12      | double |   8   | value - integer_part, reuses value's register
#  i            | —           | $t2       | int    |   4   | counts FRAC_DIGITS (6) down to 0
#  digit        | —           | $f4, $t0  | int    |   4   | trunc(fraction)
#
#  The shared display helper (see rpn.asm): nan -> "nan"; sign; inf ->
#  "inf"; else the integer part, and if a fraction remains, '.' + 6
#  truncated fractional digits.  It makes no `jal` and builds no frame;
#  $f14 holds 0.0, $f18 holds 10.0 and $f6 a (double) copy (working
#  registers, not C variables).
print_double:
        c.eq.d $f12, $f12            # -.  if (value != value)
        bc1t pd_not_nan              # -'  (nan is the only value != itself)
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
        c.eq.d $f16, $f12            # -.  if (value != 0.0 && doubled == value)
        bc1f pd_finite               #  |  doubled == value ?
        c.eq.d $f12, $f14            #  |
        bc1t pd_finite               # -'  0 is finite (prints "0")
        li   $v0, 4                  # -.  print_string("inf");
        la   $a0, infMsg             #  |
        syscall                      # -'
        jr   $ra                     # return;
pd_finite:
        li   $t1, 10                 # ten = 10.0  (a working constant)
        mtc1 $t1, $f18
        cvt.d.w $f18, $f18
        trunc.w.d $f4, $f12          # -.  integer_part = (int)value;
        mfc1 $t0, $f4                # -'
        move $a0, $t0                # -.  print_int(integer_part);
        li   $v0, 1                  #  |
        syscall                      # -'
        cvt.d.w $f6, $f4             # -.  fraction = value - integer_part;
        sub.d $f12, $f12, $f6        # -'  (as a double; in $f12)
        c.eq.d $f12, $f14            # -.  if (fraction == 0.0) return;
        bc1t pd_done                 # -'
        li   $v0, 11                 # -.  print_char('.');
        li   $a0, '.'                #  |
        syscall                      # -'
        li   $t2, 6                  # i = 0;  ($t2 counts FRAC_DIGITS down)
pd_frac_loop:
        blez $t2, pd_done            # for (i = 0; i < FRAC_DIGITS; i++)
        mul.d $f12, $f12, $f18       # fraction *= 10.0;
        trunc.w.d $f4, $f12          # -.  digit = (int)fraction;
        mfc1 $t0, $f4                # -'
        addi $a0, $t0, 48            # -.  print_char((char)('0' + digit));
        li   $v0, 11                 #  |
        syscall                      # -'
        cvt.d.w $f6, $f4             # -.  fraction -= (double)digit;
        sub.d $f12, $f12, $f6        # -'
        addi $t2, $t2, -1            # i++  (one fewer digit to go)
        j    pd_frac_loop
pd_done:
        jr   $ra                     # return;
