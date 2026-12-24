# (MIT license abbreviated)


# C source — see cut.c
#
#     cut -c N-M [FILE|-]:  print byte positions N..M (1-indexed,
#     inclusive) of each line.


# Invocations:
#   spimulator -f cut.asm -c 1-3              # reads stdin, cols 1..3
#   spimulator -f cut.asm -c 5-10 /etc/motd   # reads the file
#   echo hello world | spimulator -f cut.asm -c 7-11   # prints "world"


#PURPOSE:  Range slicing on byte positions.  Parses "N-M" out of argv[2].
#
#          STACK-VISIBLE STYLE: main's C locals — the range lo/hi, the fd, the
#          argv vector, argc, the current line length len, and the read byte c
#          (os_read gets its address) — live in stack slots; a scratch register
#          holds only a working COPY.  The line buffer is file-scope, so it
#          stays in .data.
#
#          ONE PROCEDURE PER C FUNCTION: the C's parse_range is the procedure
#          parse_range below, which main calls with `jal`, passing &lo and &hi
#          (main's stack slots) so it can store through them; the C's my_main
#          is main.  emit_range is an asm-only helper (no C function of its
#          own): it is the C's `for (i = lo - 1; i < hi && i < len; i++)
#          print_char(line[i]);` loop, which the C writes twice.  lo/hi/len go
#          to it in $a0/$a1/$a2, and it homes its own index `i`.  main makes
#          `jal`s, so it saves $ra; parse_range and emit_range make none, so
#          each saves only $fp.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr         | register | C type     | bytes | role / notes
#  ------------+---------------------+----------+------------+-------+---------------------------
#  usageMsg    | usageMsg (.data)    | —        | char[]     |  28   | "usage: cut -c N-M [FILE|-]\n"
#  badRangeMsg | badRangeMsg (.data) | —        | char[]     |  39   | "cut: bad range; need N-M with 1<=N<=M\n"
#  errMsg      | errMsg (.data)      | —        | char[]     |  18   | "cut: cannot open "
#  nlMsg       | nlMsg (.data)       | —        | char[]     |   2   | "\n", after the failed path
#  line[]      | line (.data)        | —        | char[4096] | 4096  | file-scope line buffer
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr  | register   | C type    | bytes | role / notes
#  ------------+--------------+------------+-----------+-------+---------------------------
#  argc        | -32($fp)     | $a0 (copy) | int       |   4   | 3 or 4; homed before the jal, read for the fd choice
#  c           | -36($fp)     | —          | char      |   1   | read byte's stack slot; &c passed to os_read
#  usage_ok, range_ok, open_file and their steps: branches, not slots (each is tested once,
#              right where it is made; the comments on the branches below name them)
#  lo          | -12($fp)     | $t1 (copy) | int32_t   |   4   | range start (1-indexed)
#  hi          | -16($fp)     | $t1 (copy) | int32_t   |   4   | range end (1-indexed, inclusive)
#  fd          | -20($fp)     | $t0 (copy) | int32_t   |   4   | STDIN (0) or opened file descriptor
#  argv        | -24($fp)     | $a1 (copy) | char **   |   4   | kept for argv[2]/argv[3] + error msg
#  len         | -28($fp)     | $t2 (copy) | int32_t   |   4   | current line length
#  parsed      | —            | $v0        | int32_t   |   4   | parse_range's return; < 0 is a bad range
#  bytes_read  | —            | $v0        | int32_t   |   4   | os_read's return; <= 0 ends the loop
#  (saved $ra) | -4($fp)      | —          | code addr |   4   | jal parse_range / emit_range
#  (saved $fp) | -8($fp)      | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  args: -c 1-3
#  stdin: transforms/cut/cut.input
#  stdout:
#  | abc
#  | ghi

        .data
