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


# C source — see calc-tree.c


# Invocations (one infix expression per line on stdin):
#   echo '(3 + 4) * 2 - 10 / 4' | spimulator -f calc-tree.asm   ->  11.500000
#   echo '2 + 3 * 4'           | spimulator -f calc-tree.asm   ->  14
#   echo '-5 + 3'              | spimulator -f calc-tree.asm   ->  -2


#PURPOSE:  The tree-building companion to calc-sdt: the SAME infix calculator
#          and grammar, but the parser BUILDS AN AST and a SEPARATE recursive
#          walker (eval) evaluates it.  Output is byte-identical to calc-sdt.
#            expr   := term   (('+'|'-') term)*
#            term   := factor (('*'|'/') factor)*
#            factor := NUMBER | '-' factor | '(' expr ')'
#
#          ONE PROCEDURE PER C FUNCTION: each C function (advance,
#          skip_blanks, new_node, make_num, make_neg, make_binop,
#          print_double, parse_factor, parse_term, parse_expr, eval, my_main)
#          is the procedure of the same name below, reached by `jal`; my_main
#          is main.  The node constructors take their arguments as the C
#          does: make_num's double in $f12, make_neg's child in $a0,
#          make_binop's operator/left/right in $a0/$a1/$a2.  Each has its own
#          SYMBOL TABLE; the C globals have the global one.  A bracket in the
#          comment column (-. | -') joins the instructions of one C statement,
#          its C on the first line.
#
#          STACK-VISIBLE STYLE: `cur` and `had_error` are C `static` GLOBALS in
#          .data.  Every C local a routine must hold across a call lives in
#          its own frame at a fixed -N($fp) slot: the parser holds Node
#          POINTERS (words) — the subtree in parse_factor, the left operand
#          `node` in parse_term/parse_expr — main holds the finished tree
#          pointer, the constructors hold their parameters and the new node,
#          and eval holds the left operand (a DOUBLE) at an 8-aligned slot
#          while it recurses into the right child.  A scratch register holds
#          only a working COPY.  Nodes themselves live in the sbrk heap
#          (new_node is a leaf allocator).  Every frame is a multiple of 8
#          bytes, so each 8-aligned double slot stays aligned.  Every routine
#          that `jal`s saves $ra.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  Node layout (24 bytes, from new_node): 0 kind (0=NUM,1=BINOP,2=NEG);
#  4 op; 8 value (double); 16 left (Node*); 20 right (Node*).
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr           | register | C type       | bytes | role / notes
#  ------------+-----------------------+----------+--------------+-------+---------------------------
#  cur         | curchar (.data)       | —        | int          |   4   | current lookahead character (-1 at EOF)
#  had_error   | errflag (.data)       | —        | int          |   4   | set when the current line fails to parse
#  "error"     | errMsg (.data)        | —        | char[6]      |   6   | string literal main prints for a bad line
#  "nan"/"inf" | nanMsg/infMsg (.data) | —        | char[4] each |   8   | string literals print_double prints
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | unused ((void)argc)
#  argv        | —           | $a1        | char **   |   4   | unused ((void)argv)
#  tree        | -12($fp)    | $a0 (copy) | Node *    |   4   | the line's AST, held across skip_blanks (its jal clobbers $v0)
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into the runtime
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  (shares calc-sdt's input + golden — the AST version must match calc-sdt)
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
        beq  $t0, $t1, main_done     # -'
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == '\n')  (blank line)
        li   $t1, 10                 #  |
        bne  $t0, $t1, ml_not_blank  # -'
        jal  advance                 # advance();
        j    main_loop               # continue;
ml_not_blank:
        li   $t1, -1                 # -.  if (cur == -1) break;
        beq  $t0, $t1, main_done     # -'

        sw   $zero, errflag          # had_error = 0;
        jal  parse_expr              # -.  tree = parse_expr();
        sw   $v0, -12($fp)           # -'
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur != '\n' && cur != -1)
        li   $t1, 10                 #  |
        beq  $t0, $t1, ml_check      #  |
        li   $t1, -1                 #  |
        beq  $t0, $t1, ml_check      # -'
        li   $t2, 1                  # -.  had_error = 1;  (trailing garbage
        sw   $t2, errflag            # -'  after a complete expression)
ml_check:
        lw   $t0, errflag            # -.  if (had_error)
        beqz $t0, ml_print           # -'
        li   $v0, 4                  # -.  print_string("error");
        la   $a0, errMsg             #  |
        syscall                      # -'
