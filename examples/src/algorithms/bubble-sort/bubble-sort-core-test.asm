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


# C source — see bubble-sort-core-test.c

# Invocation (no input; runs the test battery):
#   spimulator -f bubble-sort-core-test.asm   ->  "<input> => <sorted>" per case

# PURPOSE:  Unit tests for the bubble-sort core.  bubble_sort(array, count) sorts
#           an array in place (no I/O), so it can be driven by a table of
#           hardcoded arrays.  main loops the cases, printing "<input> => <sorted>".
#
#           ONE PROCEDURE PER C FUNCTION: the C's bubble_sort and print_ints are
#           the procedures of the same names below (bubble_sort is the same as
#           bubble-sort-1-fixed.asm's), which main calls with `jal`, and the C's
#           my_main is main.  Each has its own SYMBOL TABLE; the .data labels
#           have the global one.  A bracket in the comment column (-. | -')
#           joins the instructions of one C statement, its C on the first line.
#
#           STACK-VISIBLE STYLE: every C local and parameter lives in a stack
#           slot of its procedure's frame; a scratch register holds only a
#           working COPY.  The case arrays are file-scope data in .data.  main
#           makes jals, so it saves $ra; bubble_sort and print_ints make none,
#           so they save only $fp.
#           Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr        | register | C type      | bytes | role / notes
#  ------------+--------------------+----------+-------------+-------+-------------------------------------
#  arrow       | arrow (.data)      | —        | char[5]     |   5   | " => ", string literal
#  c0[]        | c0 (.data)         | —        | int32_t[7]  |  28   | case 0: unsorted
#  c1[]        | c1 (.data)         | —        | int32_t[5]  |  20   | case 1: already sorted
#  c2[]        | c2 (.data)         | —        | int32_t[5]  |  20   | case 2: reversed
#  c3[]        | c3 (.data)         | —        | int32_t[5]  |  20   | case 3: duplicates
#  c4[]        | c4 (.data)         | —        | int32_t[1]  |   4   | case 4: one element
#  c5[]        | c5 (.data)         | —        | int32_t[5]  |  20   | case 6: negatives (case 5 is empty)
#  cases[]     | cases (.data)      | —        | int32_t*[7] |  28   | each case's array; 0 = the empty case
#  lens[]      | lens (.data)       | —        | int32_t[7]  |  28   | each case's length
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  argc        | —           | $a0        | int       |   4   | unused ((void)argc)
#  argv        | —           | $a1        | char **   |   4   | unused ((void)argv)
#  case_count  | -12($fp)    | $t1 (copy) | int32_t   |   4   | sizeof(lens) / sizeof(lens[0]) = 7
#  i           | -16($fp)    | $t0 (copy) | int32_t   |   4   | case index
#  (cases[i])  | -20($fp)    | $a0 (copy) | int32_t * |   4   | this case's array, loaded once per case
#  (lens[i])   | -24($fp)    | $a1 (copy) | int32_t   |   4   | this case's length, loaded once per case
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | return into the runtime
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  No #CANONICAL block: the empty-array case prints the line " => " (a trailing
#  space), which a comment-based anchor can't carry.  Golden-tested via run-demo.sh.

        .data
arrow:      .asciiz " => "
c0:         .word 5, 3, 8, 1, 9, 2, 7
c1:         .word 1, 2, 3, 4, 5
c2:         .word 5, 4, 3, 2, 1
c3:         .word 3, 1, 3, 2, 1
c4:         .word 42
c5:         .word -3, 5, -1, 0, 2
cases:      .word c0, c1, c2, c3, c4, 0, c5    # 0 = the empty case (n = 0)
lens:       .word 7, 5, 5, 5, 1, 0, 5

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        # prologue: main's 24-byte frame (main makes jals, so it saves $ra)
        addiu $sp, $sp, -24
        sw   $ra, 20($sp)            # -> -4($fp)
        sw   $fp, 16($sp)            # -> -8($fp)
        addiu $fp, $sp, 24

        li   $t0, 7                  # -.  case_count = (int32_t)(sizeof(lens) /
        sw   $t0, -12($fp)           # -'                sizeof(lens[0]));  28 / 4
        li   $t0, 0                  # -.  i = 0
        sw   $t0, -16($fp)           # -'
