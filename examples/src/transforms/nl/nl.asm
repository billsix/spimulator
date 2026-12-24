# (MIT license abbreviated)


# C source — see nl.c
#
#     for each line: print "     N\t<line>" with N right-aligned
#     in 6 chars, then \t, then the line itself.


# Invocations:
#   spimulator -f nl.asm             # reads stdin
#   spimulator -f nl.asm -           # reads stdin (explicit "-")
#   spimulator -f nl.asm /etc/motd   # reads the file


#PURPOSE:  Number lines.  Width-padded int output via a `print_padded` helper
#          that counts digits and emits leading spaces.
#
#          ONE PROCEDURE PER C FUNCTION: the C's print_padded is the
#          procedure print_padded below, which main calls with `jal`, and the
#          C's my_main is main.  Each has its own SYMBOL TABLE; the .data
#          labels have the global one.  A bracket in the comment column
#          (-. | -') joins the instructions of one C statement, its C on the
#          first line.
#
#          STACK-VISIBLE STYLE: main's C locals — fd, the argv[1] path, the
#          running line number `line_num`, the `line_started` flag, and the read
#          byte `c` (os_read gets its address) — live in stack slots; a scratch
#          register holds only a working COPY.  main makes `jal print_padded`,
#          so it saves $ra.  print_padded keeps its two parameters and four
#          locals in its own frame and makes no jal, so it saves only $fp.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable    | memory addr      | register | C type    | bytes | role / notes
#  --------------+------------------+----------+-----------+-------+---------------------------
#  usageMsg      | usageMsg (.data) | —        | char[]    |  20   | "usage: nl [FILE|-]\n"
#  errMsg        | errMsg (.data)   | —        | char[]    |  17   | "nl: cannot open "
#  nlMsg         | nlMsg (.data)    | —        | char[]    |   2   | "\n", after the file name
#
#  SYMBOL TABLE (routine: main)
#
#  C variable    | memory addr | register   | C type    | bytes | role / notes
#  --------------+-------------+------------+-----------+-------+---------------------------
#  open_file     | —           | (a branch) | int32_t   |   —   | the bne/beq on argv[1] below: falling into the open is open_file == 1
#  argc          | —           | $a0        | int       |   4   | entry only; tested by the dispatch
#  fd            | -12($fp)    | $t0 (copy) | int32_t   |   4   | STDIN (0) or opened file descriptor
#  argv1         | -16($fp)    | $t0 (copy) | char *    |   4   | argv[1]; "-"/FILE, kept for error msg
#  line_num      | -20($fp)    | $t0 (copy) | int32_t   |   4   | current line number (1-based)
#  line_started  | -24($fp)    | $t0 (copy) | int32_t   |   4   | has the current line's number been printed?
#  c             | -28($fp)    | —          | char      |   1   | read byte's stack slot; &c passed to os_read
#  bytes_read    | —           | $v0        | int32_t   |   4   | os_read's return; <= 0 ends the loop
#  (saved $ra)   | -4($fp)     | —          | code addr |   4   | jal print_padded
#  (saved $fp)   | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  No #CANONICAL block: each line is prefixed with a right-aligned number and a
#  tab ("     1\t..."), significant leading whitespace a comment anchor can't
#  carry.  Gated by before/after output equivalence.

        .data
usageMsg:   .asciiz "usage: nl [FILE|-]\n"
errMsg:     .asciiz "nl: cannot open "
nlMsg:      .asciiz "\n"

        .text
        .globl main
# doc-region-begin main to line number
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -28
        sw $ra, 24($sp)              # -> -4($fp)
        sw $fp, 20($sp)              # -> -8($fp)
        addiu $fp, $sp, 28

        li $t0, 0                    # -.  int32_t fd = STDIN;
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
        lw $a0, -16($fp)             # -.  fd = (int32_t)os_open(argv[1],
        li $v0, 13                   #  |       OS_O_RDONLY, 0);
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        sw $v0, -12($fp)             # -'
        lw $t0, -12($fp)             # -.  if (fd < 0)
        bltz $t0, open_failed        # -'

read_setup:
        li $t0, 1                    # -.  line_num = 1;
        sw $t0, -20($fp)             # -'
        li $t0, 0                    # -.  line_started = 0;
        sw $t0, -24($fp)             # -'

