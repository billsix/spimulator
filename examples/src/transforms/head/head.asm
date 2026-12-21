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


# C source — see head.c


# Invocations:
#   spimulator -f head.asm                       # stdin, first 10 lines
#   spimulator -f head.asm -n 3                  # stdin, first 3 lines
#   spimulator -f head.asm -n 5 /etc/services    # file, first 5 lines
#   seq 1 100 | spimulator -f head.asm -n 4      # pipe in, first 4 lines


#PURPOSE:  head with real-Unix argv handling: the full `head [-n N] [FILE|-]`
#          shape.
#
#          ONE PROCEDURE PER C FUNCTION: the C's str_eq and is_dash are the
#          procedures str_eq and is_dash below, which main calls with `jal`,
#          and the C's my_main is main.  Each has its own SYMBOL TABLE; the
#          .data labels have the global one.  A bracket in the comment column
#          (-. | -') joins the instructions of one C statement, its C on the
#          first line.
#
#          STACK-VISIBLE STYLE: all of main's C locals — fd, the line limit n,
#          the file_arg pointer, the argv vector, and the running line_count —
#          live in stack slots; a scratch register holds only a working COPY.
#          main makes jals (str_eq, is_dash, atoi), so it saves $ra.  str_eq
#          keeps its two pointer parameters in its own frame and makes no
#          jal, so it saves only $fp.  is_dash is a one-expression leaf
#          predicate and atoi a shared leaf helper, both kept register-based.
#          The one-byte read pad for `char c` stays .data.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type    | bytes | role / notes
#  ------------+------------------+----------+-----------+-------+---------------------------
#  usageMsg    | usageMsg (.data) | —        | char[]    |  29   | "usage: head [-n N] [FILE|-]\n"
#  errMsg      | errMsg (.data)   | —        | char[]    |  19   | "head: cannot open "
#  nlMsg       | nlMsg (.data)    | —        | char[]    |   2   | "\n", after the file name
#  flagN       | flagN (.data)    | —        | char[]    |   3   | "-n", compared by str_eq
#  c           | oneByte (.data)  | —        | char      |   1   | main's read byte; os_read fills it
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | entry only; tested by the dispatch
#  fd          | -12($fp)    | $t0 (copy) | int       |   4   | STDIN (0) or opened file descriptor
#  n           | -16($fp)    | $t1 (copy) | int       |   4   | line limit (default 10, or -n N)
#  file_arg    | -20($fp)    | $t0 (copy) | char *    |   4   | NULL, "-", or FILE from argv
#  argv        | -24($fp)    | $t0 (copy) | char **   |   4   | entry $a1, kept across the jals
#  line_count  | -28($fp)    | $t0 (copy) | int       |   4   | newlines echoed so far (stop at n)
#  bytes_read  | —           | $v0        | long      |   4   | os_read's return; <= 0 ends the loop
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal str_eq / is_dash / atoi
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: transforms/head/head.input
#  stdout:
#  | line01
#  | line02
#  | line03
#  | line04
#  | line05
#  | line06
#  | line07
#  | line08
#  | line09
#  | line10

        .data
usageMsg:   .asciiz "usage: head [-n N] [FILE|-]\n"
errMsg:     .asciiz "head: cannot open "
nlMsg:      .asciiz "\n"
flagN:      .asciiz "-n"
oneByte:    .space 1

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -32
        sw $ra, 28($sp)              # -> -4($fp)
        sw $fp, 24($sp)              # -> -8($fp)
        addiu $fp, $sp, 32

        li $t0, 0                    # -.  int fd = STDIN;
        sw $t0, -12($fp)             # -'  (STDIN is 0)
        li $t0, 10                   # -.  int n = DEFAULT_N;
        sw $t0, -16($fp)             # -'  (DEFAULT_N is 10)
        sw $zero, -20($fp)           # const char* file_arg = 0;
        sw $a1, -24($fp)             # argv, kept across the jals

        # Dispatch on argc ($a0).
        li $t0, 1                    # -.  if (argc == 1)
        beq $a0, $t0, open_if_needed # -'  (stdin, n = 10)
        li $t0, 2                    # -.  else if (argc == 2)
        beq $a0, $t0, argc_two       # -'
        li $t0, 3                    # -.  else if (argc == 3 && ...)
        beq $a0, $t0, argc_three     # -'
        li $t0, 4                    # -.  else if (argc == 4 && ...)
        beq $a0, $t0, argc_four      # -'
        j usage                      # else: the usage message

