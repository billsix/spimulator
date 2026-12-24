# Teaching mode: a SYMBOL TABLE (global) names file-scope data in every
# routine: a load or store of count_word is narrated as the C variable
# count, in main and in bump.  The golden is
# tt.explain_views.global.expected.
#
#   int32_t count = 2;
#   void bump(void) { count = count + 1; }
#   int main(void) { int32_t count_copy; bump(); count_copy = count; print_int(count_copy); return 0; }

#  SYMBOL TABLE (global)
#
#  C variable  | memory addr | register | C type  | bytes | role / notes
#  ------------+-------------+----------+---------+-------+---------------------
#  count       | count_word (.data) | — | int32_t |   4   | file-scope counter

        .data
count_word: .word 2

        .text
        .globl main

#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+---------------------
#  count_copy  | -12($fp)    | —        | int32_t   |   4   | what main prints
#  (saved $ra) | -4($fp)     | —        | code addr |   4   | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |   4   | caller's frame pointer
main:
        # prologue
        addiu   $sp, $sp, -12
        sw      $ra, 8($sp)
        sw      $fp, 4($sp)
        addiu   $fp, $sp, 12

        # bump();
        jal     bump

        # count_copy = count;
        lw      $t0, count_word      # -.  count_copy = count;
        sw      $t0, -12($fp)        # -'

        # print_int(count_copy);
        lw      $a0, -12($fp)        # -.  print_int(count_copy);
        li      $v0, 1               #  |
        syscall                      # -'

        # return 0;
        li      $v0, 0
        lw      $ra, -4($fp)
        lw      $fp, -8($fp)
        addiu   $sp, $sp, 12
        jr      $ra

# void bump(void): a leaf with no locals, so no frame and no table of its
# own; the global table names count here too.
        .globl bump
bump:
        # count = count + 1;
        lw      $t0, count_word      # -.  count = count + 1;
        addi    $t0, $t0, 1          #  |
        sw      $t0, count_word      # -'
        jr      $ra