ml_recover:                          # discard the rest of the bad line
        lw   $t0, curchar            # -.  while (cur != '\n' && cur != -1)
        li   $t1, 10                 #  |
        beq  $t0, $t1, ml_eol        #  |
        li   $t1, -1                 #  |
        beq  $t0, $t1, ml_eol        # -'
        jal  advance                 # advance();
        j    ml_recover
ml_print:
        lw   $a0, -12($fp)           # -.  print_double(eval(tree));
        jal  eval                    #  |
        mov.d $f12, $f0              #  |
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
#  (none)      | —           | —        | —      |   —   | no parameters or locals: it sets the global cur
#
#  advance makes no `jal` (read_char is a syscall) and has no locals, so
#  it builds no frame.
advance:
        li   $v0, 12                 # -.  cur = read_char();
        syscall                      #  |
        sw   $v0, curchar            # -'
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


# static Node* new_node(void)
#
#  SYMBOL TABLE (routine: new_node — leaf, register-based)
#
#  C variable  | memory addr | register | C type | bytes | role / notes
#  ------------+-------------+----------+--------+-------+---------------------------
#  n           | —           | $v0      | Node * |   4   | the new node: the old program break
#
#  Bump-allocates one 24-byte node with one sbrk (syscall 9: $a0 = bytes
#  to add, $v0 = the OLD break).  A leaf (only a syscall); the returned
#  base is 8-aligned.
new_node:
        li   $a0, 24                 # -.  Node* n = (Node*)os_brk(0);
        li   $v0, 9                  #  |  os_brk((char*)n + sizeof(Node));
        syscall                      # -'  (one sbrk(24); $v0 = n)
        jr   $ra                     # return n;


# static Node* make_num(double value)
#
#  SYMBOL TABLE (routine: make_num)
#
#  C variable  | memory addr | register    | C type    | bytes | role / notes
#  ------------+-------------+-------------+-----------+-------+---------------------------
#  value       | -24($fp)    | $f12, $f0   | double    |   8   | the literal's value (arrives in $f12)
#  n           | -12($fp)    | $t0 (copy)  | Node *    |   4   | the new NUM node
#  (saved $ra) | -4($fp)     | —           | code addr |   4   | return into parse_factor
#  (saved $fp) | -8($fp)     | —           | frame ptr |   4   | caller's frame pointer
#
#  The 24-byte frame keeps value at an 8-aligned slot (-16($fp) is unused
#  padding).  Returns the node in $v0.
make_num:
        addiu $sp, $sp, -24
        sw   $ra, 20($sp)            # -> -4($fp)
        sw   $fp, 16($sp)            # -> -8($fp)
        addiu $fp, $sp, 24
        sdc1 $f12, -24($fp)          # value (arrives in $f12)

        jal  new_node                # -.  Node* n = new_node();
        sw   $v0, -12($fp)           # -'
        lw   $t0, -12($fp)           # -.  n->kind = NODE_NUM;
        sw   $zero, 0($t0)           # -'  (NODE_NUM is 0)
        lw   $t0, -12($fp)           # -.  n->value = value;
        ldc1 $f0, -24($fp)           #  |
        sdc1 $f0, 8($t0)             # -'
        lw   $v0, -12($fp)           # -.  return n;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


# static Node* make_neg(Node* child)
#
#  SYMBOL TABLE (routine: make_neg)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  child       | -12($fp)    | $t1 (copy) | Node *    |   4   | the negated subtree (arrives in $a0)
#  n           | -16($fp)    | $t0 (copy) | Node *    |   4   | the new NEG node
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into parse_factor
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
make_neg:
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16
        sw   $a0, -12($fp)           # child (arrives in $a0)

        jal  new_node                # -.  Node* n = new_node();
        sw   $v0, -16($fp)           # -'
        lw   $t0, -16($fp)           # -.  n->kind = NODE_NEG;
        li   $t1, 2                  #  |  (NODE_NEG is 2)
        sw   $t1, 0($t0)             # -'
        lw   $t0, -16($fp)           # -.  n->left = child;
        lw   $t1, -12($fp)           #  |
        sw   $t1, 16($t0)            # -'
        lw   $v0, -16($fp)           # -.  return n;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# static Node* make_binop(int operator, Node* left, Node* right)
