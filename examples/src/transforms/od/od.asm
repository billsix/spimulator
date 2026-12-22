# (MIT license abbreviated)


# C source — see od.c
#
#     od -c-style dump: 16 bytes per row, each byte as 3-char
#     printable/escape/octal, leading 7-digit octal offset.


# Invocations:
#   spimulator -f od.asm                     # reads stdin
#   spimulator -f od.asm -                   # reads stdin (explicit "-")
#   spimulator -f od.asm /etc/services       # reads the file
#   printf 'hi\t\\\n' | spimulator -f od.asm # see the per-byte escapes


#PURPOSE:  Hex/octal dump with per-byte formatted output.  Row-oriented output
#          + character escapes.
#
#          ONE PROCEDURE PER C FUNCTION: the C's print_offset and print_byte_c
#          are the procedures print_offset and print_byte_c below, which main
#          calls with `jal`, and the C's my_main is main.  Each has its own
#          SYMBOL TABLE; the .data labels have the global one.  A bracket in
#          the comment column (-. | -') joins the instructions of one C
#          statement, its C on the first line.
#
#          STACK-VISIBLE STYLE: main's C locals — fd, the argv[1] path, the
#          running byte `offset`, the within-row `col`, and the read byte `c`
#          (os_read gets its address) — live in stack slots; a scratch register
#          holds only a working COPY.  main makes jals
#          (print_offset, print_byte_c), so it saves $ra.  print_offset keeps
#          offset, i and its 8-byte buf[] in its own frame; print_byte_c keeps
#          byte in its frame and prints the esc_* strings from .data.  Neither
#          makes a jal, so each saves only $fp.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type | bytes | role / notes
#  ------------+------------------+----------+--------+-------+---------------------------
#  usageMsg    | usageMsg (.data) | —        | char[] |  20   | "usage: od [FILE|-]\n"
#  errMsg      | errMsg (.data)   | —        | char[] |  17   | "od: cannot open "
#  nlMsg       | nlMsg (.data)    | —        | char[] |   2   | "\n", after the file name
#  spc         | spc (.data)      | —        | char[] |   2   | " " (not referenced)
#  esc_0       | esc_0 (.data)    | —        | char[] |   5   | "  \0", print_byte_c's NUL escape
#  esc_b       | esc_b (.data)    | —        | char[] |   5   | "  \b"
#  esc_t       | esc_t (.data)    | —        | char[] |   5   | "  \t"
#  esc_n       | esc_n (.data)    | —        | char[] |   5   | "  \n"
#  esc_v       | esc_v (.data)    | —        | char[] |   5   | "  \v"
#  esc_f       | esc_f (.data)    | —        | char[] |   5   | "  \f"
#  esc_r       | esc_r (.data)    | —        | char[] |   5   | "  \r"
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  open_file   | —           | (a branch) | int       |   —   | the bne/beq on argv[1] below: falling into the open is open_file == 1
#  argc        | —           | $a0        | int       |   4   | entry only; tested by the dispatch
#  fd          | -12($fp)    | $t0 (copy) | int       |   4   | STDIN (0) or opened file descriptor
#  argv1       | -16($fp)    | $t0 (copy) | char *    |   4   | argv[1]; "-"/FILE, kept for error msg
#  offset      | -20($fp)    | $t1 (copy) | int       |   4   | bytes dumped so far
#  col         | -24($fp)    | $t0 (copy) | int       |   4   | bytes in the current row (0..15)
#  c           | -28($fp)    | —          | char      |   1   | read byte's stack slot; &c passed to os_read
#  bytes_read  | —           | $v0        | long      |   4   | os_read's return; <= 0 ends the loop
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal print_offset / print_byte_c
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  No #CANONICAL block: od's rows carry fixed column spacing (and a trailing
#  offset line) that a comment anchor would have to reproduce exactly; gated by
#  before/after output equivalence.

        .data
usageMsg:   .asciiz "usage: od [FILE|-]\n"
errMsg:     .asciiz "od: cannot open "
nlMsg:      .asciiz "\n"
spc:        .asciiz " "
esc_0:      .asciiz "  \1340"
esc_b:      .asciiz "  \134b"
esc_t:      .asciiz "  \134t"
esc_n:      .asciiz "  \134n"
esc_v:      .asciiz "  \134v"
esc_f:      .asciiz "  \134f"
esc_r:      .asciiz "  \134r"

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -28
        sw $ra, 24($sp)              # -> -4($fp)
        sw $fp, 20($sp)              # -> -8($fp)
        addiu $fp, $sp, 28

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
        sw $zero, -20($fp)           # offset = 0;
        sw $zero, -24($fp)           # col = 0;