usageMsg:   .asciiz "usage: cut -c N-M [FILE|-]\n"
badRangeMsg:.asciiz "cut: bad range; need N-M with 1<=N<=M\n"
errMsg:     .asciiz "cut: cannot open "
nlMsg:      .asciiz "\n"
line:       .space 4096

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -36
        sw $ra, 32($sp)              # -> -4($fp)
        sw $fp, 28($sp)              # -> -8($fp)
        addiu $fp, $sp, 36
        sw $a0, -32($fp)             # argc (arrives in $a0)
        sw $a1, -24($fp)             # argv (arrives in $a1)

        # argument_count_ok = argc >= 3 && argc <= 4 (here: argc is 3 or 4)
        li $t0, 3                    # -.  argument_count_ok = enough_arguments
        beq $a0, $t0, argc_ok        #  |                      && not_too_many;
        li $t0, 4                    #  |
        beq $a0, $t0, argc_ok        #  |
        j usage                      # -'

argc_ok:
        # argv[1] must be exactly "-c"
        lw $t0, 4($a1)               # -.  if (argv[1][0] == '-')
        lb $t1, 0($t0)               #  |
        bne $t1, '-', usage          # -'
        lb $t1, 1($t0)               # -.  if (argv[1][1] == 'c')
        bne $t1, 'c', usage          # -'
        lb $t1, 2($t0)               # -.  if (argv[1][2] == 0) usage_ok = 1;
        bnez $t1, usage              # -'

        # Parse argv[2] = "N-M"
        lw $t0, -24($fp)             # -.  parsed = parse_range(argv[2], &lo,
        lw $a0, 8($t0)               #  |                       &hi);  argv[2]
        addiu $a1, $fp, -12          #  |  &lo
        addiu $a2, $fp, -16          #  |  &hi
        jal parse_range              # -'
        bltz $v0, bad_range          # if (parsed >= 0) ...; else !range_ok

        # range_ok = lo_positive && in_order   (each failed test -> bad_range)
        lw $t1, -12($fp)             # -.  lo_positive = lo >= 1;
        blez $t1, bad_range          # -'
        lw $t2, -16($fp)             # -.  in_order = lo <= hi;
        blt $t2, $t1, bad_range      # -'

        # fd selection
        li $t0, 0                    # -.  fd = STDIN;
        sw $t0, -20($fp)             # -'
        lw $t1, -32($fp)             # -.  if (argc == 4)  (argc == 3: no file)
        li $t0, 3                    #  |
        beq $t1, $t0, read_setup     # -'

        lw $t0, -24($fp)             # -.  argv[3]
        lw $t0, 12($t0)              # -'
        lb $t1, 0($t0)               # -.  if (argv[3][0] == '-')
        bne $t1, '-', do_open        # -'  else open_file stays 1
        lb $t1, 1($t0)               # -.  if (argv[3][1] == 0) open_file = 0;
        beq $t1, $0, read_setup      # -'  "-" means stdin

do_open:
        move $a0, $t0                # -.  fd = (int32_t)os_open(argv[3], 0, 0);
        li $v0, 13                   #  |
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        bltz $v0, open_failed        #  |  if (fd < 0)
        sw $v0, -20($fp)             # -'  fd

read_setup:
        li $t0, 0                    # -.  len = 0;
        sw $t0, -28($fp)             # -'

read_loop:
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -20($fp)             #  |  fd
        addiu $a1, $fp, -36          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, after_read         # if (bytes_read <= 0) break;

        lb $t0, -36($fp)             # -.  if (c == '\n')
        bne $t0, '\n', append        # -'

        # newline: emit_range(lo, hi, len); print '\n'; len = 0
        lw $a0, -12($fp)             # -.  for (i = lo - 1; i < hi && i < len;
        lw $a1, -16($fp)             #  |       i++) print_char(line[i]);
        lw $a2, -28($fp)             #  |  emit_range(lo, hi, len)
        jal emit_range               # -'
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'
        li $t0, 0                    # -.  len = 0;
        sw $t0, -28($fp)             # -'
        j read_loop