#
#  SYMBOL TABLE (routine: make_binop)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  operator    | -12($fp)    | $t1 (copy) | int       |   4   | '+' '-' '*' or '/' (arrives in $a0)
#  left        | -16($fp)    | $t1 (copy) | Node *    |   4   | left operand subtree (arrives in $a1)
#  right       | -20($fp)    | $t1 (copy) | Node *    |   4   | right operand subtree (arrives in $a2)
#  n           | -24($fp)    | $t0 (copy) | Node *    |   4   | the new BINOP node
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into parse_term/parse_expr
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
make_binop:
        addiu $sp, $sp, -24
        sw   $ra, 20($sp)            # -> -4($fp)
        sw   $fp, 16($sp)            # -> -8($fp)
        addiu $fp, $sp, 24
        sw   $a0, -12($fp)           # operator (arrives in $a0)
        sw   $a1, -16($fp)           # left (arrives in $a1)
        sw   $a2, -20($fp)           # right (arrives in $a2)

        jal  new_node                # -.  Node* n = new_node();
        sw   $v0, -24($fp)           # -'
        lw   $t0, -24($fp)           # -.  n->kind = NODE_BINOP;
        li   $t1, 1                  #  |  (NODE_BINOP is 1)
        sw   $t1, 0($t0)             # -'
        lw   $t0, -24($fp)           # -.  n->op = operator;
        lw   $t1, -12($fp)           #  |
        sw   $t1, 4($t0)             # -'
        lw   $t0, -24($fp)           # -.  n->left = left;
        lw   $t1, -16($fp)           #  |
        sw   $t1, 16($t0)            # -'
        lw   $t0, -24($fp)           # -.  n->right = right;
        lw   $t1, -20($fp)           #  |
        sw   $t1, 20($t0)            # -'
        lw   $v0, -24($fp)           # -.  return n;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


# static Node* parse_factor(void)
#    factor := NUMBER | '-' factor | '(' expr ')'
#
#  SYMBOL TABLE (routine: parse_factor)
#
#  C variable        | memory addr | register   | C type    | bytes | role / notes
#  ------------------+-------------+------------+-----------+-------+---------------------------
#  node              | -12($fp)    | $v0 (copy) | Node *    |   4   | '(' expr ')': the subtree, held across skip_blanks/advance
#  at_least_zero     | —           | $t1        | int       |   4   | cur >= '0'; used once, right after it is made
#  at_most_nine      | —           | $t2        | int       |   4   | cur <= '9'
#  is_digit          | —           | $t3        | int       |   4   | at_least_zero && at_most_nine
#  is_point          | —           | $t4        | int       |   4   | cur == '.'
#  starts_number     | —           | $t5        | int       |   4   | is_digit || is_point
#  mantissa          | —           | $f0        | double    |   8   | built digit by digit; advance() touches no FP register
#  fractional_digits | —           | $t2        | int       |   4   | digits after the '.'; advance() touches only $v0
#  seen_digit        | —           | $t3        | int       |   4   | 1 once a digit has been read
#  value             | —           | $f0        | double    |   8   | mantissa scaled down; handed to make_num in $f12
#  i                 | —           | —          | int       |   4   | not kept: the scale loop counts $t2 down instead
#  (saved $ra)       | -4($fp)     | —          | code addr |   4   | return into the caller
#  (saved $fp)       | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  Returns the subtree in $v0.  $f4 holds the constant 10.0 and $f2 the
#  digit as a double (working registers, not C variables).  The frame is
#  16 bytes (-16($fp) is padding) so the frames below it stay 8-aligned.
parse_factor:
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16
        jal  skip_blanks             # skip_blanks();

        lw   $t0, curchar            # -.  if (cur == '-')
        li   $t1, '-'                #  |  unary minus -> NEG node
        bne  $t0, $t1, pf_not_neg    # -'
        jal  advance                 # advance();
        jal  parse_factor            # -.  return make_neg(parse_factor());
        move $a0, $v0                #  |  child
        jal  make_neg                #  |
        j    pf_ret                  # -'
pf_not_neg:
        li   $t1, '('                # -.  if (cur == '(')
        bne  $t0, $t1, pf_not_paren  # -'  parenthesized expr
        jal  advance                 # advance();
        jal  parse_expr              # -.  node = parse_expr();
        sw   $v0, -12($fp)           # -'  (held across the ')' handling)
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == ')')
        li   $t1, ')'                #  |
        bne  $t0, $t1, pf_paren_err  # -'
        jal  advance                 # advance();
        lw   $v0, -12($fp)           # -.  return node;
        j    pf_ret                  # -'