read_loop:
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        addiu $a1, $fp, -28          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, after_read         # if (bytes_read <= 0) break;

        # if col == 0: print offset
        lw $t0, -24($fp)             # -.  if (col == 0)
        bnez $t0, after_offset       # -'
        lw $a0, -20($fp)             # -.  print_offset(offset);
        jal print_offset             # -'

after_offset:
        lbu $a0, -28($fp)            # -.  print_byte_c((unsigned char)c);
        jal print_byte_c             # -'

        lw $t0, -24($fp)             # -.  col++;
        addi $t0, $t0, 1             #  |
        sw $t0, -24($fp)             # -'
        lw $t1, -20($fp)             # -.  offset++;
        addi $t1, $t1, 1             #  |
        sw $t1, -20($fp)             # -'
        lw $t0, -24($fp)             # -.  if (col == 16)
        li $t2, 16                   #  |
        bne $t0, $t2, read_loop      # -'
        # row full -> newline + reset col
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'
        sw $zero, -24($fp)           # col = 0;
        j read_loop

after_read:
        # if (col > 0) print '\n'
        lw $t0, -24($fp)             # -.  if (col > 0) print_char('\n');
        blez $t0, print_final_offset #  |
        li $a0, '\n'                 #  |
        li $v0, 11                   #  |
        syscall                      # -'

print_final_offset:
        lw $a0, -20($fp)             # -.  print_offset(offset);
        jal print_offset             # -'
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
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
        addiu $sp, $sp, 28           #  |  pop the frame
        jr $ra                       # -'

open_failed:
        li $v0, 4                    # -.  print_string("od: cannot open ");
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
        li $v0, 4                    # -.  print_string("usage: od [FILE|-]\n");
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  (exit2 with status 1)
        syscall                      # -'


# static void print_offset(int offset)
#
#  SYMBOL TABLE (routine: print_offset)
#
#  C variable  | memory addr   | register   | C type    | bytes | role / notes
#  ------------+---------------+------------+-----------+-------+---------------------------
#  offset      | -8($fp)       | $a0, $t0   | int       |   4   | value to print (arrives in $a0); shifted down
#  i           | -12($fp)      | $t1 (copy) | int       |   4   | buf index, 6 down to 0
#  buf[]       | -20..-13($fp) | —          | char[8]   |   8   | 7 octal digits + NUL; buf is -20($fp)
#  (saved $fp) | -4($fp)       | —          | frame ptr |   4   | caller's frame pointer
#
#  Prints offset as 7 octal digits, zero-padded.  print_offset makes no
#  `jal` (only a syscall), so it saves only $fp.
print_offset:
        addiu $sp, $sp, -20
        sw $fp, 16($sp)              # -> -4($fp)
        addiu $fp, $sp, 20
        sw $a0, -8($fp)              # offset (arrives in $a0)

        sb $zero, -13($fp)           # buf[7] = 0;  (buf[7] is -20+7)
        li $t1, 6                    # -.  for (i = 6; ...)
        sw $t1, -12($fp)             # -'
po_loop:
        lw $t1, -12($fp)             # -.  i >= 0
        bltz $t1, po_print           # -'  (leave the loop when i < 0)
        lw $t0, -8($fp)              # -.  buf[i] = '0' + (offset & 7);
        andi $t2, $t0, 7             #  |  offset & 7
        addi $t2, $t2, 48            #  |  '0' + digit
        addiu $t3, $fp, -20          #  |  buf
        add $t3, $t3, $t1            #  |  &buf[i]
        sb $t2, ($t3)                # -'
        lw $t0, -8($fp)              # -.  offset >>= 3;
        sra $t0, $t0, 3              #  |
        sw $t0, -8($fp)              # -'
        lw $t1, -12($fp)             # -.  i--
        addi $t1, $t1, -1            #  |
        sw $t1, -12($fp)             # -'
        j po_loop
po_print:
        addiu $a0, $fp, -20          # -.  print_string(buf);
        li $v0, 4                    #  |
        syscall                      # -'
        lw $fp, -4($fp)              # -.  return;  (restore caller's $fp,
        addiu $sp, $sp, 20           #  |  pop the frame, jump back to main)
        jr $ra                       # -'


