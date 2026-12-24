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


# C source — see expand.c


# Invocations:
#   spimulator -f expand.asm             # reads stdin
#   spimulator -f expand.asm -           # reads stdin (explicit "-")
#   spimulator -f expand.asm Makefile    # reads the file


#PURPOSE:  expand with real-Unix argv handling.  Tab width is hard-coded to 8;
#          the column counter resets to 0 on each '\n'.
#
#          STACK-VISIBLE STYLE: the C locals fd, the argv[1] path, the output
#          column `col` and the read byte `c` (os_read gets its address) live in
#          stack slots; a scratch register holds only a working COPY (the tested
#          copy of c and the tab-expansion countdown are transients).  This demo
#          makes NO `jal` (only syscalls, which preserve $ra), so it saves $fp
#          but not $ra.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type  | bytes | role / notes
#  ------------+------------------+----------+---------+-------+---------------------------
#  usageMsg    | usageMsg (.data) | —        | char[]  |  24   | "usage: expand [FILE|-]\n"
#  errMsg      | errMsg (.data)   | —        | char[]  |  21   | "expand: cannot open "
#  nlMsg       | nlMsg (.data)    | —        | char[]  |   2   | "\n", after the failed path
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | entry only; tested, then dead
#  argv        | —           | $a1        | char **   |   4   | entry only; argv[1] fetched
#  open_file   | —           | (a branch) | int32_t   |   —   | the bne/beq on argv[1] below: falling into the open is open_file == 1
#  fd          | -8($fp)     | $t0 (copy) | int32_t   |   4   | STDIN (0) or opened file descriptor
#  argv1       | -12($fp)    | $t0 (copy) | char *    |   4   | argv[1]; "-"/FILE, kept for error msg
#  col         | -16($fp)    | $t0 (copy) | int32_t   |   4   | current output column (resets at '\n')
#  c           | -20($fp)    | —          | char      |   1   | read byte's stack slot; &c passed to os_read
#  bytes_read  | —           | $v0        | int32_t   |   4   | os_read's return; <= 0 ends the loop
#  spaces, i   | —           | $t2        | int32_t   |   4   | transient tab countdown (spaces - i)
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  No #CANONICAL block: a tab expands to a run of spaces whose exact count a
#  comment anchor would have to reproduce; gated by before/after equivalence.

        .data
usageMsg:   .asciiz "usage: expand [FILE|-]\n"
errMsg:     .asciiz "expand: cannot open "
nlMsg:      .asciiz "\n"

        .text
        .globl main
# doc-region-begin main to first read
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -20
        sw $fp, 16($sp)              # save caller's $fp -> -4($fp)
        addiu $fp, $sp, 20

        li $t0, 0                    # -.  int32_t fd = STDIN;
        sw $t0, -8($fp)              # -'  fd = STDIN (0)
        sw $zero, -12($fp)           # argv1 = 0

        li $t0, 1                    # -.  if (argc == 2) (argc == 1: stdin)
        beq $a0, $t0, read_setup     # -'
        li $t0, 2                    # -.  if (argc > 2)
        bgt $a0, $t0, usage          # -'
        lw $t0, 4($a1)               # -.  argv[1]
        sw $t0, -12($fp)             # -'  argv1
        lb $t1, 0($t0)               # -.  if (argv[1][0] == '-')
        bne $t1, '-', do_open        # -'  else open_file stays 1
        lb $t1, 1($t0)               # -.  if (argv[1][1] == 0) open_file = 0;
        beq $t1, $0, read_setup      # -'  "-" means stdin

do_open:
        lw $a0, -12($fp)             # -.  fd = (int32_t)os_open(argv[1], 0, 0);
        li $v0, 13                   #  |
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        bltz $v0, open_failed        #  |  if (fd < 0)
        sw $v0, -8($fp)              # -'  fd

read_setup:
        li $t0, 0                    # -.  col = 0;
        sw $t0, -16($fp)             # -'

read_loop:
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -8($fp)              #  |  fd
        addiu $a1, $fp, -20          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, read_done          # if (bytes_read <= 0) break;
# doc-region-end main to first read

        lb $t1, -20($fp)             # -.  if (c == '\t')
        beq $t1, '\t', is_tab        # -'
        beq $t1, '\n', is_newline    # else if (c == '\n')

        # default: print c, col++
        move $a0, $t1                # -.  print_char(c);
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, -16($fp)             # -.  col = col + 1;
        addi $t0, $t0, 1             #  |
        sw $t0, -16($fp)             # -'
        j read_loop

is_newline:
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'
        li $t0, 0                    # -.  col = 0;
        sw $t0, -16($fp)             # -'
        j read_loop

is_tab:
        # spaces = 8 - (col & 7)   (spaces countdown is transient in $t2)
        lw $t0, -16($fp)             # -.  spaces = TAB_WIDTH - (col % 8);
        andi $t2, $t0, 7             #  |  col % 8 (col >= 0)
        li $a0, 8                    #  |
        sub $t2, $a0, $t2            # -'
tab_loop:
        blez $t2, read_loop          # for (...; i < spaces; ...)
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, -16($fp)             # -.  col = col + spaces;
        addi $t0, $t0, 1             #  |  one per space printed
        sw $t0, -16($fp)             # -'
        addi $t2, $t2, -1            # i++ (as a countdown of spaces left)
        j tab_loop

read_done:
        lw $t0, -8($fp)              # -.  if (fd != STDIN)
        beqz $t0, exit_ok            # -'
        li $v0, 16                   # -.  os_close(fd);
        lw $a0, -8($fp)              #  |
        syscall                      # -'
exit_ok:
        li $v0, 0                    # -.  return 0;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 20           #  |  pop the frame
        jr $ra                       # -'

open_failed:
        li $v0, 4                    # -.  print_string(errMsg);
        la $a0, errMsg               #  |
        syscall                      # -'
        lw $a0, -12($fp)             # -.  print_string(argv[1]);
        li $v0, 4                    #  |
        syscall                      # -'
        li $v0, 4                    # -.  print_char('\n');
        la $a0, nlMsg                #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;  (exit(1))
        li $v0, 17                   #  |
        syscall                      # -'

usage:
        li $v0, 4                    # -.  print_string(usageMsg);
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;  (exit(1))
        li $v0, 17                   #  |
        syscall                      # -'
