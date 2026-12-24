# (MIT license abbreviated)


# C source — see tac.c
#
#     Read all of stdin/file into a sbrk-grown buffer.
#     Walk backwards: find each line, write it.  Final line
#     without trailing newline gets one appended.


# Invocations:
#   spimulator -f tac.asm             # reads stdin
#   spimulator -f tac.asm -           # reads stdin (explicit "-")
#   spimulator -f tac.asm /etc/motd   # reads the file
#   seq 1 5 | spimulator -f tac.asm   # prints 5 4 3 2 1


#PURPOSE:  Reverse line order.  Second sbrk demo (after sieve); this one uses
#          sbrk INCREMENTALLY — calling it repeatedly to grow the buffer as
#          bytes arrive without knowing the final size up front.
#
#          STACK-VISIBLE STYLE: main's C locals — fd, the sbrk buffer base, the
#          byte count `total`, the allocated `capacity`, the argv[1] path, the
#          backward-walk cursor `i`, and the read byte `c` (os_read gets its
#          address) — live in stack slots; a scratch register holds only a
#          working COPY.  Within each backward step the line's
#          `end`/`start` are transient working values derived from `i` (kept in
#          registers across the write syscall, which preserves $t).  The bytes
#          live in the sbrk heap (the buffer base is the stack-homed pointer).
#          This demo makes NO `jal` (only syscalls, which preserve $ra), so it
#          saves $fp but not $ra.
#          The C's my_main is main; the io.h calls are syscalls.  A
#          bracket in the comment column (-. | -') joins the instructions
#          of one C statement, its C on the first line.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type | bytes | role / notes
#  ------------+------------------+----------+--------+-------+---------------------------
#  usageMsg    | usageMsg (.data) | —        | char[] |  21   | "usage: tac [FILE|-]\n"
#  errMsg      | errMsg (.data)   | —        | char[] |  18   | "tac: cannot open "
#  nlMsg       | nlMsg (.data)    | —        | char[] |   2   | "\n", after a line and the file name
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  open_file   | —           | (a branch) | int32_t   |   —   | the bne/beq on argv[1] below: falling into the open is open_file == 1
#  fd          | -8($fp)     | $t0 (copy) | int32_t   |   4   | STDIN (0) or opened file descriptor
#  buf         | -12($fp)    | $t8 (copy) | char *    |   4   | sbrk buffer base (bytes live in the heap)
#  total       | -16($fp)    | $t2 (copy) | int32_t   |   4   | bytes read so far
#  capacity    | -20($fp)    | $t1 (copy) | int32_t   |   4   | currently allocated size
#  argv1       | -24($fp)    | $t0 (copy) | char *    |   4   | argv[1]; "-"/FILE, kept for error msg
#  i           | -28($fp)    | $t0 (copy) | int32_t   |   4   | backward-walk cursor (end of the next line)
#  c           | -32($fp)    | —          | char      |   1   | read byte's stack slot; &c passed to os_read
#  argc        | —           | $a0        | int       |   4   | entry only; tested by the dispatch
#  bytes_read  | —           | $v0        | int32_t   |   4   | os_read's return; <= 0 ends the loop
#  end, start  | —           | $t0, $t4   | int32_t   |   4   | this line's bounds (end is i)
#  last        | —           | $t3        | char      |   1   | buf[end - 1]: ends in '\n'?
#  before      | —           | $t7        | char      |   1   | buf[start - 1] in the backward scan
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: transforms/tac/tac.input
#  stdout:
#  | cherry
#  | banana
#  | apple

        .data
usageMsg:   .asciiz "usage: tac [FILE|-]\n"
errMsg:     .asciiz "tac: cannot open "
nlMsg:      .asciiz "\n"

        .text
        .globl main
# doc-region-begin main to buffer growth
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -32
        sw $fp, 28($sp)              # save caller's $fp -> -4($fp)
        addiu $fp, $sp, 32

        li $t0, 0                    # -.  int32_t fd = STDIN;
        sw $t0, -8($fp)              # -'  (STDIN is 0)
        sw $zero, -24($fp)           # argv1 = 0

        li $t0, 2                    # -.  if (argc > 2)
        bgt $a0, $t0, usage          # -'  (print the usage, return 1)
        bne $a0, $t0, alloc_init     # if (argc == 2)  (else open_file = 0)
        lw $t0, 4($a1)               # -.  argv1 = argv[1]
        sw $t0, -24($fp)             # -'
        lb $t1, 0($t0)               # -.  if (argv[1][0] == '-')
        bne $t1, '-', do_open        # -'  (else open_file stays 1)
        lb $t1, 1($t0)               # -.  if (argv[1][1] == 0)
        beq $t1, $0, alloc_init      # -'  open_file = 0: stdin

do_open:
        lw $a0, -24($fp)             # -.  fd = (int32_t)os_open(argv[1],
        li $v0, 13                   #  |       OS_O_RDONLY, 0);
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        sw $v0, -8($fp)              # -'
        lw $t0, -8($fp)              # -.  if (fd < 0)
        bltz $t0, open_failed        # -'

