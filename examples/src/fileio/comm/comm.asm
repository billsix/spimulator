# (MIT license abbreviated)


# C source — see comm.c
#
#     Three-column line-by-line diff of two sorted files.


# Invocation:
#   spimulator -f comm.asm A.sorted B.sorted
#
#          Each input must be sorted; comm compares line-by-line.
#          Try: seq 1 5 > /tmp/a; seq 3 7 > /tmp/b; comm /tmp/a /tmp/b


#PURPOSE:  Open TWO files for reading.  Maintain a current-line buffer
#          for each; read both, compare, emit, advance whichever is
#          lower.
#
#          STACK-VISIBLE STYLE: main's C locals — argv, the two file
#          descriptors fa/fb, and the two current-line lengths la/lb —
#          live in stack slots; a scratch register holds only a working
#          COPY.  main makes `jal read_line`/`jal line_cmp`, so it
#          saves $ra.  The line buffers line_a/line_b are `static` in
#          C, so they stay in .data.
#
#          ONE PROCEDURE PER C FUNCTION: the C's read_line and line_cmp
#          are the procedures read_line and line_cmp below, reached by
#          `jal`; my_main is main.  read_line has its own stack frame
#          (its locals, and the byte c whose address it passes to
#          read, live in -N($fp) slots); line_cmp is a small leaf
#          comparison kept register-based, like atoi/streq.  A bracket
#          in the comment column (-. | -') joins the instructions of
#          one C statement, its C on the first line.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#          No #CANONICAL block: the output columns are prefixed with
#          tabs ('\t', '\t\t'), significant leading whitespace a
#          comment-based anchor cannot carry robustly.  Gated by
#          before/after output equivalence instead.
#
# ------------------------------------------------------------------
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type     | bytes | role / notes
#  ------------+------------------+----------+------------+-------+---------------------------
#  line_a      | lineA (.data)    | —        | char[1024] | 1024  | static current line of A
#  line_b      | lineB (.data)    | —        | char[1024] | 1024  | static current line of B
#  usageMsg    | usageMsg (.data) | —        | char[]     |   17  | "usage: comm A B\n"
#  errMsg      | errMsg (.data)   | —        | char[]     |   19  | "comm: cannot open "
#  nlMsg       | nlMsg (.data)    | —        | char[]     |    2  | "\n" (print_char('\n') as a string)
#  tab1        | tab1 (.data)     | —        | char[]     |    2  | "\t" (print_char('\t') as a string)
#  tab2        | tab2 (.data)     | —        | char[]     |    3  | "\t\t" (two print_char('\t'))
#
# ------------------------------------------------------------------
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr   | register   | C type    | bytes | role / notes
#  ------------+---------------+------------+-----------+-------+---------------------------
#  argc        | —             | $a0        | int       |    4  | entry only; tested (== 3), then dead
#  argv        | -12($fp)      | $t0 (copy) | char **   |    4  | homed; argv[1]/argv[2] opened
#  fa          | -16($fp)      | $t0 (copy) | int       |    4  | file A descriptor
#  fb          | -20($fp)      | $t0 (copy) | int       |    4  | file B descriptor
#  la          | -24($fp)      | $t0 (copy) | int       |    4  | current line length of A (-1 at EOF)
#  lb          | -28($fp)      | $t1 (copy) | int       |    4  | current line length of B (-1 at EOF)
#  c           | —             | $v0        | int       |    4  | line_cmp result; tested at once (transient)
#  (saved $ra) | -4($fp)       | —          | code addr |    4  | jal read_line / jal line_cmp
#  (saved $fp) | -8($fp)       | —          | frame ptr |    4  | caller's frame pointer
#
# ------------------------------------------------------------------
#  SNAPSHOT (input: comm A B with A=apple/banana/cherry,
#            B=banana/cherry/date; at `loop` on the first pass)
#
#        main's stack frame             .data
#   +----------------------------+     +---------------------------+
#   | -4  saved $ra              |     | line_a: "apple"           |
#   | -8  saved $fp              |     | line_b: "banana"          |
#   | -12 argv = &av[0]          |     +---------------------------+
#   | -16 fa   = 3               |
#   | -20 fb   = 4               |
#   | -24 la   = 5 ("apple")     |
#   | -28 lb   = 6 ("banana")    |
#   +----------------------------+
#         $sp = $fp - 28
#
#   line_cmp("apple","banana") < 0, so "apple" prints (only-A) and A
#   advances.  Final output: apple / \t\tbanana / \t\tcherry / \tdate.

        .data
