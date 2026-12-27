# Test that "\\" in a string directive is one backslash.
#
# `.asciiz "a\\nb"` is the four bytes a \ n b: the two backslashes are one
# escape, and the n after them is an ordinary letter.  A decoder with no case
# for "\\" copies the first backslash and then reads the second with the n as
# a newline, which gives the three bytes a \ <newline> b.
#
# Invoke:
#   spimulator -f tt.backslash_escape.s
#
# Expected stdout:
#   a\nb|\|\"|
#   Passed all tests

        .data
letters:    .asciiz "a\\nb|"         # a \ n b and a vertical bar
alone:      .asciiz "\\"             # \
quote:      .asciiz "|\\\"|"         # a backslash and a quote between bars
nl:         .asciiz "\n"
passMsg:    .asciiz "Passed all tests\n"
failMsg:    .asciiz "Failed test\n"

        .text
        .globl main
main:
        move $s0, $ra

        # Print the decoded strings (for a reader of the output).
        la $a0, letters
        li $v0, 4
        syscall
        la $a0, alone
        li $v0, 4
        syscall
        la $a0, quote
        li $v0, 4
        syscall
        la $a0, nl
        li $v0, 4
        syscall

        # letters is a \ n b, a vertical bar, and then the terminating zero
        la $t2, letters
        lbu $t0, 0($t2)
        li $t1, 0x61                 # a
        bne $t0, $t1, fail
        lbu $t0, 1($t2)
        li $t1, 0x5C                 # backslash
        bne $t0, $t1, fail
        lbu $t0, 2($t2)
        li $t1, 0x6E                 # n, not a newline
        bne $t0, $t1, fail
        lbu $t0, 3($t2)
        li $t1, 0x62                 # b
        bne $t0, $t1, fail
        lbu $t0, 4($t2)
        li $t1, 0x7C                 # a vertical bar
        bne $t0, $t1, fail
        lbu $t0, 5($t2)
        bne $t0, $zero, fail

        # alone is one backslash and then the terminating zero
        la $t2, alone
        lbu $t0, 0($t2)
        li $t1, 0x5C
        bne $t0, $t1, fail
        lbu $t0, 1($t2)
        bne $t0, $zero, fail

        # quote is a bar, a backslash, a quote, a bar, and then the
        # terminating zero
        la $t2, quote
        lbu $t0, 1($t2)
        li $t1, 0x5C
        bne $t0, $t1, fail
        lbu $t0, 2($t2)
        li $t1, 0x22                 # "
        bne $t0, $t1, fail
        lbu $t0, 3($t2)
        li $t1, 0x7C
        bne $t0, $t1, fail
        lbu $t0, 4($t2)
        bne $t0, $zero, fail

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