alloc_init:
        # Get current data segment top (no growth yet)
        move $a0, $0                 # -.  buf = (char*)os_brk(0);
        li $v0, 9                    #  |  sbrk(0): query the break
        syscall                      #  |
        sw $v0, -12($fp)             # -'  buf base
        sw $zero, -16($fp)           # total = 0;
        sw $zero, -20($fp)           # capacity = 0;

read_loop:
        li $v0, 14                   # -.  bytes_read = os_read(fd, &c, 1);
        lw $a0, -8($fp)              #  |  fd
        addiu $a1, $fp, -32          #  |  &c
        li $a2, 1                    #  |
        syscall                      # -'
        blez $v0, read_done          # if (bytes_read <= 0) break;

        # if total >= capacity: grow by 4096
        lw $t0, -16($fp)             # -.  if (total >= capacity)
        lw $t1, -20($fp)             #  |
        blt $t0, $t1, store_byte     # -'
        lw $t1, -20($fp)             # -.  capacity += GROW_BY;
        addi $t1, $t1, 4096          #  |  GROW_BY is 4096
        sw $t1, -20($fp)             # -'
        li $a0, 4096                 # -.  os_brk(buf + capacity);
        li $v0, 9                    #  |  sbrk(GROW_BY): the break
        syscall                      # -'  moves up by 4096
# doc-region-end main to buffer growth

store_byte:
        # buf[total] = c
        lb $t0, -32($fp)             # -.  buf[total] = c; total++;
        lw $t1, -12($fp)             #  |  buf base
        lw $t2, -16($fp)             #  |  total
        add $t1, $t1, $t2            #  |  &buf[total]
        sb $t0, ($t1)                #  |
        lw $t2, -16($fp)             #  |
        addi $t2, $t2, 1             #  |
        sw $t2, -16($fp)             # -'  total++
        j read_loop

read_done:
        # close fd if not STDIN
        lw $t0, -8($fp)              # -.  if (fd != STDIN) os_close(fd);
        beqz $t0, walk_setup         #  |
        li $v0, 16                   #  |
        lw $a0, -8($fp)              #  |
        syscall                      # -'

walk_setup:
        lw $t0, -16($fp)             # -.  i = total;
        sw $t0, -28($fp)             # -'

walk_loop:
        lw $t0, -28($fp)             # -.  while (i > 0)
        blez $t0, exit_ok            # -'  ($t0 = i is also `end` this step)

        # last = buf[end - 1]; start = end - 1 if it is '\n', else end.
        addi $t1, $t0, -1            # -.  last = buf[end - 1];
        lw $t8, -12($fp)             #  |  buf base
        add $t2, $t8, $t1            #  |  &buf[end - 1]
        lb $t3, ($t2)                # -'
        beq $t3, '\n', has_nl        # if (last == '\n')
        move $t4, $t0                # start = end;  (no trailing '\n')
        j find_start
has_nl:
        move $t4, $t1                # start = end - 1;

find_start:
        # while (start > 0) { before = buf[start - 1]; if '\n', break; start-- }
fs_loop:
        blez $t4, write_line         # while (start > 0)
        addi $t5, $t4, -1            # -.  before = buf[start - 1];
        lw $t8, -12($fp)             #  |  buf base
        add $t6, $t8, $t5            #  |
        lb $t7, ($t6)                # -'
        beq $t7, '\n', write_line    # if (before == '\n') break;
        move $t4, $t5                # start--;  ($t5 = start - 1)
        j fs_loop

write_line:
        # write(STDOUT, buf + start, end - start)
        sub $t6, $t0, $t4            # -.  os_write(STDOUT, buf + start,
        blez $t6, after_line         #  |           end - start);
        li $v0, 15                   #  |  (nothing to write when 0)
        li $a0, 1                    #  |  STDOUT
        lw $t8, -12($fp)             #  |  buf base
        add $a1, $t8, $t4            #  |  buf + start
        move $a2, $t6                #  |  end - start
        syscall                      # -'

after_line:
        # if (last != '\n') append '\n' (last reloaded from buf[end - 1])
        addi $t5, $t0, -1            # -.  if (last != '\n')
        lw $t8, -12($fp)             #  |  buf base
        add $t6, $t8, $t5            #  |
        lb $t7, ($t6)                #  |  last, reloaded
        beq $t7, '\n', advance       # -'
        li $v0, 15                   # -.  os_write(STDOUT, nlMsg, 1);
        li $a0, 1                    #  |
        la $a1, nlMsg                #  |
        li $a2, 1                    #  |
        syscall                      # -'

advance:
        sw $t4, -28($fp)             # i = start;
        j walk_loop

exit_ok:
        li $v0, 0                    # -.  return 0;  (__start exits with it)
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 32           #  |  pop the frame
        jr $ra                       # -'

open_failed:
        li $v0, 4                    # -.  print_string(errMsg);
        la $a0, errMsg               #  |
        syscall                      # -'
        li $v0, 4                    # -.  print_string(argv[1]);
        lw $a0, -24($fp)             #  |  argv1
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