read_loop:
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -12($fp)             #  |  fd
        addiu $a1, $fp, -28          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, after_read         # if (bytes_read <= 0) break;

        # if (!line_started) print padded N + '\t'
        lw $t0, -24($fp)             # -.  if (!line_started)
        bnez $t0, emit_char          # -'
        lw $a0, -20($fp)             # -.  print_padded(line_num, PADWIDTH);
        li $a1, 6                    #  |  PADWIDTH is 6
        jal print_padded             # -'
        li $a0, '\t'                 # -.  print_char('\t');
        li $v0, 11                   #  |
        syscall                      # -'
        li $t0, 1                    # -.  line_started = 1;
        sw $t0, -24($fp)             # -'
# doc-region-end main to line number

emit_char:
        lb $a0, -28($fp)             # -.  print_char(c);
        li $v0, 11                   #  |
        syscall                      # -'
        bne $a0, '\n', read_loop     # if (c == '\n')
        lw $t0, -20($fp)             # -.  line_num++;
        addi $t0, $t0, 1             #  |
        sw $t0, -20($fp)             # -'
        li $t0, 0                    # -.  line_started = 0;
        sw $t0, -24($fp)             # -'
        j read_loop

after_read:
        lw $t0, -12($fp)             # -.  if (fd != STDIN) os_close(fd);
        beqz $t0, exit_ok            #  |
        li $v0, 16                   #  |
        lw $a0, -12($fp)             #  |
        syscall                      # -'
exit_ok:
        li $v0, 0                    # -.  return 0;
        lw $ra, -4($fp)              #  |  restore $ra
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 28           #  |  pop the frame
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


# void print_padded(int32_t number, int32_t width)
#
#  SYMBOL TABLE (routine: print_padded)
#
#  C variable    | memory addr | register   | C type    | bytes | role / notes
#  --------------+-------------+------------+-----------+-------+---------------------------
#  number        | -8($fp)     | $a0        | int32_t   |   4   | the value to print (arrives in $a0)
#  width         | -12($fp)    | $a1, $t0   | int32_t   |   4   | the field width (arrives in $a1)
#  digits        | -16($fp)    | $t0 (copy) | int32_t   |   4   | decimal digits in number
#  t             | -20($fp)    | $t1 (copy) | int32_t   |   4   | number, divided down by 10
#  i             | -24($fp)    | $t0 (copy) | int32_t   |   4   | spaces printed so far
#  spaces        | -28($fp)    | $t1 (copy) | int32_t   |   4   | width - digits
#  (saved $fp)   | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  Counts number's digits, emits (width - digits) leading spaces, then
#  print_int(number).  print_padded makes no `jal` (only syscalls), so it
#  keeps its return address in $ra and saves only $fp.
print_padded:
        addiu $sp, $sp, -28
        sw $fp, 24($sp)              # -> -4($fp)
        addiu $fp, $sp, 28
        sw $a0, -8($fp)              # number (arrives in $a0)
        sw $a1, -12($fp)             # width (arrives in $a1)

        # count digits
        li $t0, 1                    # -.  int32_t digits = 1;
        sw $t0, -16($fp)             # -'
        lw $t1, -8($fp)              # -.  int32_t t = number;
        sw $t1, -20($fp)             # -'
pp_digit_loop:
        lw $t1, -20($fp)             # -.  while (t >= 10)
        li $t2, 10                   #  |
        blt $t1, $t2, pp_have_digits # -'  (leave the loop when t < 10)
        lw $t0, -16($fp)             # -.  digits++;
        addi $t0, $t0, 1             #  |
        sw $t0, -16($fp)             # -'
        lw $t1, -20($fp)             # -.  t /= 10;
        li $t2, 10                   #  |
        div $t1, $t2                 #  |
        mflo $t1                     #  |  the quotient
        sw $t1, -20($fp)             # -'
        j pp_digit_loop

pp_have_digits:
        lw $t0, -12($fp)             # -.  spaces = width - digits;
        lw $t1, -16($fp)             #  |
        sub $t1, $t0, $t1            #  |
        sw $t1, -28($fp)             # -'
        sw $zero, -24($fp)           # for (i = 0; ...)
pp_space_loop:
        lw $t0, -24($fp)             # -.  i < spaces
        lw $t1, -28($fp)             #  |
        bge $t0, $t1, pp_print_n     # -'  (leave the loop when i >= spaces)
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, -24($fp)             # -.  i++
        addi $t0, $t0, 1             #  |
        sw $t0, -24($fp)             # -'
        j pp_space_loop

pp_print_n:
        lw $a0, -8($fp)              # -.  print_int(number);
        li $v0, 1                    #  |
        syscall                      # -'
        lw $fp, -4($fp)              # -.  return;  (restore caller's $fp,
        addiu $sp, $sp, 28           #  |  pop the frame, jump back to main)
        jr $ra                       # -'
