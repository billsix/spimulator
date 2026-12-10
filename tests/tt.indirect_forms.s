# The indirect forms of a load or store's address, each read through a
# register: label($reg), label+constant($reg), and ($reg) with no offset.
# Prints "20 30 10 20": arr[1], arr[2], arr[0], then arr[0] after a store.
        .data
arr:    .word   10, 20, 30, 40
        .text
        .globl  main
main:   li      $t1, 4
        lw      $t0, arr($t1)       # label + register
        lw      $t2, arr+4($t1)     # label + constant + register
        la      $t3, arr
        lw      $t4, ($t3)          # register, no offset
        sw      $t0, ($t3)
        lw      $t5, ($t3)
        move    $a0, $t0
        li      $v0, 1
        syscall
        li      $a0, 32
        li      $v0, 11
        syscall
        move    $a0, $t2
        li      $v0, 1
        syscall
        li      $a0, 32
        li      $v0, 11
        syscall
        move    $a0, $t4
        li      $v0, 1
        syscall
        li      $a0, 32
        li      $v0, 11
        syscall
        move    $a0, $t5
        li      $v0, 1
        syscall
        li      $v0, 10
        syscall
