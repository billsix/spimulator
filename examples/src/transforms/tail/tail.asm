# (MIT license abbreviated)


# C source — see tail.c
#
#     Ring buffer of N line slots (max N=64, line max 1024).
#     Write-index modulo N keeps the last N complete lines.


# Invocations:
#   spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f tail.asm                       # stdin, last 10 lines
#   spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f tail.asm -n 3                  # stdin, last 3 lines
#   spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f tail.asm -n 5 /etc/services    # file, last 5 lines
#   seq 1 100 | spimulator -f ../../string-to-int.asm -f ../../lib/libstr/libstr.asm -f tail.asm -n 4      # pipe in, last 4 lines


#PURPOSE:  tail -n N [FILE|-] via a ring buffer.
#
#          ONE PROCEDURE PER C FUNCTION: the C's one function, my_main, is
#          main.  The library functions it calls are shared files loaded
#          first: strcmp from ../../lib/libstr/libstr.asm and parse_int from
#          ../../string-to-int.asm, each reached with `jal`.  main has its
#          own SYMBOL TABLE; the .data labels have the global one.  A bracket in the comment column
#          (-. | -') joins the instructions of one C statement, its C on the
#          first line.
#
#          STACK-VISIBLE STYLE: all of main's C locals — fd, the line count n,
#          the file_arg pointer, the argv vector, the ring write index `slot`,
#          the `total` line count and the read byte `c` (os_read gets its
#          address) — live in stack slots; a scratch
#          register holds only a working COPY.  Homing them also frees
#          the emit phase's count/start/i to be plain transients (the old version
#          had to juggle $s* registers there).  The ring buffer, its per-slot
#          lengths, the current-line buffer and its length cur_line_len are
#          file-scope, so they stay in .data.  main makes jals (strcmp,
#          parse_int), so it saves $ra.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable    | memory addr        | register | C type         | bytes | role / notes
#  --------------+--------------------+----------+----------------+-------+---------------------------
#  usageMsg      | usageMsg (.data)   | —        | char[]         |  29   | "usage: tail [-n N] [FILE|-]\n"
#  badNMsg       | badNMsg (.data)    | —        | char[]         |  23   | "tail: N must be 1..64\n"
#  errMsg        | errMsg (.data)     | —        | char[]         |  19   | "tail: cannot open "
#  nlMsg         | nlMsg (.data)      | —        | char[]         |   2   | "\n", after each line
#  flagN         | flagN (.data)      | —        | char[]         |   3   | "-n", compared by strcmp
#  dashStr       | dashStr (.data)    | —        | char[]         |   2   | "-", compared by strcmp
#  ring[]        | ring (.data)       | —        | char[65536]    | 65536 | file-scope: 64 line slots of 1024 bytes
#  ring_len[]    | ringLen (.data)    | —        | int[64]        |  256  | file-scope per-slot lengths
#  cur_line_len  | curLineLen (.data) | —        | int            |   4   | file-scope: bytes in the current line ($t8 copy)
#  cur_line[]    | curLine (.data)    | —        | char[1024]     | 1024  | file-scope current line
#
#  SYMBOL TABLE (routine: main)
#
#  C variable    | memory addr    | register   | C type    | bytes | role / notes
#  --------------+----------------+------------+-----------+-------+---------------------------
#  argc          | —              | $a0        | int       |   4   | entry only; tested by the dispatch
#  fd            | -12($fp)       | $t0 (copy) | int       |   4   | STDIN (0) or opened file descriptor
#  n             | -16($fp)       | $t1 (copy) | int       |   4   | number of trailing lines (1..64)
#  file_arg      | -20($fp)       | $t0 (copy) | char *    |   4   | NULL, dashStr, or FILE from argv
#  argv          | -24($fp)       | $t0 (copy) | char **   |   4   | entry $a1, kept across the jals
#  slot          | -28($fp)       | $t7 (copy) | int       |   4   | ring write index (mod n)
#  total         | -32($fp)       | $t7 (copy) | int       |   4   | total lines committed
#  c             | -36($fp)       | —          | char      |   1   | read byte's stack slot; &c passed to os_read
#  bytes_read    | —              | $v0        | long      |   4   | os_read's return; <= 0 ends the loop
#  i             | —              | $t4        | int       |   4   | transient: copy index, then emit index
#  count         | —              | $t2        | int       |   4   | transient: min(total, n), lines to emit
#  start         | —              | $t3        | int       |   4   | transient: oldest slot to emit
#  s             | —              | $t5        | int       |   4   | transient: (start + i) % n
#  (saved $ra)   | -4($fp)        | —          | code addr |   4   | jal strcmp / parse_int
#  (saved $fp)   | -8($fp)        | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  load: ../../string-to-int.asm ../../lib/libstr/libstr.asm
#  args: -n 2
#  stdin: transforms/tail/tail.input
#  stdout:
#  | 4
#  | 5

        .data
