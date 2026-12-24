# (MIT license abbreviated)


# C source — see uniq.c
#
#     Collapse adjacent duplicate lines.  stdin-or-file argv shape.


# Invocations:
#   spimulator -f uniq.asm             # reads stdin
#   spimulator -f uniq.asm -           # reads stdin (explicit "-")
#   spimulator -f uniq.asm /etc/motd   # reads the file
#   printf 'a\na\nb\nb\nc\n' | spimulator -f uniq.asm   # => a b c


#PURPOSE:  uniq.  Maintain a `prevLine` buffer; compare each new line to it.
#          Emit line + '\n' if it differs from prev, then copy current into prev.
#
#          ONE PROCEDURE PER C FUNCTION: the C's emit_if_new and lines_equal
#          are the procedures emit_if_new and lines_equal below; main calls
#          emit_if_new with `jal`, and emit_if_new calls lines_equal.  The C's
#          my_main is main.  Each has its own SYMBOL TABLE; the .data labels
#          have the global one.  A bracket in the comment column (-. | -')
#          joins the instructions of one C statement, its C on the first line.
#
#          STACK-VISIBLE STYLE: main's C locals fd, the argv[1] path and the
#          read byte c (os_read gets its address) live in stack slots.  The
#          line buffers (curLine/prevLine) and their lengths
#          (curLen/prevLen) are file-scope state, so they stay in .data — shared
#          between main and emit_if_new.  main makes `jal emit_if_new` and
#          emit_if_new makes `jal lines_equal`, so both save $ra; emit_if_new
#          keeps its copy index i in its frame.  lines_equal keeps its four
#          parameters and its index i in its frame and makes no jal, so it
#          saves only $fp.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type     | bytes | role / notes
#  ------------+------------------+----------+------------+-------+---------------------------
#  usageMsg    | usageMsg (.data) | —        | char[]     |  22   | "usage: uniq [FILE|-]\n"
#  errMsg      | errMsg (.data)   | —        | char[]     |  19   | "uniq: cannot open "
#  nlMsg       | nlMsg (.data)    | —        | char[]     |   2   | "\n", after a line and the file name
#  prev_line[] | prevLine (.data) | —        | char[1024] | 1024  | file-scope previous line
#  cur_line[]  | curLine (.data)  | —        | char[1024] | 1024  | file-scope current line
#  prev_len    | prevLen (.data)  | —        | int32_t    |   4   | file-scope; -1 = "no previous line yet"
#  cur_len     | curLen (.data)   | —        | int32_t    |   4   | file-scope; bytes in cur_line
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr      | register   | C type    | bytes | role / notes
#  ------------+------------------+------------+-----------+-------+---------------------------
#  open_file   | —                | (a branch) | int32_t   |   —   | the bne/beq on argv[1] below: falling into the open is open_file == 1
#  argc        | —                | $a0        | int       |   4   | entry only; tested by the dispatch
#  fd          | -12($fp)         | $t0 (copy) | int32_t   |   4   | STDIN (0) or opened file descriptor
#  argv1       | -16($fp)         | $t0 (copy) | char *    |   4   | argv[1]; "-"/FILE, kept for error msg
#  c           | -20($fp)         | —          | char      |   1   | read byte's stack slot; &c passed to os_read
#  bytes_read  | —                | $v0        | int32_t   |   4   | os_read's return; <= 0 ends the loop
#  (saved $ra) | -4($fp)          | —          | code addr |   4   | jal emit_if_new
#  (saved $fp) | -8($fp)          | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: transforms/uniq/uniq.input
#  stdout:
#  | a
#  | b
#  | c

        .data
usageMsg:   .asciiz "usage: uniq [FILE|-]\n"
errMsg:     .asciiz "uniq: cannot open "
nlMsg:      .asciiz "\n"
prevLine:   .space 1024
curLine:    .space 1024
prevLen:    .word -1                 # -1 = no previous line yet
curLen:     .word 0

        .text
        .globl main