append:
        # if (len < 4096) line[len] = c; len++
        lw $t2, -28($fp)             # -.  else if (len < LINEMAX)
        li $t1, 4096                 #  |
        bge $t2, $t1, read_loop      # -'
        la $t1, line                 # -.  line[len] = c; len++;
        add $t1, $t1, $t2            #  |  &line[len]
        sb $t0, ($t1)                #  |
        addi $t2, $t2, 1             #  |
        sw $t2, -28($fp)             # -'  len++
        j read_loop

after_read:
        # if (len > 0) flush final line
        lw $t2, -28($fp)             # -.  if (len > 0)
        blez $t2, close_and_exit     # -'
        lw $a0, -12($fp)             # -.  for (i = lo - 1; i < hi && i < len;
        lw $a1, -16($fp)             #  |       i++) print_char(line[i]);
        lw $a2, -28($fp)             #  |  emit_range(lo, hi, len)
        jal emit_range               # -'
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'

close_and_exit:
        lw $t0, -20($fp)             # -.  if (fd != STDIN)
        beqz $t0, exit_ok            # -'
        li $v0, 16                   # -.  os_close(fd);
        lw $a0, -20($fp)             #  |
        syscall                      # -'
exit_ok:
        li $v0, 0                    # -.  return 0;
        lw $ra, -4($fp)              #  |  restore $ra
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 36           #  |  pop the frame
        jr $ra                       # -'

bad_range:
        li $v0, 4                    # -.  print_string(badRangeMsg);
        la $a0, badRangeMsg          #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;  (exit(1))
        li $v0, 17                   #  |
        syscall                      # -'

open_failed:
        li $v0, 4                    # -.  print_string(errMsg);
        la $a0, errMsg               #  |
        syscall                      # -'
        lw $t0, -24($fp)             # -.  print_string(argv[3]);
        lw $a0, 12($t0)              #  |  argv[3]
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


# int32_t parse_range(const char* text, int32_t* low, int32_t* high)
#
#  SYMBOL TABLE (routine: parse_range)
#
#  C variable  | memory addr | register   | C type       | bytes | role / notes
#  ------------+-------------+------------+--------------+-------+---------------------------
#  text        | -8($fp)     | $a0, $t0   | const char * |   4   | the "N-M" text (arrives in $a0); advanced
#  low         | -12($fp)    | $a1, $t4   | int32_t *    |   4   | &lo in main's frame (arrives in $a1)
#  high        | -16($fp)    | $a2, $t4   | int32_t *    |   4   | &hi in main's frame (arrives in $a2)
#  v           | -20($fp)    | $t1 (copy) | int32_t      |   4   | the number being accumulated
#  (*text)     | —           | $t2        | char         |   1   | transient: the byte at text
#  (saved $fp) | -4($fp)     | —          | frame ptr    |   4   | caller's frame pointer
#
#  Returns 0 in $v0 on success, -1 on a parse error (then *low/*high may be
#  unset).  parse_range makes no `jal`, so it keeps its return address in $ra
#  and saves only $fp.
parse_range:
        # prologue: parse_range's 20-byte frame
        addiu $sp, $sp, -20
        sw $fp, 16($sp)              # -> -4($fp)
        addiu $fp, $sp, 20
        sw $a0, -8($fp)              # text (arrives in $a0)
        sw $a1, -12($fp)             # low (arrives in $a1)
        sw $a2, -16($fp)             # high (arrives in $a2)

        sw $zero, -20($fp)           # v = 0;
        lw $t0, -8($fp)              # -.  if (*text < '0' || *text > '9')
        lb $t2, ($t0)                #  |      return -1;
        blt $t2, '0', pr_fail        #  |
        bgt $t2, '9', pr_fail        # -'
pr_lo:
        lw $t0, -8($fp)              # -.  while (*text >= '0' && *text <= '9')
        lb $t2, ($t0)                #  |
        blt $t2, '0', pr_lo_done     #  |
        bgt $t2, '9', pr_lo_done     # -'
        lw $t1, -20($fp)             # -.  v = v * 10 + (*text - '0'); text++;
        li $t3, 10                   #  |
        mult $t1, $t3                #  |
        mflo $t1                     #  |  v * 10
        addi $t2, $t2, -48           #  |  *text - '0'
        add $t1, $t1, $t2            #  |
        sw $t1, -20($fp)             #  |  v
        addi $t0, $t0, 1             #  |
        sw $t0, -8($fp)              # -'  text++
        j pr_lo
