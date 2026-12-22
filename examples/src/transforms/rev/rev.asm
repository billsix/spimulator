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


# C source — see rev.c


# Invocations:
#   spimulator -f rev.asm             # reads stdin
#   spimulator -f rev.asm -           # reads stdin (explicit "-")
#   spimulator -f rev.asm /etc/motd   # reads the file


#PURPOSE:  rev with real-Unix argv handling.  Buffers each line in `buf`
#          (256 bytes), then walks it backwards on newline.
#
#          ONE PROCEDURE PER C FUNCTION: the C's flush_reversed is the
#          procedure flush_reversed below, which main calls with `jal`, and
#          the C's my_main is main.  Each has its own SYMBOL TABLE; the .data
#          labels have the global one.  A bracket in the comment column
#          (-. | -') joins the instructions of one C statement, its C on the
#          first line.
#
#          STACK-VISIBLE STYLE: the C locals fd, the argv[1] path (kept for the
#          error message), and the current line length len live in stack slots;
#          a scratch register holds only a working COPY.  flush_reversed keeps
#          its parameter length and its backward-walk index i in its own frame.
#          The line buffer `buf` and the one-byte read pad are file-scope data,
#          so they stay in .data.  main makes a `jal`, so it saves $ra;
#          flush_reversed makes none (only syscalls), so it saves only $fp.
#
#NOTES:    The trailing partial line (input that does not end in '\n') is
#          walked backwards inline at read_done, WITHOUT the '\n' that the C's
#          flush_reversed(len) prints after it: the asm's output has never had
#          that newline, and this file keeps its output unchanged.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type    | bytes | role / notes
#  ------------+------------------+----------+-----------+-------+---------------------------
#  usageMsg    | usageMsg (.data) | —        | char[]    |  21   | "usage: rev [FILE|-]\n"
#  errMsg      | errMsg (.data)   | —        | char[]    |  18   | "rev: cannot open "
#  nlMsg       | nlMsg (.data)    | —        | char[]    |   2   | "\n", after the file name
#  buf         | buf (.data)      | —        | char[256] |  256  | static line buffer
#  c           | oneByte (.data)  | —        | char      |   1   | main's read byte; os_read fills it
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr     | register   | C type    | bytes | role / notes
#  ------------+-----------------+------------+-----------+-------+---------------------------
#  open_file   | —               | (a branch) | int       |   —   | the bne/beq on argv[1] below: falling into the open is open_file == 1
#  argc        | —               | $a0        | int       |   4   | entry only; tested by the dispatch
#  fd          | -12($fp)        | $t0 (copy) | int       |   4   | STDIN (0) or the opened file descriptor
#  argv1       | -16($fp)        | $t0 (copy) | char *    |   4   | argv[1]; "-"/FILE, kept for error msg
#  len         | -20($fp)        | $t2 (copy) | int       |   4   | current line length (0..256)
#  bytes_read  | —               | $v0        | long      |   4   | os_read's return; <= 0 ends the loop
#  (i)         | —               | $t3        | int       |   4   | transient: read_done's inline backward walk
#  (saved $ra) | -4($fp)         | —          | code addr |   4   | jal flush_reversed
#  (saved $fp) | -8($fp)         | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: transforms/rev/rev.input
#  stdout:
#  | cba
#  | zyx

        .data
usageMsg:   .asciiz "usage: rev [FILE|-]\n"
errMsg:     .asciiz "rev: cannot open "
nlMsg:      .asciiz "\n"
buf:        .space 256
oneByte:    .space 1

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -20
        sw $ra, 16($sp)              # -> -4($fp)
        sw $fp, 12($sp)              # -> -8($fp)
        addiu $fp, $sp, 20

        li $t0, 0                    # -.  int fd = STDIN;
        sw $t0, -12($fp)             # -'  (STDIN is 0)
        sw $zero, -16($fp)           # argv1 = 0

        li $t0, 2                    # -.  if (argc > 2)
        bgt $a0, $t0, usage          # -'  (print the usage, return 1)
        bne $a0, $t0, read_setup     # if (argc == 2)  (else open_file = 0)

        lw $t0, 4($a1)               # -.  argv1 = argv[1]
        sw $t0, -16($fp)             # -'
        lb $t1, 0($t0)               # -.  if (argv[1][0] == '-')
        bne $t1, '-', do_open        # -'  (else open_file stays 1)
        lb $t1, 1($t0)               # -.  if (argv[1][1] == 0)
        beq $t1, $0, read_setup      # -'  open_file = 0: stdin