# doc-region-begin main to newline
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -20
        sw $ra, 16($sp)              # -> -4($fp)
        sw $fp, 12($sp)              # -> -8($fp)
        addiu $fp, $sp, 20

        li $t0, 0                    # -.  int32_t fd = STDIN;
        sw $t0, -12($fp)             # -'  (STDIN is 0)
        sw $zero, -16($fp)           # argv1 = 0

        li $t0, 2                    # -.  if (argc > 2)
        bgt $a0, $t0, usage          # -'  (print the usage, return 1)
        bne $a0, $t0, read_loop      # if (argc == 2)  (else open_file = 0)
        lw $t0, 4($a1)               # -.  argv1 = argv[1]
        sw $t0, -16($fp)             # -'
        lb $t1, 0($t0)               # -.  if (argv[1][0] == '-')
        bne $t1, '-', do_open        # -'  (else open_file stays 1)
        lb $t1, 1($t0)               # -.  if (argv[1][1] == 0)
        beq $t1, $0, read_loop       # -'  open_file = 0: stdin

do_open:
        lw $a0, -16($fp)             # -.  fd = (int32_t)os_open(argv[1],
        li $v0, 13                   #  |       OS_O_RDONLY, 0);
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        sw $v0, -12($fp)             # -'
        lw $t0, -12($fp)             # -.  if (fd < 0)
        bltz $t0, open_failed        # -'

read_loop:
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        addiu $a1, $fp, -20          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, after_read         # if (bytes_read <= 0) break;

        lb $t0, -20($fp)             # -.  if (c == '\n')
        bne $t0, '\n', append        # -'  (else: append)

        # newline: emit_if_new; curLen = 0
        jal emit_if_new              # emit_if_new();
        sw $zero, curLen             # cur_len = 0;
        j read_loop
# doc-region-end main to newline

append:
        # if (cur_len < 1024) cur_line[cur_len] = c; cur_len++
        lw $t2, curLen               # -.  else if (cur_len < LINEMAX)
        li $t3, 1024                 #  |
        bge $t2, $t3, read_loop      # -'
        la $t3, curLine              # -.  cur_line[cur_len] = c; cur_len++;
        add $t3, $t3, $t2            #  |  &cur_line[cur_len]
        sb $t0, ($t3)                #  |  ($t0 still holds c)
        addi $t2, $t2, 1             #  |
        sw $t2, curLen               # -'
        j read_loop

after_read:
        # if (cur_len > 0) emit_if_new
        lw $t2, curLen               # -.  if (cur_len > 0) emit_if_new();
        blez $t2, close_and_exit     #  |
        jal emit_if_new              # -'

close_and_exit:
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
        li $v0, 4                    # -.  print_string(errMsg);
        la $a0, errMsg               #  |
        syscall                      # -'
        li $v0, 4                    # -.  print_string(argv[1]);
        lw $a0, -16($fp)             #  |  argv1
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


# void emit_if_new(void)
#
#  SYMBOL TABLE (routine: emit_if_new)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  i           | -12($fp)    | $t5 (copy) | int32_t   |   4   | copy index into prev_line
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal lines_equal
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  If there is no previous line yet, or cur_line differs from prev_line,
#  writes cur_line + '\n' and copies cur_line into prev_line.  Works on the
#  .data globals (see the global table).
emit_if_new:
        addiu $sp, $sp, -12
        sw $ra, 8($sp)               # -> -4($fp)
        sw $fp, 4($sp)               # -> -8($fp)
        addiu $fp, $sp, 12

        lw $t1, prevLen              # -.  if (prev_len < 0 ||
        bltz $t1, do_emit            #  |  (no previous line yet: emit)
        la $a0, curLine              #  |      !lines_equal(cur_line, cur_len,
        lw $a1, curLen               #  |                   prev_line,
        la $a2, prevLine             #  |                   prev_len))
        lw $a3, prevLen              #  |
        jal lines_equal              #  |
        bnez $v0, emit_return        # -'  (equal: nothing to do)

