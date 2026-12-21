# Copyright (c) 2021-2026 William Emerison Six
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.


# C source — see bubble-sort-dynamic.c


#PURPOSE:  Bubble sort every int read from stdin, however many there are.  The
#          array starts at the break and grows by one int (sbrk 4) per number,
#          so it is always as long as the input.  Output: one int per line.
#
#INVOCATION (one int per line, pipe-friendly):
#    printf '10\n2\n11\n4\n' | spimulator -f bubble-sort-dynamic.asm
#    spimulator -f bubble-sort-dynamic.asm < nums.txt
#
#NOTES:    spim's sbrk (syscall 9): $a0 = bytes to add to the break, $v0 = the
#          OLD break, the start of the new bytes.  sbrk(0) asks for the break
#          without moving it.  The C version's os_brk takes the new END address
#          instead; both leave the array in one piece, since nothing else
#          moves the break while it grows.
#          spim's read_int (syscall 5): $v0 = parsed int, $a3 = 0 ok / 1 EOF.
#
#          STACK-VISIBLE STYLE: the C locals `data` (the array's address), `n`,
#          `value`, `i`, `j`, `last`, `next` and `t` live in stack slots; a
#          scratch register holds only a working COPY.  `value` needs its slot
#          because the sbrk that follows the read reuses $v0.  No `jal`, so main
#          saves $fp but not $ra.  The swap is the same C, and so the same
#          instructions, as bubble-sort-1-fixed.asm's bubble_sort.
#
#          The C has one function, my_main, which is main here.  A bracket in
#          the comment column (-. | -') joins the instructions of one C
#          statement, its C on the first line.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable | memory addr      | register | C type   | bytes | role / notes
#  -----------+------------------+----------+----------+-------+-------------------------------
#  usageMsg   | usageMsg (.data) | —        | char[54] |  54   | the usage line, string literal
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  n           | -8($fp)     | $t0 (copy) | int       |   4   | count of ints read (also print bound)
#  i           | -12($fp)    | $t1 (copy) | int       |   4   | outer pass index (also the print index)
#  j           | -16($fp)    | $t3 (copy) | int       |   4   | inner comparison index
#  data        | -20($fp)    | $t5 (copy) | int *     |   4   | the array: the break when the run started
#  value       | -24($fp)    | $v0 (read) | int       |   4   | the number just read
#  last        | -28($fp)    | $t2 (copy) | int       |   4   | n - 1 - i: the inner loop's bound
#  next        | -32($fp)    | $t7 (copy) | int       |   4   | data[j + 1]
#  t           | -36($fp)    | $t6 (copy) | int       |   4   | the swap's saved data[j]
#  status      | —           | $a3        | int       |   4   | read_int's 0 ok / 1 EOF
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  SNAPSHOT (input: bubble-sort.input = 9 4 1 7, at read_loop after the third
#  number is stored, before the fourth read)
#
#          main's stack frame                     the array, above the break
#     +-----------------------------+           +--------------------------+
#     | -8($fp)  n     = 3          |           | 0x10040000  data[0] = 9  |
#     | -20($fp) data  = 0x10040000 | --------> | 0x10040004  data[1] = 4  |
#     | -24($fp) value = 1          |           | 0x10040008  data[2] = 1  |
#     +-----------------------------+           +--------------------------+
#                                                 break = 0x1004000c
#
#     The fourth read returns 7; sbrk(4) returns 0x1004000c and moves the
#     break to 0x10040010; 7 is stored at 0x1004000c and n becomes 4.  The
#     fifth read sets $a3 = 1 (end of input), and the sort runs on 4 ints.
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: algorithms/bubble-sort/bubble-sort.input
#  stdout:
#  | 1
#  | 4
#  | 7
#  | 9

        .data
usageMsg:   .asciiz "usage: bubble-sort-dynamic   (reads ints from stdin)\n"

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -40
        sw $fp, 36($sp)              # -> -4($fp)
        addiu $fp, $sp, 40

        # if (argc != 1) usage
        li $t0, 1                    # -.  if (argc != 1)
        bne $a0, $t0, usage          # -'

        # data = os_brk(0): the array starts at the current break.
        li $a0, 0                    # -.  data = (int*)os_brk(0);
        li $v0, 9                    #  |  9 = sbrk; sbrk(0) moves nothing
        syscall                      #  |
        sw $v0, -20($fp)             # -'  data = the break
        li $t0, 0                    # -.  n = 0;
        sw $t0, -8($fp)              # -'

        # while (1): status = read_int_from_stdin(&value)
read_loop:
        li $v0, 5                    # -.  status = read_int_from_stdin(&value);
        syscall                      # -'  value in $v0, status in $a3
        bnez $a3, after_read         # if (status != 0) break;  EOF
        sw $v0, -24($fp)             # value  (home it before sbrk reuses $v0)
        # Move the break past one more int.
        li $a0, 4                    # -.  os_brk(data + n + 1);
        li $v0, 9                    #  |  sbrk(4): $v0 = &data[n], old break
        syscall                      # -'
        lw $t0, -8($fp)              # -.  data[n] = value;
        sll $t1, $t0, 2              #  |  n * 4
        lw $t5, -20($fp)             #  |  data
        addu $t5, $t5, $t1           #  |  &data[n]
        lw $t2, -24($fp)             #  |  value
        sw $t2, 0($t5)               # -'
        addi $t0, $t0, 1             # -.  n = n + 1;
        sw $t0, -8($fp)              # -'
        j read_loop

after_read:
        # for (i = 0; i < n; i++)
        li $t1, 0                    # -.  i = 0
        sw $t1, -12($fp)             # -'
outer:
        lw $t1, -12($fp)             # -.  for (i = 0; i < n; i++)
        lw $t0, -8($fp)              #  |
        bge $t1, $t0, after_sort     # -'  (leave the loop when i >= n)
        sub $t2, $t0, $t1            # -.  last = n - 1 - i;
        addi $t2, $t2, -1            #  |
        sw $t2, -28($fp)             # -'
        li $t3, 0                    # -.  j = 0
        sw $t3, -16($fp)             # -'
inner:
        lw $t3, -16($fp)             # -.  for (j = 0; j < last; j++)
        lw $t2, -28($fp)             #  |
        bge $t3, $t2, next_outer     # -'  (leave the loop when j >= last)
        lw $t5, -20($fp)             # -.  next = data[j + 1];
        lw $t3, -16($fp)             #  |
        sll $t4, $t3, 2              #  |  j * 4
        addu $t5, $t5, $t4           #  |  &data[j]
        lw $t7, 4($t5)               #  |  data[j + 1], 4 bytes on
        sw $t7, -32($fp)             # -'
        lw $t6, 0($t5)               # -.  if (data[j] > next)
        lw $t7, -32($fp)             #  |
        ble $t6, $t7, no_swap        # -'  (skip the swap when data[j] <= next)
        sw $t6, -36($fp)             # t = data[j];  ($t6 holds data[j])
        lw $t7, -32($fp)             # -.  data[j] = next;
        sw $t7, 0($t5)               # -'  ($t5 still holds &data[j])
        lw $t6, -36($fp)             # -.  data[j + 1] = t;
        sw $t6, 4($t5)               # -'
no_swap:
        lw $t3, -16($fp)             # -.  j++
        addi $t3, $t3, 1             #  |
        sw $t3, -16($fp)             # -'
        j inner
next_outer:
        lw $t1, -12($fp)             # -.  i++
        addi $t1, $t1, 1             #  |
        sw $t1, -12($fp)             # -'
        j outer

after_sort:
        # for (i = 0; i < n; i++) print data[i]
        li $t1, 0                    # -.  i = 0
        sw $t1, -12($fp)             # -'
print_loop:
        lw $t1, -12($fp)             # -.  for (i = 0; i < n; i++)
        lw $t0, -8($fp)              #  |
        bge $t1, $t0, print_done     # -'  (leave the loop when i >= n)
        sll $t4, $t1, 2              # -.  print_int(data[i]);
        lw $t5, -20($fp)             #  |  data
        addu $t5, $t5, $t4           #  |  &data[i]
        lw $a0, 0($t5)               #  |
        li $v0, 1                    #  |  print_int
        syscall                      # -'
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $t1, -12($fp)             # -.  i++
        addi $t1, $t1, 1             #  |
        sw $t1, -12($fp)             # -'
        j print_loop

print_done:
        li $v0, 0                    # -.  return 0;  (__start passes it
                                     #  |  through syscall 17)
        lw $fp, -4($fp)              #  |
        addiu $sp, $sp, 40           #  |
        jr $ra                       # -'

usage:
        li $v0, 4                    # -.  print_string("usage: ...");
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  exit2(1)
        syscall                      # -'
