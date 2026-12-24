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


# C source — see bubble-sort.c


#PURPOSE:  Bubble sort N ints read from stdin.  N up to 256.  Uses syscall 5
#          (read_int) with the $a3 EOF flag; output is one int per line, sorted.
#
#INVOCATION (one int per line, pipe-friendly):
#    printf '10\n2\n11\n4\n' | spimulator -f bubble-sort.asm
#    spimulator -f bubble-sort.asm < nums.txt
#
#NOTES:    spim's read_int (syscall 5): $v0 = parsed int, $a3 = 0 ok / 1 EOF.
#
#          ONE PROCEDURE PER C FUNCTION: the C's bubble_sort is the procedure
#          bubble_sort below (the same as bubble-sort-1-fixed.asm's), which
#          main calls with `jal`, and the C's my_main is main.  Each has its
#          own SYMBOL TABLE; the .data labels have the global one.  A bracket
#          in the comment column (-. | -') joins the instructions of one C
#          statement, its C on the first line.
#
#          STACK-VISIBLE STYLE: every C local and parameter lives in a stack
#          slot of its procedure's frame; a scratch register holds only a
#          working COPY.  The array `data` is file-scope, so it stays in .data.
#          main makes a `jal`, so it saves $ra; bubble_sort makes none, so it
#          saves only $fp.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type       | bytes | role / notes
#  ------------+------------------+----------+--------------+-------+-----------------------------------
#  data[]      | data (.data)     | —        | int32_t[256] | 1024  | file-scope array; sorted in place
#  usageMsg    | usageMsg (.data) | —        | char[46]     |  46   | the usage line, string literal
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | tested (must be 1), then dead
#  argv        | —           | $a1        | char **   |   4   | unused ((void)argv)
#  n           | -12($fp)    | $t0 (copy) | int32_t   |   4   | count of ints read (also print bound)
#  i           | -16($fp)    | $t0 (copy) | int32_t   |   4   | print index
#  value       | —           | $v0        | int32_t   |   4   | the int read_int returned
#  status      | —           | $a3        | int32_t   |   4   | read_int's 0 ok / 1 EOF
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into the runtime
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  stdin: algorithms/bubble-sort/bubble-sort.input
#  stdout:
#  | 1
#  | 4
#  | 7
#  | 9

        .data
data:       .space 1024                  # 256 ints * 4 bytes
usageMsg:   .asciiz "usage: bubble-sort   (reads ints from stdin)\n"

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        # prologue: main's 16-byte frame (main makes a jal, so it saves $ra)
        addiu $sp, $sp, -16
        sw   $ra, 12($sp)            # -> -4($fp)
        sw   $fp, 8($sp)             # -> -8($fp)
        addiu $fp, $sp, 16

# doc-region-begin read loop
        # if (argc != 1) usage
        li   $t0, 1                  # -.  if (argc != 1)
        bne  $a0, $t0, usage         # -'

        # Read ints from stdin until EOF.
        li   $t0, 0                  # -.  n = 0;
        sw   $t0, -12($fp)           # -'
read_loop:
        lw   $t0, -12($fp)           # -.  while (n < MAX_N)
        li   $t1, 256                #  |
        bge  $t0, $t1, after_read    # -'  (cap at 256)
        li   $v0, 5                  # -.  status = read_int_from_stdin(&value);
        syscall                      # -'  value in $v0, status in $a3
        bnez $a3, after_read         # if (status != 0) break;  (EOF)
        lw   $t0, -12($fp)           # -.  data[n] = value;
        sll  $t1, $t0, 2             #  |  n * 4
        la   $t2, data               #  |
        add  $t2, $t2, $t1           #  |  &data[n]
        sw   $v0, ($t2)              # -'
        addi $t0, $t0, 1             # -.  n++;  (n is still in $t0)
        sw   $t0, -12($fp)           # -'
        j    read_loop
# doc-region-end read loop

after_read:
        la   $a0, data               # -.  bubble_sort(data, n);
        lw   $a1, -12($fp)           #  |
        jal  bubble_sort             # -'

        li   $t0, 0                  # -.  i = 0
        sw   $t0, -16($fp)           # -'
print_loop:
        lw   $t0, -16($fp)           # -.  for (i = 0; i < n; i++)
        lw   $t1, -12($fp)           #  |
        bge  $t0, $t1, print_done    # -'  (leave the loop when i >= n)
        lw   $t0, -16($fp)           # -.  print_int(data[i]);
        sll  $t4, $t0, 2             #  |  i * 4
        la   $t5, data               #  |
        add  $t5, $t5, $t4           #  |  &data[i]
        lw   $a0, 0($t5)             #  |  data[i]
        li   $v0, 1                  #  |  print_int
        syscall                      # -'
        li   $v0, 11                 # -.  print_char('\n');
        li   $a0, 10                 #  |
        syscall                      # -'
        lw   $t0, -16($fp)           # -.  i++
        addi $t0, $t0, 1             #  |
        sw   $t0, -16($fp)           # -'
        j    print_loop
