# `label-4` with no spaces is a parse error; `label - 4` is label minus 4.
#
# The scanner reads `-4` as one integer, so after `size` the parser sees an
# integer where it wants `-` and reports "Extra tokens after instruction".
# Every engine does the same; the port harness compares them on this file.
#
# Invoke:
#   spimulator -f tt.label_minus_no_space.s
#
# Expected: the parse error on stderr, exit status 2.

        .data
size:   .word 1, 2, 3
        .text
        .globl main
main:   addiu $t0, $t1, size-4
        jr $ra