do_open:
        lw $a0, -16($fp)             # -.  fd = (int)os_open(argv[1],
        li $v0, 13                   #  |       OS_O_RDONLY, 0);
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        sw $v0, -12($fp)             # -'
        lw $t0, -12($fp)             # -.  if (fd < 0)
        bltz $t0, open_failed        # -'

read_setup:
        sw $zero, -20($fp)           # len = 0;

read_loop:
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        la $a1, oneByte              #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, read_done          # if (bytes_read <= 0) break;

        lb $t0, oneByte              # -.  if (c == '\n')
        beq $t0, '\n', flush_line    # -'

        # else if (len < 256) buf[len++] = c
        li $t1, 256                  # -.  else if (len < BUFSIZE)
        lw $t2, -20($fp)             #  |  len
        bge $t2, $t1, read_loop      # -'  (buffer full: drop the byte)
        la $t1, buf                  # -.  buf[len] = c;
        add $t1, $t1, $t2            #  |  &buf[len]
        sb $t0, ($t1)                # -'  ($t0 still holds c)
        lw $t2, -20($fp)             # -.  len = len + 1;
        addi $t2, $t2, 1             #  |
        sw $t2, -20($fp)             # -'
        j read_loop

flush_line:
        lw $a0, -20($fp)             # -.  flush_reversed(len);
        jal flush_reversed           # -'
        sw $zero, -20($fp)           # len = 0;
        j read_loop

read_done:
        # flush trailing partial line (no newline at end of input);
        # inline, and without flush_reversed's '\n' (see NOTES)
        lw $t2, -20($fp)             # -.  if (len > 0) flush_reversed(len);
        blez $t2, after_tail         #  |
        addi $t3, $t2, -1            # -'  i = len - 1
tail_loop:
        bltz $t3, after_tail         # (leave the walk when i < 0)
        la $t1, buf                  # -.  print_char(buf[i]);
        add $t1, $t1, $t3            #  |  &buf[i]
        lb $a0, ($t1)                #  |
        li $v0, 11                   #  |
        syscall                      # -'
        addi $t3, $t3, -1            # i--
        j tail_loop
after_tail:
        # close fd if not STDIN
        lw $t0, -12($fp)             # -.  if (fd != STDIN) os_close(fd);
        beqz $t0, exit_ok            #  |
        li $v0, 16                   #  |
        lw $a0, -12($fp)             #  |
        syscall                      # -'
exit_ok:
        li $v0, 0                    # -.  return 0;  (__start exits with it)
        lw $ra, -4($fp)              #  |  restore $ra
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 20           #  |  pop the frame
        jr $ra                       # -'

open_failed:
        li $v0, 4                    # -.  print_string("rev: cannot open ");
        la $a0, errMsg               #  |
        syscall                      # -'
        lw $a0, -16($fp)             # -.  print_string(argv[1]);
        li $v0, 4                    #  |  argv1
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


# static void flush_reversed(int length)
#
#  SYMBOL TABLE (routine: flush_reversed)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  length      | -8($fp)     | $a0, $t0   | int       |   4   | bytes of buf to print (arrives in $a0)
#  i           | -12($fp)    | $t3 (copy) | int       |   4   | backward-walk index, length-1 down to 0
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  Prints buf[length-1] .. buf[0], then '\n'.  flush_reversed makes no
#  `jal` (only syscalls), so it keeps its return address in $ra and saves
#  only $fp.
flush_reversed:
        addiu $sp, $sp, -12
        sw $fp, 8($sp)               # -> -4($fp)
        addiu $fp, $sp, 12
        sw $a0, -8($fp)              # length (arrives in $a0)

        lw $t0, -8($fp)              # -.  for (i = length - 1; ...)
        addi $t3, $t0, -1            #  |
        sw $t3, -12($fp)             # -'
back_loop:
        lw $t3, -12($fp)             # -.  i >= 0
        bltz $t3, after_back         # -'  (leave the loop when i < 0)
        la $t1, buf                  # -.  print_char(buf[i]);
        add $t1, $t1, $t3            #  |  &buf[i]
        lb $a0, ($t1)                #  |
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t3, -12($fp)             # -.  i--
        addi $t3, $t3, -1            #  |
        sw $t3, -12($fp)             # -'
        j back_loop
after_back:
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $fp, -4($fp)              # -.  return;  (restore caller's $fp,
        addiu $sp, $sp, 12           #  |  pop the frame, jump back to main)
        jr $ra                       # -'
