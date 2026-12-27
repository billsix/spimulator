# Test that a named constant may be 0.
#
# `NAME = 3` defines a constant an instruction or a data directive can use.
# `NAME = 0` must do the same: a symbol table that reads the value 0 as "not
# defined yet" loads the program and then stops at the first instruction that
# uses the name, with "Instruction references undefined symbol".
#
# Invoke:
#   spimulator -f tt.zero_constant.s
#
# Expected stdout:
#   Passed all tests

ZERO = 0
THREE = 3

        .data
words:      .word THREE, ZERO, THREE
passMsg:    .asciiz "Passed all tests\n"
failMsg:    .asciiz "Failed test\n"

        .text
        .globl main
main:
        move $s0, $ra

        # an immediate operand
        li $t0, 7
        li $t0, ZERO
        bne $t0, $zero, fail

        # a branch that compares with the constant
        li $t0, 0
        bne $t0, ZERO, fail
        beq $t0, ZERO, taken
        j fail
taken:
        # arithmetic with it
        li $t1, 5
        addi $t2, $t1, ZERO
        bne $t2, $t1, fail

        # the constant used after a nonzero one, and in an offset
        li $t3, THREE
        addi $t3, $t3, ZERO
        li $t4, 3
        bne $t3, $t4, fail
        la $t5, words
        lw $t6, ZERO($t5)
        bne $t6, $t4, fail

        # a data word holding it
        lw $t6, 4($t5)
        bne $t6, $zero, fail
        lw $t6, 8($t5)
        bne $t6, $t4, fail

        la $a0, passMsg
        li $v0, 4
        syscall
        move $ra, $s0
        jr $ra

fail:
        la $a0, failMsg
        li $v0, 4
        syscall
        li $a0, 1
        li $v0, 17
        syscall