usageMsg:   .asciiz "usage: comm A B\n"
errMsg:     .asciiz "comm: cannot open "
nlMsg:      .asciiz "\n"
tab1:       .asciiz "\t"
tab2:       .asciiz "\t\t"
lineA:      .space 1024
lineB:      .space 1024

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        # ---- prologue: build main's 28-byte stack frame ------------
        addiu $sp, $sp, -28
        sw $ra, 24($sp)              # save $ra          -> -4($fp)
        sw $fp, 20($sp)              # save caller's $fp -> -8($fp)
        addiu $fp, $sp, 28

        # if (argc != 3) usage;   (argc arrives in $a0)
        li $t0, 3                    # -.  if (argc != 3)
        bne $a0, $t0, usage          # -'
        sw $a1, -12($fp)             # argv

        # fa = open(argv[1], O_RDONLY);
        lw $t0, -12($fp)             # -.  fa = os_open(argv[1], O_RDONLY, 0);
        lw $a0, 4($t0)               #  |  argv[1]
        li $v0, 13                   #  |  open
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        bltz $v0, open_a_failed      #  |  if (fa < 0), tested before the store
        sw $v0, -16($fp)             # -'  fa

        # fb = open(argv[2], O_RDONLY);
        lw $t0, -12($fp)             # -.  fb = os_open(argv[2], O_RDONLY, 0);
        lw $a0, 8($t0)               #  |  argv[2]
        li $v0, 13                   #  |  open
        li $a1, 0                    #  |
        li $a2, 0                    #  |
        syscall                      #  |
        bltz $v0, open_b_failed      #  |  if (fb < 0), tested before the store
        sw $v0, -20($fp)             # -'  fb

        # la = read_line(fa, line_a, LINEMAX);
        lw $a0, -16($fp)             # -.  la = read_line(fa, line_a, LINEMAX);
        la $a1, lineA                #  |
        li $a2, 1024                 #  |  LINEMAX
        jal read_line                #  |
        sw $v0, -24($fp)             # -'  la

        # lb = read_line(fb, line_b, LINEMAX);
        lw $a0, -20($fp)             # -.  lb = read_line(fb, line_b, LINEMAX);
        la $a1, lineB                #  |
        li $a2, 1024                 #  |  LINEMAX
        jal read_line                #  |
        sw $v0, -28($fp)             # -'  lb

loop:
        # while (la >= 0 || lb >= 0)
        lw $t0, -24($fp)             # -.  while (la >= 0 || lb >= 0)
        lw $t1, -28($fp)             #  |  lb
        bltz $t0, check_b_only       # -'  la < 0: check_b_only tests lb
        bltz $t1, only_a             # else if (lb < 0) -> only in A

        # both valid: compare
        la $a0, lineA                # -.  c = line_cmp(line_a, line_b);
        la $a1, lineB                #  |
        jal line_cmp                 # -'  c stays in $v0
        bltz $v0, only_a             # else if (c < 0) -> only in A
        bgtz $v0, only_b             # else (c > 0) -> only in B

        # equal: in both ("\t\t<line>")
        la $a0, tab2                 # -.  print_char('\t'); print_char('\t');
        li $v0, 4                    #  |  (one "\t\t" string)
        syscall                      # -'
        la $a0, lineA                # -.  print_string(line_a);
        li $v0, 4                    #  |
        syscall                      # -'
        la $a0, nlMsg                # -.  print_char('\n');
        li $v0, 4                    #  |
        syscall                      # -'
        # advance both
        lw $a0, -16($fp)             # -.  la = read_line(fa, line_a, LINEMAX);
        la $a1, lineA                #  |
        li $a2, 1024                 #  |  LINEMAX
        jal read_line                #  |
        sw $v0, -24($fp)             # -'  la
        lw $a0, -20($fp)             # -.  lb = read_line(fb, line_b, LINEMAX);
        la $a1, lineB                #  |
        li $a2, 1024                 #  |  LINEMAX
        jal read_line                #  |
        sw $v0, -28($fp)             # -'  lb
        j loop