pf_paren_err:
        li   $t0, 1                  # -.  had_error = 1;
        sw   $t0, errflag            # -'  (unbalanced parenthesis)
        lw   $v0, -12($fp)           # -.  return node;
        j    pf_ret                  # -'
pf_not_paren:
        sge  $t1, $t0, '0'           # at_least_zero = cur >= '0';
        sle  $t2, $t0, '9'           # at_most_nine = cur <= '9';
        and  $t3, $t1, $t2           # is_digit = at_least_zero && at_most_nine;
        seq  $t4, $t0, '.'           # is_point = cur == '.';
        or   $t5, $t3, $t4           # starts_number = is_digit || is_point;
        beqz $t5, pf_bad             # if (starts_number)
pf_number:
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
        mtc1 $zero, $f12             # -.  return make_num(0.0);
        cvt.d.w $f12, $f12           #  |
        jal  make_num                #  |
        j    pf_ret                  # -'
        # value = mantissa;  (both are $f0)
        # for (i = 0; i < fractional_digits; i++) value = value / 10.0;
pfn_div:
        blez $t2, pfn_build          # (counts fractional_digits down to 0)
        div.d $f0, $f0, $f4          # value = value / 10.0;
        addi $t2, $t2, -1            # (one fewer to go)
        j    pfn_div
pfn_build:
        mov.d $f12, $f0              # -.  return make_num(value);
        jal  make_num                #  |
        j    pf_ret                  # -'
pf_bad:
        li   $t0, 1                  # -.  had_error = 1;  (unexpected char
        sw   $t0, errflag            # -'  where a factor was expected)
        mtc1 $zero, $f12             # -.  return make_num(0.0);
        cvt.d.w $f12, $f12           #  |
        jal  make_num                # -'
pf_ret:
        lw   $ra, -4($fp)            # restore $ra
        lw   $fp, -8($fp)            # restore caller's $fp
        addiu $sp, $sp, 16           # pop the frame
        jr   $ra                     # the subtree is in $v0


# static Node* parse_term(void)
#    term := factor (('*' | '/') factor)*  — left-associative BINOP nesting
#
#  SYMBOL TABLE (routine: parse_term)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  node        | -12($fp)    | $a1 (copy) | Node *    |   4   | the tree so far: the next BINOP's left operand
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into the caller
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  The right operand, parse_factor()'s result, goes straight into $a2 for
#  make_binop.  The frame is 16 bytes (-16($fp) is padding) so the frames
#  below it stay 8-aligned.
parse_term:
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16
        jal  parse_factor            # -.  Node* node = parse_factor();
        sw   $v0, -12($fp)           # -'
pt_loop:                             # while (true) {
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == '*')
        li   $t1, '*'                #  |
        beq  $t0, $t1, pt_mul        # -'
        li   $t1, '/'                # -.  else if (cur == '/')
        beq  $t0, $t1, pt_div        # -'
        lw   $v0, -12($fp)           # -.  else return node;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'
pt_mul:
        jal  advance                 # advance();
        jal  parse_factor            # -.  node = make_binop('*', node,
        move $a2, $v0                #  |      parse_factor());
        lw   $a1, -12($fp)           #  |  node
        li   $a0, '*'                #  |
        jal  make_binop              #  |
        sw   $v0, -12($fp)           # -'
        j    pt_loop                 # }
pt_div:
        jal  advance                 # advance();
        jal  parse_factor            # -.  node = make_binop('/', node,
        move $a2, $v0                #  |      parse_factor());
        lw   $a1, -12($fp)           #  |  node
        li   $a0, '/'                #  |
        jal  make_binop              #  |
        sw   $v0, -12($fp)           # -'
        j    pt_loop                 # }


# static Node* parse_expr(void)
#    expr := term (('+' | '-') term)*  — left-associative BINOP nesting
#
#  SYMBOL TABLE (routine: parse_expr)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  node        | -12($fp)    | $a1 (copy) | Node *    |   4   | the tree so far: the next BINOP's left operand
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into the caller
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  The right operand, parse_term()'s result, goes straight into $a2 for
#  make_binop.  The frame is 16 bytes (-16($fp) is padding).
parse_expr:
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16
        jal  parse_term              # -.  Node* node = parse_term();
        sw   $v0, -12($fp)           # -'
