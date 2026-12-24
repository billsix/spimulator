# (MIT license abbreviated)


# C source — see base64.c
#
#     RFC 4648 base64 encode.  3 input bytes -> 4 output chars.
#     '=' padding for partial final group.  Wrap at 76 cols.


# Invocations:
#   spimulator -f base64.asm             # reads stdin
#   spimulator -f base64.asm -           # reads stdin (explicit "-")
#   spimulator -f base64.asm /etc/motd   # reads the file
#   echo hello | spimulator -f base64.asm


#PURPOSE:  base64 encode.  Bit packing across byte triples.
#
#          STACK-VISIBLE STYLE: the three input bytes of the current group
#          (b0/b1/b2) and the count `filled` live in main's stack frame, not in
#          registers held across the four emit calls.  fd, the argv[1] path and
#          the read byte `c` (os_read gets its address) are homed too.  The
#          wrap counter `out_col` is the C's file-scope variable, shared
#          between main and emit, so it lives in .data.
#
#          ONE PROCEDURE PER C FUNCTION: the C's emit is the procedure emit
#          below (its character in a stack slot), which main calls with
#          `jal emit`; the C's my_main is main.  main makes a `jal`, so it
#          saves $ra; emit makes none, so it saves only $fp.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type   | bytes | role / notes
#  ------------+------------------+----------+----------+-------+---------------------------
#  usageMsg    | usageMsg (.data) | —        | char[]   |  24   | "usage: base64 [FILE|-]\n"
#  errMsg      | errMsg (.data)   | —        | char[]   |  21   | "base64: cannot open "
#  nlMsg       | nlMsg (.data)    | —        | char[]   |   2   | "\n", after the failed path
#  alpha[]     | alpha (.data)    | —        | char[65] |  65   | the 64-symbol base64 alphabet
#  out_col     | out_col (.data)  | —        | int32_t  |   4   | output column (shared by main and emit; wrap at 76)
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr   | register   | C type    | bytes | role / notes
#  ------------+---------------+------------+-----------+-------+---------------------------
#  argc        | —             | $a0        | int       |   4   | entry only; tested, then dead
#  argv        | —             | $a1        | char **   |   4   | entry only; argv[1] fetched
#  open_file   | —             | (a branch) | int32_t   |   —   | the bne/beq on argv[1] below: falling into the open is open_file == 1
#  fd          | -12($fp)      | $t0 (copy) | int32_t   |   4   | STDIN (0) or opened file descriptor
#  argv1       | -16($fp)      | $t0 (copy) | char *    |   4   | argv[1]; "-"/FILE, kept for error msg
#  filled      | -20($fp)      | $t5 (copy) | int32_t   |   4   | bytes read into the current trio (0..3)
#  b0          | -24($fp)      | $t0        | int32_t   |   4   | first input byte of the group
#  b1          | -28($fp)      | $t1        | int32_t   |   4   | second input byte
#  b2          | -32($fp)      | $t2        | int32_t   |   4   | third input byte
#  c           | -36($fp)      | —          | char      |   1   | read byte's stack slot; &c passed to os_read
#  n           | —             | $v0        | int32_t   |   4   | os_read's return; <= 0 ends the group
#  (saved $ra) | -4($fp)       | —          | code addr |   4   | jal emit
#  (saved $fp) | -8($fp)       | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: transforms/base64/base64.input
#  stdout:
#  | aGVsbG8K

        .data
usageMsg:   .asciiz "usage: base64 [FILE|-]\n"
errMsg:     .asciiz "base64: cannot open "
nlMsg:      .asciiz "\n"
alpha:      .asciiz "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
out_col:    .word 0

        .text
        .globl main
# doc-region-begin main to first byte
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -36
        sw $ra, 32($sp)              # -> -4($fp)
        sw $fp, 28($sp)              # -> -8($fp)
        addiu $fp, $sp, 36

        li $t0, 0                    # -.  int32_t fd = STDIN;
        sw $t0, -12($fp)             # -'  fd = STDIN (0)
        sw $zero, -16($fp)           # argv1 = 0
        sw $zero, out_col            # out_col = 0;

        li $t0, 1                    # -.  if (argc == 2) (argc == 1: stdin)
        beq $a0, $t0, trio_loop      # -'
        li $t0, 2                    # -.  if (argc > 2)  (argc != 2 here)
        bne $a0, $t0, usage          # -'
        lw $t0, 4($a1)               # -.  argv[1]
        sw $t0, -16($fp)             # -'  argv1
        lb $t1, 0($t0)               # -.  if (argv[1][0] == '-')
        bne $t1, '-', do_open        # -'  else open_file stays 1
        lb $t1, 1($t0)               # -.  if (argv[1][1] == 0) open_file = 0;
        beq $t1, $0, trio_loop       # -'  "-" means stdin

do_open:
        lw $a0, -16($fp)             # -.  fd = (int32_t)os_open(argv[1], 0, 0);
        li $v0, 13                   #  |
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        bltz $v0, open_failed        #  |  if (fd < 0)
        sw $v0, -12($fp)             # -'  fd

trio_loop:
        # b0 = b1 = b2 = 0; filled = 0
        sw $zero, -24($fp)           # b0 = 0  (a missing byte reads as 0)
        sw $zero, -28($fp)           # b1 = 0
        sw $zero, -32($fp)           # b2 = 0
        sw $zero, -20($fp)           # filled = 0;

        # Read byte 0
        li $v0, 14                   # -.  n = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        addiu $a1, $fp, -36          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, after_b0           # if (n <= 0) break;  (then filled == 0)
        lbu $t0, -36($fp)            # -.  b0 = trio[0] = c;
        sw $t0, -24($fp)             # -'
        li $t0, 1                    # -.  filled++  (filled = 1)
        sw $t0, -20($fp)             # -'