do_emit:
        # write(STDOUT, curLine, curLen)
        li $v0, 15                   # -.  os_write(STDOUT, cur_line, cur_len);
        li $a0, 1                    #  |
        la $a1, curLine              #  |
        lw $a2, curLen               #  |
        syscall                      # -'

        # write(STDOUT, nlMsg, 1)
        li $v0, 15                   # -.  os_write(STDOUT, nlMsg, 1);
        li $a0, 1                    #  |
        la $a1, nlMsg                #  |
        li $a2, 1                    #  |
        syscall                      # -'

        # copy cur into prev
        sw $zero, -12($fp)           # for (i = 0; ...)
copy_loop:
        lw $t5, -12($fp)             # -.  i < cur_len
        lw $t1, curLen               #  |
        bge $t5, $t1, copy_done      # -'  (leave the loop when i >= cur_len)
        la $t3, curLine              # -.  prev_line[i] = cur_line[i];
        add $t6, $t3, $t5            #  |  &cur_line[i]
        lb $t8, ($t6)                #  |
        la $t4, prevLine             #  |
        add $t7, $t4, $t5            #  |  &prev_line[i]
        sb $t8, ($t7)                # -'
        lw $t5, -12($fp)             # -.  i++
        addi $t5, $t5, 1             #  |
        sw $t5, -12($fp)             # -'
        j copy_loop
copy_done:
        lw $t1, curLen               # -.  prev_len = cur_len;
        sw $t1, prevLen              # -'

emit_return:
        lw $ra, -4($fp)              # -.  return;
        lw $fp, -8($fp)              #  |  restore $ra and the caller's $fp,
        addiu $sp, $sp, 12           #  |  pop the frame
        jr $ra                       # -'


# int32_t lines_equal(const char* left, int32_t left_length,
#                        const char* right, int32_t right_length)
#
#  SYMBOL TABLE (routine: lines_equal)
#
#  C variable   | memory addr | register   | C type       | bytes | role / notes
#  -------------+-------------+------------+--------------+-------+---------------------------
#  left         | -8($fp)     | $a0, $t3   | const char * |   4   | first line (arrives in $a0)
#  left_length  | -12($fp)    | $a1, $t1   | int32_t      |   4   | its length (arrives in $a1)
#  right        | -16($fp)    | $a2, $t4   | const char * |   4   | second line (arrives in $a2)
#  right_length | -20($fp)    | $a3, $t2   | int32_t      |   4   | its length (arrives in $a3)
#  i            | -24($fp)    | $t5 (copy) | int32_t      |   4   | compare index
#  (saved $fp)  | -4($fp)     | —          | frame ptr    |   4   | caller's frame pointer
#
#  Returns $v0 = 1 if the lines are equal, 0 if not.  lines_equal makes no
#  `jal`, so it keeps its return address in $ra and saves only $fp.
lines_equal:
        addiu $sp, $sp, -24
        sw $fp, 20($sp)              # -> -4($fp)
        addiu $fp, $sp, 24
        sw $a0, -8($fp)              # left (arrives in $a0)
        sw $a1, -12($fp)             # left_length (arrives in $a1)
        sw $a2, -16($fp)             # right (arrives in $a2)
        sw $a3, -20($fp)             # right_length (arrives in $a3)

        lw $t1, -12($fp)             # -.  if (left_length != right_length)
        lw $t2, -20($fp)             #  |      return 0;
        bne $t1, $t2, le_no          # -'
        sw $zero, -24($fp)           # for (i = 0; ...)
le_loop:
        lw $t5, -24($fp)             # -.  i < left_length
        lw $t1, -12($fp)             #  |
        bge $t5, $t1, le_yes         # -'  (i >= left_length: all equal)
        lw $t3, -8($fp)              # -.  if (left[i] != right[i]) return 0;
        add $t6, $t3, $t5            #  |  &left[i]
        lb $t8, ($t6)                #  |
        lw $t4, -16($fp)             #  |
        add $t7, $t4, $t5            #  |  &right[i]
        lb $t9, ($t7)                #  |
        bne $t8, $t9, le_no          # -'
        lw $t5, -24($fp)             # -.  i++
        addi $t5, $t5, 1             #  |
        sw $t5, -24($fp)             # -'
        j le_loop
le_yes:
        li $v0, 1                    # -.  return 1;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr $ra                       # -'
le_no:
        li $v0, 0                    # -.  return 0;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr $ra                       # -'