usageMsg:   .asciiz "usage: tail [-n N] [FILE|-]\n"
badNMsg:    .asciiz "tail: N must be 1..64\n"
errMsg:     .asciiz "tail: cannot open "
nlMsg:      .asciiz "\n"
flagN:      .asciiz "-n"
ring:       .space 65536            # 64 lines * 1024 bytes
ringLen:    .space 256              # 64 ints
curLineLen: .word 0                 # int cur_line_len = 0;
curLine:    .space 1024
dashStr:    .asciiz "-"               # last: ringLen above stays word-aligned

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -36
        sw $ra, 32($sp)              # -> -4($fp)
        sw $fp, 28($sp)              # -> -8($fp)
        addiu $fp, $sp, 36

        li $t0, 0                    # -.  int fd = STDIN;
        sw $t0, -12($fp)             # -'  (STDIN is 0)
        li $t0, 10                   # -.  int n = 10;
        sw $t0, -16($fp)             # -'
        sw $zero, -20($fp)           # const char* file_arg = 0;
        sw $a1, -24($fp)             # argv, kept across the jals

        li $t0, 1                    # -.  if (argc == 1)
        beq $a0, $t0, after_argv     # -'  (defaults)
        li $t0, 2                    # -.  else if (argc == 2)
        beq $a0, $t0, argc_2         # -'
        li $t0, 3                    # -.  else if (argc == 3 && ...)
        beq $a0, $t0, argc_3         # -'
        li $t0, 4                    # -.  else if (argc == 4 && ...)
        beq $a0, $t0, argc_4         # -'
        j usage                      # else: the usage message

argc_2:
        lw $t0, -24($fp)             # -.  file_arg = argv[1];
        lw $t0, 4($t0)               #  |
        sw $t0, -20($fp)             # -'
        j after_argv

argc_3:
        # tail -n N (no file)
        lw $t0, -24($fp)             # -.  strcmp(argv[1], flagN) == 0
        lw $a0, 4($t0)               #  |  argv[1]
        la $a1, flagN                #  |
        jal strcmp                   #  |
        bnez $v0, usage              # -'  (not "-n": the usage else)
        lw $t0, -24($fp)             # -.  n = parse_int(argv[2]);
        lw $a0, 8($t0)               #  |  argv[2]
        jal parse_int                #  |
        sw $v0, -16($fp)             # -'
        j after_argv

argc_4:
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

after_argv:
        # bounds: 1 <= n <= 64
        lw $t1, -16($fp)             # -.  if (n < 1 || n > MAX_N)
        li $t0, 1                    #  |
        blt $t1, $t0, badn           #  |
        li $t0, 64                   #  |  MAX_N
        bgt $t1, $t0, badn           # -'

        # if file_arg names a file (not "-"), open it
        lw $t0, -20($fp)             # -.  if (file_arg &&
        beqz $t0, read_setup         #  |      strcmp(file_arg, dashStr) != 0)
        lw $a0, -20($fp)             #  |  (no file_arg: stdin)
        la $a1, dashStr              #  |
        jal strcmp                   #  |
        beqz $v0, read_setup         # -'  (file_arg is "-": stdin)
        lw $a0, -20($fp)             # -.  fd = (int)os_open(file_arg,
        li $v0, 13                   #  |       OS_O_RDONLY, 0);
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        sw $v0, -12($fp)             # -'
        lw $t0, -12($fp)             # -.  if (fd < 0)
        bltz $t0, open_failed        # -'

read_setup:
        li $t0, 0                    # -.  slot = 0;
        sw $t0, -28($fp)             # -'
        sw $t0, -32($fp)             # total = 0;

read_loop:
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        addiu $a1, $fp, -36          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, after_read         # if (bytes_read <= 0) break;

        lb $t0, -36($fp)             # -.  if (c == '\n')
        bne $t0, '\n', append_char   # -'  (else: append_char)

        # newline: commit cur_line to the ring at `slot`
        lw $t7, -28($fp)             # -.  for (i = 0; i < cur_line_len; i++)
        sll $t1, $t7, 10             #  |  slot * 1024
        la $t2, ring                 #  |
        add $t2, $t2, $t1            #  |  &ring[slot * LINEMAX]
        la $t3, curLine              #  |
        li $t4, 0                    #  |  i = 0
        lw $t8, curLineLen           # -'  cur_line_len