only_a:
        # only in A ("<line>")
        la $a0, lineA                # -.  print_string(line_a);
        li $v0, 4                    #  |
        syscall                      # -'
        la $a0, nlMsg                # -.  print_char('\n');
        li $v0, 4                    #  |
        syscall                      # -'
        lw $a0, -16($fp)             # -.  la = read_line(fa, line_a, LINEMAX);
        la $a1, lineA                #  |
        li $a2, 1024                 #  |  LINEMAX
        jal read_line                #  |
        sw $v0, -24($fp)             # -'  la
        j loop

only_b:
        # only in B ("\t<line>")
        la $a0, tab1                 # -.  print_char('\t');
        li $v0, 4                    #  |
        syscall                      # -'
        la $a0, lineB                # -.  print_string(line_b);
        li $v0, 4                    #  |
        syscall                      # -'
        la $a0, nlMsg                # -.  print_char('\n');
        li $v0, 4                    #  |
        syscall                      # -'
        lw $a0, -20($fp)             # -.  lb = read_line(fb, line_b, LINEMAX);
        la $a1, lineB                #  |
        li $a2, 1024                 #  |  LINEMAX
        jal read_line                #  |
        sw $v0, -28($fp)             # -'  lb
        j loop

check_b_only:
        # la < 0; if lb < 0 too, both files are done
        lw $t1, -28($fp)             # -.  while (... || lb >= 0)
        bltz $t1, exit_ok            #  |  both < 0: leave the loop
        j only_b                     # -'  if (la < 0) -> only in B

exit_ok:
        li $v0, 16                   # -.  os_close(fa);
        lw $a0, -16($fp)             #  |  fa
        syscall                      # -'
        li $v0, 16                   # -.  os_close(fb);
        lw $a0, -20($fp)             #  |  fb
        syscall                      # -'
        # ---- epilogue (success, exit 0) ----------------------------
        li $v0, 0                    # -.  return 0;
        lw $ra, -4($fp)              #  |  restore $ra
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 28           #  |  pop the frame
        jr $ra                       # -'

open_a_failed:
        li $v0, 4                    # -.  print_string("comm: cannot open ");
        la $a0, errMsg               #  |
        syscall                      # -'
        lw $t0, -12($fp)             # -.  print_string(argv[1]);
        lw $a0, 4($t0)               #  |
        li $v0, 4                    #  |
        syscall                      # -'
        la $a0, nlMsg                # -.  print_char('\n');
        li $v0, 4                    #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;  (exit status 1)
        li $v0, 17                   #  |
        syscall                      # -'

open_b_failed:
        # close fa first
        li $v0, 16                   # -.  os_close(fa);  (done first here)
        lw $a0, -16($fp)             #  |  fa
        syscall                      # -'
        li $v0, 4                    # -.  print_string("comm: cannot open ");
        la $a0, errMsg               #  |
        syscall                      # -'
        lw $t0, -12($fp)             # -.  print_string(argv[2]);
        lw $a0, 8($t0)               #  |
        li $v0, 4                    #  |
        syscall                      # -'
        la $a0, nlMsg                # -.  print_char('\n');
        li $v0, 4                    #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;  (exit status 1)
        li $v0, 17                   #  |
        syscall                      # -'

usage:
        li $v0, 4                    # -.  print_string("usage: comm A B\n");
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;  (exit status 1)
        li $v0, 17                   #  |
        syscall                      # -'


# static int read_line(int file_descriptor, char* buffer, int capacity)
#
# Read one line from file_descriptor into buffer (up to capacity-1 chars
# + NUL), strip the trailing '\n'.  Returns the length, or -1 at EOF
# before any byte.  read_line makes no `jal`, so it keeps its return
# address in $ra and saves only $fp.  c is a stack slot because its
# address is passed to read.
#
#  SYMBOL TABLE (routine: read_line)
#
#  C variable      | memory addr | register   | C type    | bytes | role / notes
#  ----------------+-------------+------------+-----------+-------+---------------------------
#  file_descriptor | -8($fp)     | $a0        | int       |   4   | file to read (arrives in $a0)
#  buffer          | -12($fp)    | $a1, $t1   | char *    |   4   | destination line buffer (arrives in $a1)
#  capacity        | -16($fp)    | $a2, $t0   | int       |   4   | buffer size (arrives in $a2)
#  len             | -20($fp)    | $t2 (copy) | int       |   4   | bytes stored so far
#  c               | -24($fp)    | $t3 (copy) | char      |   1   | the byte just read; read() writes it via &c
#  n               | -28($fp)    | $t0 (copy) | long      |   4   | read() result: 1, or 0 at EOF
#  room            | -32($fp)    | $t4 (copy) | int       |   4   | capacity - 1 (the last byte is for the NUL)
#  (saved $fp)     | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
read_line:
        # prologue: read_line's 32-byte frame
        addiu $sp, $sp, -32
        sw $fp, 28($sp)              # -> -4($fp)
        addiu $fp, $sp, 32
        sw $a0, -8($fp)              # file_descriptor (arrives in $a0)
        sw $a1, -12($fp)             # buffer (arrives in $a1)
        sw $a2, -16($fp)             # capacity (arrives in $a2)

        li $t2, 0                    # -.  int len = 0;
        sw $t2, -20($fp)             # -'
        lw $t0, -16($fp)             # -.  room = capacity - 1;
        addi $t4, $t0, -1            #  |
        sw $t4, -32($fp)             # -'

