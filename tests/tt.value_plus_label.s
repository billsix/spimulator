# `4+table` as an address is a parse error; `table+4` is table plus 4.
#
# After the integer the parser takes the `+` and wants a second integer, so
# it reports "Expected integer after '+'".  Every engine does the same; the
# port harness compares them on this file.
#
# Invoke:
#   spimulator -f tt.value_plus_label.s
#
# Expected: the parse error on stderr, exit status 2.

        .data
table:  .word 11, 22, 33
        .text
        .globl main
main:   lw $t0, 4+table
        jr $ra
