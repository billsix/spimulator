#==============================================================
# abs-demo.asm — exercise libstdlib's abs + labs.  Produces
# byte-identical output to abs-demo.c.
#
# Load order: libstdlib.asm provides labs.  libctype.asm must
# ALSO be loaded — even though abs/labs don't call it, libstdlib
# as a whole contains atoi which references isspace+isdigit, and
# those symbols must resolve for the whole load to parse.
#
#   spimulator -f libctype.asm -f libstdlib.asm -f abs-demo.asm
#==============================================================
#
# STACK-VISIBLE STYLE: main's C locals — the loop index i and the
# current case value v — live in stack slots; a scratch register holds
# only a working COPY.  v needs a home because it is used across
# several `jal`s (printed, passed to absolute, printed again, passed
# to labsolute).  main saves $ra for its jals.  The case table is
# file-scope data in .data; _ps/_pi are leaf print helpers; absolute/
# labsolute are library routines (loaded separately).  No #CANONICAL:
# a driver that `jal`s into libstdlib can't be assembled standalone by
# the value-checker; golden-tested via run-demo.sh.
# Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable       | memory addr     | register | C type     | bytes | role / notes
#  -----------------+-----------------+----------+------------+-------+----------------------------
#  cases[]          | cases (.data)   | —        | int32_t[8] |   32  | file-scope table of test values
#  N_CASES          | n_cases (.data) | —        | int32_t    |   4   | the C's #define, kept as a word (8)
#  fmt_abs          | fmt_abs (.data) | —        | char[10]   |   10  | string literal
#  fmt_mid          | fmt_mid (.data) | —        | char[5]    |   5   | string literal
#  fmt_lab          | fmt_lab (.data) | —        | char[15]   |   15  | string literal
#  fmt_nl           | fmt_nl (.data)  | —        | char[2]    |   2   | print_char('\n') as a string
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+----------------------------
#  i           | -12($fp)    | $t0 (copy) | int32_t   |   4   | loop index 0..n_cases-1
#  v           | -16($fp)    | $t0 (copy) | int32_t   |   4   | cases[i]; printed and passed to abs/labs
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal _ps / absolute / labsolute / _pi
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer

        .data
# Inputs as a .word table.  Same set as abs-demo.c.
        .align  2
cases:    .word   0
          .word   1
          .word   -1
          .word   100
          .word   -100
          .word   2147483647         # INT_MAX
          .word   -2147483647        # -INT_MAX
          .word   -2147483648        # INT_MIN — abs returns INT_MIN
n_cases:  .word   8

# Format strings.  Library uses the longer names absolute /
# labsolute (vs. the C library's abs / labs).
fmt_abs:  .asciiz "absolute("
fmt_mid:  .asciiz ") = "
fmt_lab:  .asciiz "    labsolute("
fmt_nl:   .asciiz "\n"

        .text
        .globl  main
# void _start(void)
main:
        # ---- prologue: build main's 16-byte stack frame ------------
        addiu   $sp, $sp, -16
        sw      $ra, 12($sp)        # -> -4($fp)
        sw      $fp, 8($sp)         # -> -8($fp)
        addiu   $fp, $sp, 16

        li      $t0, 0              # -.  i = 0  (for: initialise)
        sw      $t0, -12($fp)       # -'

loop:
        lw      $t0, -12($fp)       # -.  for (...; i < N_CASES; ...)
        lw      $t1, n_cases        #  |  N_CASES
        bge     $t0, $t1, done      # -'  i >= N_CASES -> done

        # v = cases[i];
        sll     $t2, $t0, 2         # -.  v = cases[i];
        la      $t1, cases          #  |  ($t2 = i * 4)
        addu    $t1, $t1, $t2       #  |  &cases[i]
        lw      $t0, 0($t1)         #  |  cases[i]
        sw      $t0, -16($fp)       # -'

        # print "absolute("
        la      $a0, fmt_abs        # -.  print_string(fmt_abs);
        jal     _ps                 # -'
        # print v
        lw      $a0, -16($fp)       # -.  print_int(cases[i]);  (v)
        jal     _pi                 # -'
        # print ") = "
        la      $a0, fmt_mid        # -.  print_string(fmt_mid);
        jal     _ps                 # -'
        # absolute(v)
        lw      $a0, -16($fp)       # -.  print_int(absolute(cases[i]));
        jal     absolute            #  |  absolute(v) -> $v0
        move    $a0, $v0            #  |  the result is print_int's argument
        jal     _pi                 # -'

        # print "    labsolute("
        la      $a0, fmt_lab        # -.  print_string(fmt_lab);
        jal     _ps                 # -'
        # print v (same value, as long)
        lw      $a0, -16($fp)       # -.  print_int((int32_t)cases[i]);  (v)
        jal     _pi                 # -'
        # print ") = "
        la      $a0, fmt_mid        # -.  print_string(fmt_mid);
        jal     _ps                 # -'
        # labsolute(v)
        lw      $a0, -16($fp)       # -.  print_int((int32_t)labsolute(...));
        jal     labsolute           #  |  labsolute((long)cases[i]) -> $v0
        move    $a0, $v0            #  |  the result is print_int's argument
        jal     _pi                 # -'

        # newline
        la      $a0, fmt_nl         # -.  print_char('\n');  (as a string)
        jal     _ps                 # -'

        # i++;
        lw      $t0, -12($fp)       # -.  i++  (for: update)
        addiu   $t0, $t0, 1         #  |
        sw      $t0, -12($fp)       # -'  store the new i back to its slot
        j       loop

done:
        # ---- epilogue ----------------------------------------------
        li      $v0, 0
        lw      $ra, -4($fp)
        lw      $fp, -8($fp)
        addiu   $sp, $sp, 16
        jr      $ra

#--------------------------------------------------------------
# Private print helpers (leaf wrappers around the syscalls).
#--------------------------------------------------------------

_ps:
        li      $v0, 4
        syscall
        jr      $ra

_pi:
        li      $v0, 1
        syscall
        jr      $ra