pr_lo_done:
        lw $t1, -20($fp)             # -.  *low = v;
        lw $t4, -12($fp)             #  |  low
        sw $t1, 0($t4)               # -'
        lw $t0, -8($fp)              # -.  if (*text != '-') return -1;
        lb $t2, ($t0)                #  |
        bne $t2, '-', pr_fail        # -'
        addi $t0, $t0, 1             # -.  text++;
        sw $t0, -8($fp)              # -'
        lb $t2, ($t0)                # -.  if (*text < '0' || *text > '9')
        blt $t2, '0', pr_fail        #  |      return -1;
        bgt $t2, '9', pr_fail        # -'
        sw $zero, -20($fp)           # v = 0;
pr_hi:
        lw $t0, -8($fp)              # -.  while (*text >= '0' && *text <= '9')
        lb $t2, ($t0)                #  |
        blt $t2, '0', pr_hi_done     #  |
        bgt $t2, '9', pr_hi_done     # -'
        lw $t1, -20($fp)             # -.  v = v * 10 + (*text - '0'); text++;
        li $t3, 10                   #  |
        mult $t1, $t3                #  |
        mflo $t1                     #  |  v * 10
        addi $t2, $t2, -48           #  |  *text - '0'
        add $t1, $t1, $t2            #  |
        sw $t1, -20($fp)             #  |  v
        addi $t0, $t0, 1             #  |
        sw $t0, -8($fp)              # -'  text++
        j pr_hi
pr_hi_done:
        lw $t1, -20($fp)             # -.  *high = v;
        lw $t4, -16($fp)             #  |  high
        sw $t1, 0($t4)               # -'
        li $v0, 0                    # -.  return 0;
        j pr_return                  # -'
pr_fail:
        li $v0, -1                   # return -1;
pr_return:
        lw $fp, -4($fp)              # restore caller's $fp
        addiu $sp, $sp, 20           # pop the frame
        jr $ra                       # back to main


# emit_range(lo=$a0, hi=$a1, len=$a2) — asm-only helper, not a C function:
# the C's `for (i = lo - 1; i < hi && i < len; i++) print_char(line[i]);`
#
#  SYMBOL TABLE (routine: emit_range)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  lo          | —           | $a0        | int32_t   |   4   | range start (arrives in $a0; used once)
#  hi          | —           | $a1        | int32_t   |   4   | range end (stays in $a1)
#  len         | —           | $a2        | int32_t   |   4   | line length (stays in $a2)
#  i           | -8($fp)     | $t0 (copy) | int32_t   |   4   | index into line[]
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  The args stay in $a1/$a2 (preserved across the print syscall, which only
#  touches $a0/$v0).  emit_range makes no `jal`, so it saves only $fp.
emit_range:
        addiu $sp, $sp, -8
        sw $fp, 4($sp)               # -> -4($fp)
        addiu $fp, $sp, 8
        addi $t0, $a0, -1            # -.  i = lo - 1
        sw $t0, -8($fp)              # -'
er_loop:
        lw $t0, -8($fp)              # -.  i < hi && i < len
        bge $t0, $a1, er_done        #  |  i >= hi -> done
        bge $t0, $a2, er_done        # -'  i >= len -> done
        la $t1, line                 # -.  print_char(line[i]);
        add $t1, $t1, $t0            #  |  &line[i]
        lb $a0, ($t1)                #  |
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t0, -8($fp)              # -.  i++
        addi $t0, $t0, 1             #  |
        sw $t0, -8($fp)              # -'
        j er_loop
er_done:
        lw $fp, -4($fp)              # restore caller's $fp
        addiu $sp, $sp, 8            # pop the frame
        jr $ra                       # back to main