pe_loop:                             # while (true) {
        jal  skip_blanks             # skip_blanks();
        lw   $t0, curchar            # -.  if (cur == '+')
        li   $t1, '+'                #  |
        beq  $t0, $t1, pe_add        # -'
        li   $t1, '-'                # -.  else if (cur == '-')
        beq  $t0, $t1, pe_sub        # -'
        lw   $v0, -12($fp)           # -.  else return node;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'
pe_add:
        jal  advance                 # advance();
        jal  parse_term              # -.  node = make_binop('+', node,
        move $a2, $v0                #  |      parse_term());
        lw   $a1, -12($fp)           #  |  node
        li   $a0, '+'                #  |
        jal  make_binop              #  |
        sw   $v0, -12($fp)           # -'
        j    pe_loop                 # }
pe_sub:
        jal  advance                 # advance();
        jal  parse_term              # -.  node = make_binop('-', node,
        move $a2, $v0                #  |      parse_term());
        lw   $a1, -12($fp)           #  |  node
        li   $a0, '-'                #  |
        jal  make_binop              #  |
        sw   $v0, -12($fp)           # -'
        j    pe_loop                 # }


# static double eval(Node* node)
#    Walk the finished tree, computing its value (the second pass).
#
#  SYMBOL TABLE (routine: eval)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  node        | -12($fp)    | $a0, $t0   | Node *    |   4   | the subtree to evaluate (arrives in $a0)
#  left        | -24($fp)    | $f2 (copy) | double    |   8   | eval(node->left), held across eval(node->right)
#  right       | —           | $f0        | double    |   8   | eval(node->right), used at once
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into the caller
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  Returns the value in $f0.  The 24-byte frame keeps left at an 8-aligned
#  slot (-16($fp) is unused padding).
eval:
        addiu $sp, $sp, -24
        sw   $ra, 20($sp)            # -> -4($fp)
        sw   $fp, 16($sp)            # -> -8($fp)
        addiu $fp, $sp, 24
        sw   $a0, -12($fp)           # node (arrives in $a0)
        lw   $t0, 0($a0)             # -.  if (node->kind == NODE_NUM)
        beqz $t0, ev_num             # -'  (NODE_NUM is 0)
        li   $t1, 2                  # -.  if (node->kind == NODE_NEG)
        beq  $t0, $t1, ev_neg        # -'  (NODE_NEG is 2)
        # NODE_BINOP: evaluate both children, then apply the operator.
        lw   $a0, 16($a0)            # -.  left = eval(node->left);
        jal  eval                    #  |
        sdc1 $f0, -24($fp)           # -'
        lw   $t0, -12($fp)           # -.  right = eval(node->right);
        lw   $a0, 20($t0)            #  |
        jal  eval                    # -'  (right stays in $f0)
        ldc1 $f2, -24($fp)           # left  (working copy for the switch)
        lw   $t0, -12($fp)           # -.  switch (node->op)
        lw   $t1, 4($t0)             #  |  node->op
        li   $t2, '+'                #  |
        beq  $t1, $t2, ev_add        #  |  case '+'
        li   $t2, '-'                #  |
        beq  $t1, $t2, ev_sub        #  |  case '-'
        li   $t2, '*'                #  |
        beq  $t1, $t2, ev_mul        # -'  case '*'
        div.d $f0, $f2, $f0          # -.  case '/': return left / right;
        j    ev_ret                  # -'  (C's default is unreachable)
ev_add:
        add.d $f0, $f2, $f0          # -.  return left + right;
        j    ev_ret                  # -'
ev_sub:
        sub.d $f0, $f2, $f0          # -.  return left - right;
        j    ev_ret                  # -'
ev_mul:
        mul.d $f0, $f2, $f0          # -.  return left * right;
        j    ev_ret                  # -'
ev_num:
        ldc1 $f0, 8($a0)             # -.  return node->value;
        j    ev_ret                  # -'  ($a0 still holds node)
ev_neg:
        lw   $a0, 16($a0)            # -.  return -eval(node->left);
        jal  eval                    #  |
        neg.d $f0, $f0               # -'
ev_ret:
        lw   $ra, -4($fp)            # restore $ra
        lw   $fp, -8($fp)            # restore caller's $fp
        addiu $sp, $sp, 24           # pop the frame
        jr   $ra                     # the value is in $f0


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
