# Teaching-mode values in an unsigned branch.
#
# An unsigned comparison shows its operands as unsigned numbers, and a value
# too large to be a count (above 65535) in hexadecimal.  A register holding
# -1 is 0xffffffff there, not 4294967295 beside a smaller value in hex; a
# small value stays decimal.  Each branch has a nop after it, so the program
# runs the same with and without -delayed_branches.
        .text
main:   li      $t0, -1
        li      $t1, 70000
        li      $t2, 7
        bltu    $t1, $t0, big       # 70000 below 0xffffffff, taken
        nop
        li      $v0, 99
big:    bgeu    $t0, $t2, small     # 0xffffffff at least 7, taken
        nop
        li      $v0, 98
small:  bltu    $t2, $t1, signed    # 7 below 70000, taken
        nop
        li      $v0, 97
signed: blt     $t0, $t2, out       # signed: -1 less than 7, taken
        nop
        li      $v0, 96
out:    li      $v0, 0
        jr      $ra
        nop
