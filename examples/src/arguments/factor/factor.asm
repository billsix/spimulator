# (MIT license abbreviated for Part 7 demos)


# C source — see factor.c


# Invocations:
#   spimulator -f ../../string-to-int.asm -f factor.asm 360       # => 360: 2 2 2 3 3 5
#   spimulator -f ../../string-to-int.asm -f factor.asm 65537     # => 65537: 65537   (prime)


#PURPOSE:  Trial-divide factorization.  argv-only; no I/O.
#          Pairs with sieve (which also generates primes).
#
#          STACK-VISIBLE STYLE: the two C locals `n` and `d` live in
#          stack slots; a scratch register holds only a working COPY
#          while an instruction needs it, then the result is stored
#          straight back.  argc / argv are used once at entry (before
#          the first syscall could clobber them), so they stay in
#          $a0 / $a1.  This routine makes a `jal parse_int`, so it saves
#          $ra on the stack.  (parse_int is the shared leaf helper in
#          ../../string-to-int.asm, kept register-based.)
#          The C has one function, my_main, which is main here.  A
#          bracket in the comment column (-. | -') joins the
#          instructions of one C statement, its C on the first line.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
# ------------------------------------------------------------------
#  SYMBOL TABLE (global)
#
#  C variable | memory addr      | register | C type   | bytes | role / notes
#  -----------+------------------+----------+----------+-------+-----------------------------------------
#  usageMsg   | usageMsg (.data) | —        | char[17] |  17   | "usage: factor N\n", string literal
#  badNMsg    | badNMsg (.data)  | —        | char[24] |  24   | "factor: N must be >= 1\n", string literal
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | entry only; tested (== 2), then dead
#  argv        | —           | $a1        | char **   |   4   | entry only; argv[1] fetched for parse_int
#  n           | -12($fp)    | $t0 (copy) | int       |   4   | the number, divided down by its factors
#  d           | -16($fp)    | $t1 (copy) | int       |   4   | trial divisor, 2 upward
#  square      | —           | $t1        | int       |   4   | d * d, the outer loop's test
#  remainder   | —           | $t2        | int       |   4   | n % d, the inner loop's test
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into the runtime (parse_int uses jal)
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
# ------------------------------------------------------------------
#  SNAPSHOT (input: factor 12; in `inner` with d = 2, n = 12,
#            12 % 2 == 0 so a factor is about to print)
#
#        main's stack frame             scratch
#   +--------------------------+       +----------------------+
#   | -4($fp)  saved $ra       |       | $t0 = 12 (copy of n)
#   | -8($fp)  saved $fp       |       | $t1 =  2 (copy of d)
#   | -12($fp) n       =  12   | <---- | $t0
#   | -16($fp) d       =   2   | <---- | $t1
#   +--------------------------+       +----------------------+
#         $sp = $fp - 16
#
#   Prints " 2", sets n = 6; divides again (" 2", n = 3); then d
#   advances to 3 (" 3", n = 1).  Final output: "12: 2 2 3".
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  load: ../../string-to-int.asm
#  args: 12
#  stdout:
#  | 12: 2 2 3

        .data
usageMsg:   .asciiz "usage: factor N\n"
badNMsg:    .asciiz "factor: N must be >= 1\n"

        .text
        .globl main
# doc-region-begin main to print factor
# int my_main(int argc, char** argv)
main:
        # ---- prologue: build main's 16-byte stack frame ------------
        addiu $sp, $sp, -16          # allocate the frame
        sw $ra, 12($sp)              # save $ra          -> -4($fp)
        sw $fp, 8($sp)               # save caller's $fp -> -8($fp)
        addiu $fp, $sp, 16           # $fp = top of our frame

        # if (argc != 2) usage;   (argc arrives in $a0)
        li $t0, 2                    # -.  if (argc != 2)
        bne $a0, $t0, usage          # -'

        # n = parse_int(argv[1]);  (argv arrives in $a1)
        lw $a0, 4($a1)               # -.  n = parse_int(argv[1]);
        jal parse_int                #  |  $v0 = parsed int ($ra safe)
        sw $v0, -12($fp)             # -'

        # if (n < 1) badn;
        lw $t0, -12($fp)             # -.  if (n < 1)
        blez $t0, badn               # -'

        # print_int(n); print_char(':');
        lw $a0, -12($fp)             # -.  print_int(n);
        li $v0, 1                    #  |
        syscall                      # -'
        li $a0, ':'                  # -.  print_char(':');
        li $v0, 11                   #  |
        syscall                      # -'

        # if (n == 1) { print '\n'; return; }
        lw $t0, -12($fp)             # -.  if (n == 1)
        li $t1, 1                    #  |
        beq $t0, $t1, done           # -'

        # d = 2;
        li $t0, 2                    # -.  d = 2;
        sw $t0, -16($fp)             # -'

outer:
        # square = d * d; if (square > n) break;
        lw $t0, -16($fp)             # -.  square = d * d;
        mult $t0, $t0                #  |
        mflo $t1                     # -'
        lw $t0, -12($fp)             # -.  if (square > n) break;
        bgt $t1, $t0, after_loop     # -'

inner:
        # remainder = n % d; if (remainder != 0) break; print " " + d; n /= d;
        lw $t0, -12($fp)             # -.  remainder = n % d;
        lw $t1, -16($fp)             #  |
        div $t0, $t1                 #  |
        mfhi $t2                     # -'
        bnez $t2, next_d             # if (remainder != 0) break;

        # print_char(' '); print_int(d);
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $a0, -16($fp)             # -.  print_int(d);
        li $v0, 1                    #  |
        syscall                      # -'
# doc-region-end main to print factor

        # n /= d;
        lw $t0, -12($fp)             # -.  n /= d;
        lw $t1, -16($fp)             #  |
        div $t0, $t1                 #  |
        mflo $t0                     #  |  n / d
        sw $t0, -12($fp)             # -'  (store the new n back)
        j inner

next_d:
        # d++;
        lw $t0, -16($fp)             # -.  d++;
        addi $t0, $t0, 1             #  |
        sw $t0, -16($fp)             # -'  (store the new d back)
        j outer

after_loop:
        # if (n > 1) print " " + n;   (a prime factor larger than sqrt)
        lw $t0, -12($fp)             # -.  if (n > 1)
        li $t1, 1                    #  |
        ble $t0, $t1, done           # -'
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $a0, -12($fp)             # -.  print_int(n);
        li $v0, 1                    #  |
        syscall                      # -'

done:
        # print_char('\n');
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'

        # ---- epilogue: tear down the frame, return to the runtime --
        li $v0, 0                    # -.  return 0;  (__start passes it
                                     #  |  through syscall 17)
        lw $ra, -4($fp)              #  |  restore $ra
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr $ra                       # -'

badn:
        li $v0, 4                    # -.  print_string(badNMsg);
        la $a0, badNMsg              #  |  "factor: N must be >= 1\n"
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  exit2(1)
        syscall                      # -'

usage:
        li $v0, 4                    # -.  print_string(usageMsg);
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  exit2(1)
        syscall                      # -'