# static void print_byte_c(unsigned char byte)
#
#  SYMBOL TABLE (routine: print_byte_c)
#
#  C variable  | memory addr | register   | C type        | bytes | role / notes
#  ------------+-------------+------------+---------------+-------+---------------------------
#  byte        | -8($fp)     | $a0, $t0   | unsigned char |   4   | the byte to show (arrives in $a0); word slot
#  (saved $fp) | -4($fp)     | —          | frame ptr     |   4   | caller's frame pointer
#
#  Emits a 4-char column per byte (od -c's convention): an escape, a
#  printable char after three spaces, or a space and 3 octal digits.
#  print_byte_c makes no `jal` (only syscalls), so it saves only $fp; every
#  `return;` jumps to the one epilogue at pb_return.
print_byte_c:
        addiu $sp, $sp, -8
        sw $fp, 4($sp)               # -> -4($fp)
        addiu $fp, $sp, 8
        andi $a0, $a0, 0xff          # -.  byte (arrives in $a0)
        sw $a0, -8($fp)              # -'

        lw $t0, -8($fp)              # -.  if (byte == '\0')
        beqz $t0, pb_0               # -'
        li $t1, 8                    # -.  if (byte == '\b')
        beq $t0, $t1, pb_b           # -'
        li $t1, 9                    # -.  if (byte == '\t')
        beq $t0, $t1, pb_t           # -'
        li $t1, 10                   # -.  if (byte == '\n')
        beq $t0, $t1, pb_n           # -'
        li $t1, 11                   # -.  if (byte == '\v')
        beq $t0, $t1, pb_v           # -'
        li $t1, 12                   # -.  if (byte == '\f')
        beq $t0, $t1, pb_f           # -'
        li $t1, 13                   # -.  if (byte == '\r')
        beq $t0, $t1, pb_r           # -'
        li $t1, 32                   # -.  if (byte >= 0x20 && byte < 0x7f)
        blt $t0, $t1, pb_octal       #  |
        li $t1, 127                  #  |
        bge $t0, $t1, pb_octal       # -'
        # Printable
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $a0, -8($fp)              # -.  print_char((char)byte);
        li $v0, 11                   #  |
        syscall                      # -'
        j pb_return                  # return;

pb_0:
        la $a0, esc_0                # -.  print_string("  \\0");
        li $v0, 4                    #  |
        syscall                      # -'
        j pb_return                  # return;
pb_b:
        la $a0, esc_b                # -.  print_string("  \\b");
        li $v0, 4                    #  |
        syscall                      # -'
        j pb_return                  # return;
pb_t:
        la $a0, esc_t                # -.  print_string("  \\t");
        li $v0, 4                    #  |
        syscall                      # -'
        j pb_return                  # return;
pb_n:
        la $a0, esc_n                # -.  print_string("  \\n");
        li $v0, 4                    #  |
        syscall                      # -'
        j pb_return                  # return;
pb_v:
        la $a0, esc_v                # -.  print_string("  \\v");
        li $v0, 4                    #  |
        syscall                      # -'
        j pb_return                  # return;
pb_f:
        la $a0, esc_f                # -.  print_string("  \\f");
        li $v0, 4                    #  |
        syscall                      # -'
        j pb_return                  # return;
pb_r:
        la $a0, esc_r                # -.  print_string("  \\r");
        li $v0, 4                    #  |
        syscall                      # -'
        j pb_return                  # return;

pb_octal:
        # 3-digit octal
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, -8($fp)              # -.  print_char('0' + ((byte >> 6) & 7));
        srl $t2, $t0, 6              #  |
        andi $t2, $t2, 7             #  |
        addi $a0, $t2, 48            #  |
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, -8($fp)              # -.  print_char('0' + ((byte >> 3) & 7));
        srl $t2, $t0, 3              #  |
        andi $t2, $t2, 7             #  |
        addi $a0, $t2, 48            #  |
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, -8($fp)              # -.  print_char('0' + (byte & 7));
        andi $t2, $t0, 7             #  |
        addi $a0, $t2, 48            #  |
        li $v0, 11                   #  |
        syscall                      # -'

pb_return:
        lw $fp, -4($fp)              # -.  return;  (restore caller's $fp,
        addiu $sp, $sp, 8            #  |  pop the frame, jump back to main)
        jr $ra                       # -'