argc_two:
        # head FILE_OR_DASH
        lw $t0, -24($fp)             # -.  file_arg = argv[1];
        lw $t0, 4($t0)               #  |
        sw $t0, -20($fp)             # -'
        j open_if_needed

argc_three:
        # head -n N
        lw $t0, -24($fp)             # -.  str_eq(argv[1], "-n")
        lw $a0, 4($t0)               #  |  argv[1]
        la $a1, flagN                #  |
        jal str_eq                   #  |
        beqz $v0, usage              # -'  (not "-n": the usage else)
        lw $t0, -24($fp)             # -.  n = parse_int(argv[2]);
        lw $a0, 8($t0)               #  |  argv[2]
        jal atoi                     #  |
        sw $v0, -16($fp)             # -'
        j open_if_needed

argc_four:
        # head -n N FILE_OR_DASH
        lw $t0, -24($fp)             # -.  str_eq(argv[1], "-n")
        lw $a0, 4($t0)               #  |  argv[1]
        la $a1, flagN                #  |
        jal str_eq                   #  |
        beqz $v0, usage              # -'  (not "-n": the usage else)
        lw $t0, -24($fp)             # -.  n = parse_int(argv[2]);
        lw $a0, 8($t0)               #  |  argv[2]
        jal atoi                     #  |
        sw $v0, -16($fp)             # -'
        lw $t0, -24($fp)             # -.  file_arg = argv[3];
        lw $t0, 12($t0)              #  |
        sw $t0, -20($fp)             # -'
        # fall through

open_if_needed:
        lw $t0, -20($fp)             # -.  if (file_arg && !is_dash(file_arg))
        beqz $t0, read_setup         #  |  (no file_arg: stdin)
        lw $a0, -20($fp)             #  |
        jal is_dash                  #  |
        bnez $v0, read_setup         # -'  (file_arg is "-": stdin)
        lw $a0, -20($fp)             # -.  fd = (int)os_open(file_arg,
        li $v0, 13                   #  |       OS_O_RDONLY, 0);
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        sw $v0, -12($fp)             # -'
        lw $t0, -12($fp)             # -.  if (fd < 0)
        bltz $t0, open_failed        # -'

read_setup:
        li $t0, 0                    # -.  line_count = 0;
        sw $t0, -28($fp)             # -'

read_loop:
        lw $t0, -28($fp)             # -.  while (line_count < n)
        lw $t1, -16($fp)             #  |
        bge $t0, $t1, read_done      # -'
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        la $a1, oneByte              #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, read_done          # if (bytes_read <= 0) break;
        lb $a0, oneByte              # -.  print_char(c);
        li $v0, 11                   #  |
        syscall                      # -'
        bne $a0, '\n', read_loop     # if (c == '\n')
        lw $t0, -28($fp)             # -.  line_count++;
        addi $t0, $t0, 1             #  |
        sw $t0, -28($fp)             # -'
        j read_loop

read_done:
        lw $t0, -12($fp)             # -.  if (fd != STDIN) os_close(fd);
        beqz $t0, exit_ok            #  |
        li $v0, 16                   #  |
        lw $a0, -12($fp)             #  |
        syscall                      # -'
exit_ok:
        li $v0, 0                    # -.  return 0;
        lw $ra, -4($fp)              #  |  restore $ra
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 32           #  |  pop the frame
        jr $ra                       # -'

