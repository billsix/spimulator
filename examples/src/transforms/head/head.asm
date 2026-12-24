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
#   spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f head.asm                       # stdin, first 10 lines
#   spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f head.asm -n 3                  # stdin, first 3 lines
#   spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f head.asm -n 5 /etc/services    # file, first 5 lines
#   seq 1 100 | spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f head.asm -n 4      # pipe in, first 4 lines


#PURPOSE:  head with real-Unix argv handling: the full `head [-n N] [FILE|-]`
#          shape.
#
#          ONE PROCEDURE PER C FUNCTION: the C's one function, my_main, is
#          main.  The library functions it calls are shared files loaded
#          first: strcmp from ../../lib/libstr/libstr.asm and parse_int from
#          ../../string-to-int.asm, each reached with `jal`.  main has its
#          own SYMBOL TABLE; the .data labels have the global one.  A bracket in the comment column
#          (-. | -') joins the instructions of one C statement, its C on the
#          first line.
#
#          STACK-VISIBLE STYLE: all of main's C locals — fd, the line limit n,
#          the file_arg pointer, the argv vector, the running line_count, and
#          the read byte `c` (os_read gets its address) — live in stack slots;
#          a scratch register holds only a working COPY.  main makes jals
#          (strcmp, parse_int), so it saves $ra.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type    | bytes | role / notes
#  ------------+------------------+----------+-----------+-------+---------------------------
#  usageMsg    | usageMsg (.data) | —        | char[]    |  29   | "usage: head [-n N] [FILE|-]\n"
#  errMsg      | errMsg (.data)   | —        | char[]    |  19   | "head: cannot open "
#  nlMsg       | nlMsg (.data)    | —        | char[]    |   2   | "\n", after the file name
#  flagN       | flagN (.data)    | —        | char[]    |   3   | "-n", compared by strcmp
#  dashStr     | dashStr (.data)  | —        | char[]    |   2   | "-", compared by strcmp
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | entry only; tested by the dispatch
#  fd          | -12($fp)    | $t0 (copy) | int32_t   |   4   | STDIN (0) or opened file descriptor
#  n           | -16($fp)    | $t1 (copy) | int32_t   |   4   | line limit (default 10, or -n N)
#  file_arg    | -20($fp)    | $t0 (copy) | char *    |   4   | NULL, dashStr, or FILE from argv
#  argv        | -24($fp)    | $t0 (copy) | char **   |   4   | entry $a1, kept across the jals
#  line_count  | -28($fp)    | $t0 (copy) | int32_t   |   4   | newlines echoed so far (stop at n)
#  c           | -32($fp)    | —          | char      |   1   | read byte's stack slot; &c passed to os_read
#  bytes_read  | —           | $v0        | int32_t   |   4   | os_read's return; <= 0 ends the loop
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal strcmp / parse_int
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  load: ../../string-to-int.asm ../../lib/libstr/libstr.asm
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
dashStr:    .asciiz "-"

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -32
        sw $ra, 28($sp)              # -> -4($fp)
        sw $fp, 24($sp)              # -> -8($fp)
        addiu $fp, $sp, 32

        li $t0, 0                    # -.  int32_t fd = STDIN;
        sw $t0, -12($fp)             # -'  (STDIN is 0)
        li $t0, 10                   # -.  int32_t n = DEFAULT_N;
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
        lw $t0, -24($fp)             # -.  strcmp(argv[1], flagN) == 0
        lw $a0, 4($t0)               #  |  argv[1]
        la $a1, flagN                #  |
        jal strcmp                   #  |
        bnez $v0, usage              # -'  (not "-n": the usage else)
        lw $t0, -24($fp)             # -.  n = parse_int(argv[2]);
        lw $a0, 8($t0)               #  |  argv[2]
        jal parse_int                #  |
        sw $v0, -16($fp)             # -'
        j open_if_needed

argc_four:
        # head -n N FILE_OR_DASH
        lw $t0, -24($fp)             # -.  strcmp(argv[1], flagN) == 0
        lw $a0, 4($t0)               #  |  argv[1]
        la $a1, flagN                #  |
        jal strcmp                   #  |
        bnez $v0, usage              # -'  (not "-n": the usage else)
        lw $t0, -24($fp)             # -.  n = parse_int(argv[2]);
        lw $a0, 8($t0)               #  |  argv[2]
        jal parse_int                #  |
        sw $v0, -16($fp)             # -'
        lw $t0, -24($fp)             # -.  file_arg = argv[3];
        lw $t0, 12($t0)              #  |
        sw $t0, -20($fp)             # -'
        # fall through

open_if_needed:
        lw $t0, -20($fp)             # -.  if (file_arg &&
        beqz $t0, read_setup         #  |      strcmp(file_arg, dashStr) != 0)
        lw $a0, -20($fp)             #  |  (no file_arg: stdin)
        la $a1, dashStr              #  |
        jal strcmp                   #  |
        beqz $v0, read_setup         # -'  (file_arg is "-": stdin)
        lw $a0, -20($fp)             # -.  fd = (int32_t)os_open(file_arg,
        li $v0, 13                   #  |       OS_O_RDONLY, 0);
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        sw $v0, -12($fp)             # -'
        lw $t0, -12($fp)             # -.  if (fd < 0)
        bltz $t0, open_failed        # -'

# doc-region-begin read loop
read_setup:
        li $t0, 0                    # -.  line_count = 0;
        sw $t0, -28($fp)             # -'

read_loop:
        lw $t0, -28($fp)             # -.  while (line_count < n)
        lw $t1, -16($fp)             #  |
        bge $t0, $t1, read_done      # -'
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        addiu $a1, $fp, -32          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, read_done          # if (bytes_read <= 0) break;
        lb $a0, -32($fp)             # -.  print_char(c);
        li $v0, 11                   #  |
        syscall                      # -'
        bne $a0, '\n', read_loop     # if (c == '\n')
        lw $t0, -28($fp)             # -.  line_count++;
        addi $t0, $t0, 1             #  |
        sw $t0, -28($fp)             # -'
        j read_loop
# doc-region-end read loop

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
        li $v0, 4                    # -.  print_string(errMsg);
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
        li $v0, 4                    # -.  print_string(usageMsg);
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  (exit2 with status 1)
        syscall                      # -'