rl_loop:
        # n = read(file_descriptor, &c, 1)
        li $v0, 14                   # -.  n = os_read(file_descriptor, &c, 1);
        lw $a0, -8($fp)              #  |  file_descriptor
        addiu $a1, $fp, -24          #  |  &c
        li $a2, 1                    #  |
        syscall                      #  |
        sw $v0, -28($fp)             # -'  n
        lw $t0, -28($fp)             # -.  if (n <= 0) break;
        blez $t0, rl_eof             # -'

        lb $t3, -24($fp)             # -.  if (c == '\n')
        beq $t3, '\n', rl_done       # -'  -> buffer[len] = 0; return len;

        # if (len < room) buffer[len++] = c
        lw $t2, -20($fp)             # -.  if (len < room) buffer[len++] = c;
        lw $t4, -32($fp)             #  |  room
        bge $t2, $t4, rl_loop        #  |  (skip the store when len >= room)
        lw $t1, -12($fp)             #  |  buffer
        add $t4, $t1, $t2            #  |  &buffer[len]
        lb $t3, -24($fp)             #  |  c
        sb $t3, 0($t4)               #  |
        addi $t2, $t2, 1             #  |  len++
        sw $t2, -20($fp)             # -'
        j rl_loop

rl_eof:
        lw $t2, -20($fp)             # -.  if (len == 0) return -1;
        beqz $t2, rl_eof_empty       # -'
        # final line without newline
rl_done:
        lw $t1, -12($fp)             # -.  buffer[len] = 0;
        lw $t2, -20($fp)             #  |
        add $t4, $t1, $t2            #  |  &buffer[len]
        sb $zero, 0($t4)             # -'  NUL-terminate
        lw $v0, -20($fp)             # -.  return len;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 32           #  |  pop the frame
        jr $ra                       # -'

rl_eof_empty:
        li $v0, -1                   # -.  return -1;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 32           #  |  pop the frame
        jr $ra                       # -'


# static int line_cmp(const char* left, const char* right)
#
# Leaf helper (no jal): byte-compare two NUL-terminated strings; return
# negative/zero/positive like strcmp.  Pointers walked in place.
#
#  SYMBOL TABLE (routine: line_cmp — leaf helper, register-based)
#
#  C variable     | memory addr | register | C type       | bytes | role / notes
#  ---------------+-------------+----------+--------------+-------+------------------------------
#  (arg) left     | —           | $a0      | const char * |   4   | walked in place over string left
#  (arg) right    | —           | $a1      | const char * |   4   | walked in place over string right
#  *left / *right | —           | $t0/$t1  | char         |   4   | the two bytes this pass
#  return value   | —           | $v0      | int          |   4   | *left - *right at first difference, else 0
line_cmp:
        lb $t0, ($a0)                # -.  while (*left && *left == *right)
        lb $t1, ($a1)                #  |
        beq $t0, $t1, lc_advance     # -'  (equal: lc_advance tests *left)
        sub $v0, $t0, $t1            # -.  return *left - *right;
        jr $ra                       # -'
lc_advance:
        beq $t0, $0, lc_equal        # (*left == 0 ends the loop)
        addi $a0, $a0, 1             # left++
        addi $a1, $a1, 1             # right++
        j line_cmp
lc_equal:
        li $v0, 0                    # -.  return 0;  (*left - *right, both 0)
        jr $ra                       # -'