mt_loop:
        lw   $t0, -16($fp)           # -.  for (i = 0; i < case_count; i++)
        lw   $t1, -12($fp)           #  |
        bge  $t0, $t1, mt_done       # -'  (leave the loop when i >= case_count)
        # load cases[i] and lens[i] once, into this case's two slots
        sll  $t2, $t0, 2             # -.  (cases[i])
        la   $t1, cases              #  |
        add  $t1, $t1, $t2           #  |  &cases[i]
        lw   $t3, 0($t1)             #  |
        sw   $t3, -20($fp)           # -'
        la   $t1, lens               # -.  (lens[i])
        add  $t1, $t1, $t2           #  |  &lens[i]
        lw   $t3, 0($t1)             #  |
        sw   $t3, -24($fp)           # -'

        lw   $a0, -20($fp)           # -.  print_ints(cases[i], lens[i]);
        lw   $a1, -24($fp)           #  |
        jal  print_ints              # -'  the input
        la   $a0, arrow              # -.  print_string(arrow);
        li   $v0, 4                  #  |
        syscall                      # -'
        lw   $a0, -20($fp)           # -.  bubble_sort(cases[i], lens[i]);
        lw   $a1, -24($fp)           #  |
        jal  bubble_sort             # -'  sort in place
        lw   $a0, -20($fp)           # -.  print_ints(cases[i], lens[i]);
        lw   $a1, -24($fp)           #  |
        jal  print_ints              # -'  now sorted
        li   $v0, 11                 # -.  print_char('\n');
        li   $a0, 10                 #  |
        syscall                      # -'

        lw   $t0, -16($fp)           # -.  i++
        addi $t0, $t0, 1             #  |
        sw   $t0, -16($fp)           # -'
        j    mt_loop
mt_done:
        li   $v0, 0                  # -.  return 0;
        lw   $ra, -4($fp)            #  |  restore $ra
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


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


# void print_ints(const int32_t* array, int32_t count)
#   (space-separated, no trailing space; nothing for count == 0)
#
#  SYMBOL TABLE (routine: print_ints)
#
#  C variable  | memory addr | register   | C type          | bytes | role / notes
#  ------------+-------------+------------+-----------------+-------+---------------------------
#  array       | -8($fp)     | $a0, $t1   | const int32_t * |   4   | the ints to print (arrives in $a0)
#  count       | -12($fp)    | $a1, $t1   | int32_t         |   4   | how many (arrives in $a1)
#  i           | -16($fp)    | $t0 (copy) | int32_t         |   4   | print index
#  (saved $fp) | -4($fp)     | —          | frame ptr       |   4   | caller's frame pointer
#
#  print_ints makes no `jal` (only syscalls), so it keeps its return
#  address in $ra and saves only $fp.
print_ints:
        # prologue: print_ints's 16-byte frame
        addiu $sp, $sp, -16
        sw   $fp, 12($sp)            # -> -4($fp)
        addiu $fp, $sp, 16
        sw   $a0, -8($fp)            # array (arrives in $a0)
        sw   $a1, -12($fp)           # count (arrives in $a1)

        li   $t0, 0                  # -.  i = 0
        sw   $t0, -16($fp)           # -'
pi_loop:
        lw   $t0, -16($fp)           # -.  for (i = 0; i < count; i++)
        lw   $t1, -12($fp)           #  |
        bge  $t0, $t1, pi_done       # -'  (leave the loop when i >= count)
        beqz $t0, pi_print           # if (i > 0)  (no space before the first)
        li   $v0, 11                 # -.  print_char(' ');
        li   $a0, ' '                #  |
        syscall                      # -'
pi_print:
        lw   $t1, -8($fp)            # -.  print_int(array[i]);
        lw   $t0, -16($fp)           #  |
        sll  $t2, $t0, 2             #  |  i * 4
        add  $t3, $t1, $t2           #  |  &array[i]
        lw   $a0, 0($t3)             #  |  array[i]
        li   $v0, 1                  #  |  print_int (signed)
        syscall                      # -'
        lw   $t0, -16($fp)           # -.  i++
        addi $t0, $t0, 1             #  |
        sw   $t0, -16($fp)           # -'
        j    pi_loop
pi_done:
        lw   $fp, -4($fp)            # -.  return;  (restore caller's $fp,
        addiu $sp, $sp, 16           #  |  pop the frame, jump back to main)
        jr   $ra                     # -'