copy_in:
        bge $t4, $t8, copy_in_done   # (leave the loop when i >= cur_line_len)
        add $t5, $t3, $t4            # -.  ring[slot * LINEMAX + i] = cur_line[i];
        lb $t6, ($t5)                #  |  cur_line[i]
        add $t5, $t2, $t4            #  |
        sb $t6, ($t5)                # -'
        addi $t4, $t4, 1             # i++
        j copy_in
copy_in_done:
        # ringLen[slot] = cur_line_len
        lw $t7, -28($fp)             # -.  ring_len[slot] = cur_line_len;
        sll $t1, $t7, 2              #  |  slot * 4
        la $t2, ringLen              #  |
        add $t2, $t2, $t1            #  |  &ring_len[slot]
        lw $t8, curLineLen           #  |
        sw $t8, ($t2)                # -'

        # slot = (slot + 1) % n
        lw $t7, -28($fp)             # -.  slot = (slot + 1) % n;
        addi $t7, $t7, 1             #  |
        lw $t1, -16($fp)             #  |  n
        rem $t7, $t7, $t1            #  |
        sw $t7, -28($fp)             # -'
        lw $t7, -32($fp)             # -.  total++;
        addi $t7, $t7, 1             #  |
        sw $t7, -32($fp)             # -'
        sw $zero, curLineLen           # cur_line_len = 0;
        j read_loop

append_char:
        # if (cur_line_len < 1024) cur_line[cur_line_len] = c; cur_line_len++
        lw $t8, curLineLen           # -.  else if (cur_line_len < LINEMAX)
        li $t1, 1024                 #  |
        bge $t8, $t1, read_loop      # -'
        la $t1, curLine              # -.  cur_line[cur_line_len] = c; cur_line_len++;
        add $t1, $t1, $t8            #  |
        sb $t0, ($t1)                #  |  ($t0 still holds c)
        addi $t8, $t8, 1             #  |
        sw $t8, curLineLen           # -'
        j read_loop

after_read:
        # count = min(total, n), and the oldest line's slot
        lw $t6, -32($fp)             # -.  if (total <= n)
        lw $t7, -16($fp)             #  |
        ble $t6, $t7, full_history   # -'
        move $t2, $t7                # count = n
        lw $t3, -28($fp)             # start = slot
        j emit_loop_setup
full_history:
        move $t2, $t6                # count = total
        li $t3, 0                    # start = 0

emit_loop_setup:
        li $t4, 0                    # for (i = 0; ...)  ($t2=count, $t3=start)

emit_loop:
        bge $t4, $t2, after_ring_emit # (leave the loop when i >= count)

        # s = (start + i) % n
        add $t5, $t3, $t4            # -.  s = (start + i) % n;
        lw $t7, -16($fp)             #  |  n
        rem $t5, $t5, $t7            # -'

        # write ring[s], ringLen[s] bytes
        sll $t6, $t5, 10             # -.  os_write(STDOUT, &ring[s * LINEMAX],
        la $t7, ring                 #  |           ring_len[s]);
        add $t7, $t7, $t6            #  |  &ring[s * LINEMAX]
        sll $t6, $t5, 2              #  |
        la $t8, ringLen              #  |
        add $t8, $t8, $t6            #  |
        lw $t9, ($t8)                #  |  ring_len[s]
        li $v0, 15                   #  |
        li $a0, 1                    #  |  STDOUT
        move $a1, $t7                #  |
        move $a2, $t9                #  |
        syscall                      # -'

        li $v0, 15                   # -.  os_write(STDOUT, nlMsg, 1);
        li $a0, 1                    #  |
        la $a1, nlMsg                #  |
        li $a2, 1                    #  |
        syscall                      # -'

        addi $t4, $t4, 1             # i++
        j emit_loop

after_ring_emit:
        # Trailing partial line if any
        lw $t8, curLineLen           # -.  if (cur_line_len > 0)
        blez $t8, close_and_exit     # -'
        li $v0, 15                   # -.  os_write(STDOUT, cur_line,
        li $a0, 1                    #  |           cur_line_len);
        la $a1, curLine              #  |
        lw $a2, curLineLen           #  |  cur_line_len
        syscall                      # -'
        li $v0, 15                   # -.  os_write(STDOUT, nlMsg, 1);
        li $a0, 1                    #  |
        la $a1, nlMsg                #  |
        li $a2, 1                    #  |
        syscall                      # -'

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
        addiu $sp, $sp, 36           #  |  pop the frame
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

badn:
        li $v0, 4                    # -.  print_string(badNMsg);
        la $a0, badNMsg              #  |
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