open_failed:
        li $v0, 4                    # -.  print_string("head: cannot open ");
        la $a0, errMsg               #  |
        syscall                      # -'
        li $v0, 4                    # -.  print_string(file_arg);
        lw $a0, -20($fp)             #  |
        syscall                      # -'
        li $v0, 4                    # -.  print_char('\n');
        la $a0, nlMsg                #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  (exit2 with status 1)
        syscall                      # -'

usage:
        li $v0, 4                    # -.  print_string("usage: ...");
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  (exit2 with status 1)
        syscall                      # -'


# static int str_eq(const char* left, const char* right)
#
#  SYMBOL TABLE (routine: str_eq)
#
#  C variable  | memory addr | register   | C type       | bytes | role / notes
#  ------------+-------------+------------+--------------+-------+---------------------------
#  left        | -8($fp)     | $a0, $t2   | const char * |   4   | walks the first string (arrives in $a0)
#  right       | -12($fp)    | $a1, $t3   | const char * |   4   | walks the second string (arrives in $a1)
#  (*left)     | —           | $t0        | char         |   1   | transient: the byte compared
#  (*right)    | —           | $t1        | char         |   1   | transient: the byte compared
#  (saved $fp) | -4($fp)     | —          | frame ptr    |   4   | caller's frame pointer
#
#  Returns $v0 = 1 if the strings are equal, 0 if not.  str_eq makes no
#  `jal`, so it keeps its return address in $ra and saves only $fp.
str_eq:
        addiu $sp, $sp, -12
        sw $fp, 8($sp)               # -> -4($fp)
        addiu $fp, $sp, 12
        sw $a0, -8($fp)              # left (arrives in $a0)
        sw $a1, -12($fp)             # right (arrives in $a1)
str_eq_loop:
        lw $t2, -8($fp)              # -.  while (*left == *right)
        lb $t0, 0($t2)               #  |
        lw $t3, -12($fp)             #  |
        lb $t1, 0($t3)               #  |
        bne $t0, $t1, str_eq_no      # -'
        beqz $t0, str_eq_yes         # if (*left == 0) return 1;
        lw $t2, -8($fp)              # -.  left++;
        addi $t2, $t2, 1             #  |
        sw $t2, -8($fp)              # -'
        lw $t3, -12($fp)             # -.  right++;
        addi $t3, $t3, 1             #  |
        sw $t3, -12($fp)             # -'
        j str_eq_loop
str_eq_yes:
        li $v0, 1                    # -.  return 1;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr $ra                       # -'
str_eq_no:
        li $v0, 0                    # -.  return 0;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr $ra                       # -'


# static int is_dash(const char* string)
#
#  SYMBOL TABLE (routine: is_dash — leaf, register-based)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+---------------------------
#  string      | —           | $a0      | const char * |   4   | the argument to test
#  (string[i]) | —           | $t0      | char         |   1   | transient: the byte tested
#
#  A one-expression predicate: it makes no `jal` and has no locals, so it
#  needs no frame.  Returns $v0 = 1 if string is "-", 0 if not; the &&
#  reads string[1] only when string[0] is '-'.
is_dash:
        lb $t0, 0($a0)               # -.  return string[0] == '-' && ...
        li $t1, '-'                  #  |
        bne $t0, $t1, is_dash_no     # -'  (first test false: return 0)
        lb $t0, 1($a0)               # -.  ... && string[1] == 0;
        seq $v0, $t0, $zero          #  |
        jr $ra                       # -'
is_dash_no:
        li $v0, 0                    # -.  return 0;  (the && is false)
        jr $ra                       # -'


# ---------- atoi (leaf helper) — parse decimal int from $a0 ----------
# Shared leaf helper (string -> signed int), the asm's parse_int: it takes
# its arg in $a0, returns in $v0, and calls nothing, so it needs no frame.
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
