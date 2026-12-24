# Teaching mode: at level 1, the C statement of a bracket in the comment
# column (`-.` on its first instruction, `|` on the middle ones, `-'` on
# the last) heads its instructions, indented under the group's full-line
# heading.  The golden is tt.explain_views.brackets.expected.
#
#   int main(void) {
#     int32_t i;
#     int32_t sum;
#     sum = 0;
#     for (i = 1; i <= 2; i++) sum = sum + i * '(';
#     print_int(sum);
#     return 0;
#   }
#
# It covers: a bracket under a heading that says something else; a
# bracket that says the same as its heading (shown once); a statement
# continued on a middle line while a parenthesis is open; an instruction
# after a bracket with no mark of its own; a `#` and a parenthesis in a
# quoted character, which neither start a comment nor open a statement;
# and a loop, whose pass shows the brackets again.

        .text
        .globl main

#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------
#  i           | -12($fp)    | $t0 (copy) | int32_t   |   4   | loop counter, 1..2
#  sum         | -16($fp)    | $t1 (copy) | int32_t   |   4   | running total
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
main:
        # the frame
        addiu   $sp, $sp, -16
        sw      $fp, 8($sp)
        addiu   $fp, $sp, 16

        # sum = 0;
        li      $t1, 0               # -.  sum = 0;
        sw      $t1, -16($fp)        # -'

        # for (i = 1; i <= 2; i++)
        li      $t0, 1               # -.  i = 1;
        sw      $t0, -12($fp)        # -'
loop:
        lw      $t0, -12($fp)        # -.  i <= 2
        li      $t2, 2               #  |
        bgt     $t0, $t2, done       # -'  (leave the loop when i > 2)
        # sum = sum + i * '(';
        li      $t3, '('             # -.  sum = sum + (i
        mul     $t3, $t0, $t3        #  |      * '(');
        lw      $t1, -16($fp)        #  |  sum
        add     $t1, $t1, $t3        #  |
        sw      $t1, -16($fp)        # -'
        li      $t4, '#'             # a quoted #, not a comment
        lw      $t0, -12($fp)        # -.  i++
        addi    $t0, $t0, 1          #  |
        sw      $t0, -12($fp)        # -'
        j       loop

done:
        # print_int(sum);
        lw      $a0, -16($fp)        # -.  print_int(sum);
        li      $v0, 1               #  |
        syscall                      # -'
        # return 0;
        li      $v0, 0
        lw      $fp, -8($fp)
        addiu   $sp, $sp, 16
        jr      $ra
