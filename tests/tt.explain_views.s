# Teaching-mode views: a small program in the demos' style, for the
# goldens of each view (tt.explain_views.*.expected).  It has statement
# comments, a SYMBOL TABLE, a loop, a call and a pseudo-instruction the
# assembler writes as two instructions.
#
#   int32_t total(int32_t n) { int32_t sum = 0; while (n > 0) { sum += n; n--; } return sum; }
#   int main(void) { print_int(total(2)); return 0; }

        .data
nl:     .asciiz "\n"

        .text
        .globl main

# ------------------------------------------------------------------
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register | role / notes
#  ------------+-------------+----------+---------------------------
#  (saved $ra) | -4($fp)     | —        | return address
#  (saved $fp) | -8($fp)     | —        | caller's frame pointer
# ------------------------------------------------------------------
main:
        # prologue
        addiu   $sp, $sp, -8
        sw      $ra, 4($sp)
        sw      $fp, 0($sp)
        addiu   $fp, $sp, 8

        # print_int(total(2));
        li      $a0, 2
        jal     total
        move    $a0, $v0
        li      $v0, 1
        syscall

        # print_string("\n");
        li      $v0, 4
        la      $a0, nl
        syscall

        # return 0;
        li      $v0, 0
        lw      $ra, -4($fp)
        lw      $fp, -8($fp)
        addiu   $sp, $sp, 8
        jr      $ra

# ------------------------------------------------------------------
#  SYMBOL TABLE (routine: total)
#
#  C variable  | memory addr | register | role / notes
#  ------------+-------------+----------+---------------------------
#  n           | —           | $a0      | the argument, counted down
#  sum         | -4($fp)     | —        | running total
#  (saved $fp) | -8($fp)     | —        | caller's frame pointer
# ------------------------------------------------------------------
total:
        # prologue
        addiu   $sp, $sp, -8
        sw      $fp, 0($sp)
        addiu   $fp, $sp, 8

        # int32_t sum = 0;
        sw      $zero, -4($fp)

        # while (n > 0) {
again:
        ble     $a0, 0, finish

        # sum += n;
        lw      $t0, -4($fp)
        add     $t0, $t0, $a0
        sw      $t0, -4($fp)

        # n--;
        addi    $a0, $a0, -1
        b       again

        # return sum;
finish:
        lw      $v0, -4($fp)
        lw      $fp, -8($fp)
        addiu   $sp, $sp, 8
        jr      $ra