# doc-region-end main to first byte

        # Read byte 1
        li $v0, 14                   # -.  n = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        addiu $a1, $fp, -36          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, encode             # if (n <= 0) break;
        lbu $t0, -36($fp)            # -.  b1 = trio[1] = c;
        sw $t0, -28($fp)             # -'
        li $t0, 2                    # -.  filled++  (filled = 2)
        sw $t0, -20($fp)             # -'

        # Read byte 2
        li $v0, 14                   # -.  n = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        addiu $a1, $fp, -36          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, encode             # if (n <= 0) break;
        lbu $t0, -36($fp)            # -.  b2 = trio[2] = c;
        sw $t0, -32($fp)             # -'
        li $t0, 3                    # -.  filled++  (filled = 3)
        sw $t0, -20($fp)             # -'
        j encode

after_b0:
        # No data at all -> done
        j after_all                  # if (filled == 0) break;

encode:
        # c0 = alpha[(b0 >> 2) & 0x3f]
        lw $t0, -24($fp)             # -.  emit(alpha[(b0 >> 2) & 0x3f]);
        srl $t3, $t0, 2              #  |
        andi $t3, $t3, 0x3f          #  |
        la $a0, alpha                #  |
        add $a0, $a0, $t3            #  |
        lb $a0, ($a0)                #  |
        jal emit                     # -'

        # c1 = alpha[((b0 << 4) | (b1 >> 4)) & 0x3f]
        lw $t0, -24($fp)             # -.  emit(alpha[((b0 << 4) | (b1 >> 4))
        lw $t1, -28($fp)             #  |             & 0x3f]);
        sll $t3, $t0, 4              #  |
        srl $t4, $t1, 4              #  |
        or $t3, $t3, $t4             #  |
        andi $t3, $t3, 0x3f          #  |
        la $a0, alpha                #  |
        add $a0, $a0, $t3            #  |
        lb $a0, ($a0)                #  |
        jal emit                     # -'

        # c2: if filled > 1, alpha[((b1 << 2) | (b2 >> 6)) & 0x3f] else '='
        lw $t5, -20($fp)             # -.  if (filled > 1)
        li $t3, 1                    #  |
        ble $t5, $t3, pad2           # -'
        lw $t1, -28($fp)             # -.  emit(alpha[((b1 << 2) | (b2 >> 6))
        lw $t2, -32($fp)             #  |             & 0x3f]);
        sll $t3, $t1, 2              #  |
        srl $t4, $t2, 6              #  |
        or $t3, $t3, $t4             #  |
        andi $t3, $t3, 0x3f          #  |
        la $a0, alpha                #  |
        add $a0, $a0, $t3            #  |
        lb $a0, ($a0)                #  |
        jal emit                     # -'
        j c3
pad2:
        li $a0, '='                  # -.  else emit('=');
        jal emit                     # -'

c3:
        # c3: if filled > 2, alpha[b2 & 0x3f] else '='
        lw $t5, -20($fp)             # -.  if (filled > 2)
        li $t3, 2                    #  |
        ble $t5, $t3, pad3           # -'
        lw $t2, -32($fp)             # -.  emit(alpha[b2 & 0x3f]);
        andi $t3, $t2, 0x3f          #  |
        la $a0, alpha                #  |
        add $a0, $a0, $t3            #  |
        lb $a0, ($a0)                #  |
        jal emit                     # -'
        j after_encode
pad3:
        li $a0, '='                  # -.  else emit('=');
        jal emit                     # -'

after_encode:
        # if filled < 3, we're done (final group)
        lw $t5, -20($fp)             # -.  if (filled < 3) break;
        li $t3, 3                    #  |
        beq $t5, $t3, trio_loop      # -'  (filled == 3: next group)
        j after_all

after_all:
        # if out_col > 0, print '\n'
        lw $t0, out_col              # -.  if (out_col > 0)
        blez $t0, close_and_exit     # -'
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'

close_and_exit:
        lw $t0, -12($fp)             # -.  if (fd != STDIN)
        beqz $t0, exit_ok            # -'
        li $v0, 16                   # -.  os_close(fd);
        lw $a0, -12($fp)             #  |
        syscall                      # -'
exit_ok:
        li $v0, 0                    # -.  return 0;
        lw $ra, -4($fp)              #  |  restore $ra
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 36           #  |  pop the frame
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


# void emit(char character)
#
#  SYMBOL TABLE (routine: emit)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  character   | -8($fp)     | $a0        | char      |   1   | the output char (arrives in $a0)
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  Prints character, bumps the file-scope out_col, and at 76 prints '\n' and
#  resets it.  emit makes no `jal`, so it keeps its return address in $ra and
#  saves only $fp.
emit:
        # prologue: emit's 8-byte frame
        addiu $sp, $sp, -8
        sw $fp, 4($sp)               # -> -4($fp)
        addiu $fp, $sp, 8
        sb $a0, -8($fp)              # character (arrives in $a0)

        lb $a0, -8($fp)              # -.  print_char(character);
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, out_col              # -.  out_col++;
        addi $t0, $t0, 1             #  |
        sw $t0, out_col              # -'
        lw $t0, out_col              # -.  if (out_col == 76)
        li $t1, 76                   #  |
        bne $t0, $t1, emit_done      # -'
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'
        sw $zero, out_col            # out_col = 0;
emit_done:
        lw $fp, -4($fp)              # -.  return;  (restore caller's $fp,
        addiu $sp, $sp, 8            #  |  pop the frame, jump back to main)
        jr $ra                       # -'