print_done:
        li   $v0, 0                  # -.  return 0;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'

usage:
        li   $v0, 4                  # -.  print_string(usageMsg);
        la   $a0, usageMsg           #  |
        syscall                      # -'
        li   $a0, 1                  # -.  return 1;
        li   $v0, 17                 #  |  exit2(1)
        syscall                      # -'


# void bubble_sort(int32_t* array, int32_t count)
#
#  SYMBOL TABLE (routine: bubble_sort)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  array       | -8($fp)     | $a0, $t5   | int32_t * |   4   | the array to sort (arrives in $a0)
#  count       | -12($fp)    | $a1, $t0   | int32_t   |   4   | its length (arrives in $a1)
#  i           | -16($fp)    | $t0 (copy) | int32_t   |   4   | outer pass index
#  j           | -20($fp)    | $t2 (copy) | int32_t   |   4   | inner comparison index
#  t           | -24($fp)    | $t6 (copy) | int32_t   |   4   | the swap's saved array[j]
#  passes      | -28($fp)    | $t1 (copy) | int32_t   |   4   | count - 1
#  last        | -32($fp)    | $t3 (copy) | int32_t   |   4   | passes - i, this pass's last j
#  next        | -36($fp)    | $t7 (copy) | int32_t   |   4   | array[j + 1]
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  bubble_sort makes no `jal`, so it keeps its return address in $ra and
#  saves only $fp.
bubble_sort:
        # prologue: bubble_sort's 36-byte frame
        addiu $sp, $sp, -36
        sw   $fp, 32($sp)            # -> -4($fp)
        addiu $fp, $sp, 36
        sw   $a0, -8($fp)            # array (arrives in $a0)
        sw   $a1, -12($fp)           # count (arrives in $a1)

        lw   $t0, -12($fp)           # -.  passes = count - 1;
        addi $t1, $t0, -1            #  |
        sw   $t1, -28($fp)           # -'
        li   $t0, 0                  # -.  i = 0
        sw   $t0, -16($fp)           # -'
outer:
        lw   $t0, -16($fp)           # -.  for (i = 0; i < passes; i++)
        lw   $t1, -28($fp)           #  |
        bge  $t0, $t1, outer_done    # -'  (leave the loop when i >= passes)
        lw   $t1, -28($fp)           # -.  last = passes - i;
        lw   $t0, -16($fp)           #  |
        sub  $t3, $t1, $t0           #  |
        sw   $t3, -32($fp)           # -'
        li   $t2, 0                  # -.  j = 0
        sw   $t2, -20($fp)           # -'
inner:
        lw   $t2, -20($fp)           # -.  for (j = 0; j < last; j++)
        lw   $t3, -32($fp)           #  |
        bge  $t2, $t3, inner_done    # -'  (leave the loop when j >= last)
        lw   $t5, -8($fp)            # -.  next = array[j + 1];
        lw   $t2, -20($fp)           #  |
        sll  $t4, $t2, 2             #  |  j * 4
        add  $t5, $t5, $t4           #  |  &array[j]
        lw   $t7, 4($t5)             #  |  array[j + 1], 4 bytes on
        sw   $t7, -36($fp)           # -'
        lw   $t6, 0($t5)             # -.  if (array[j] > next)
        lw   $t7, -36($fp)           #  |
        ble  $t6, $t7, no_swap       # -'  (skip the swap when array[j] <= next)
        sw   $t6, -24($fp)           # t = array[j];  ($t6 holds array[j])
        lw   $t7, -36($fp)           # -.  array[j] = next;
        sw   $t7, 0($t5)             # -'  ($t5 still holds &array[j])
        lw   $t6, -24($fp)           # -.  array[j + 1] = t;
        sw   $t6, 4($t5)             # -'
no_swap:
        lw   $t2, -20($fp)           # -.  j++
        addi $t2, $t2, 1             #  |
        sw   $t2, -20($fp)           # -'
        j    inner
inner_done:
        lw   $t0, -16($fp)           # -.  i++
        addi $t0, $t0, 1             #  |
        sw   $t0, -16($fp)           # -'
        j    outer
outer_done:
        lw   $fp, -4($fp)            # -.  return;  (restore caller's $fp,
        addiu $sp, $sp, 36           #  |  pop the frame, jump back to main)
        jr   $ra                     # -'
