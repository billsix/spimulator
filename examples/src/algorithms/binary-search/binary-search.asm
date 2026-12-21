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


# C source — see binary-search.c


# Invocations (sorted ints, one per line — see bubble-sort for why):
#   printf '1\n3\n5\n7\n9\n' | spimulator -f binary-search.asm 5
#   seq 1 100               | spimulator -f binary-search.asm 42
#   spimulator -f binary-search.asm 5 < sorted-ints.txt


#PURPOSE:  linear + binary search for TARGET on a sorted array read from stdin.
#          TARGET from argv[1].  Array up to 256 ints.  (The .asm reads the array
#          from stdin and tracks a runtime count n, unlike binary-search.c's
#          fixed static array — there is no shared golden.  So each search
#          procedure takes n as a second argument, in $a1, where the C uses the
#          constant DATA_LEN.)
#
#          ONE PROCEDURE PER C FUNCTION: the C's linear_search, binary_search
#          and print_result are the procedures of the same names below, which
#          main calls with `jal`, and the C's my_main is main.  Each has its own
#          SYMBOL TABLE; the .data labels have the global one.  A bracket in the
#          comment column (-. | -') joins the instructions of one C statement,
#          its C on the first line.
#
#          STACK-VISIBLE STYLE: every C local and parameter lives in a stack
#          slot of its procedure's frame; a scratch register holds only a
#          working COPY.  The array `data` is file-scope, so it stays in .data.
#          main makes jals, so it saves $ra; the other three make none, so they
#          save only $fp.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable | memory addr      | register | C type    | bytes | role / notes
#  -----------+------------------+----------+-----------+-------+------------------------------------------
#  data[]     | data (.data)     | —        | int[256]  | 1024  | file-scope array filled from stdin
#  linMsg     | linMsg (.data)   | —        | char[9]   |   9   | "linear: ", string literal
#  binMsg     | binMsg (.data)   | —        | char[9]   |   9   | "binary: ", string literal
#  nfMsg      | nfMsg (.data)    | —        | char[10]  |  10   | "not found", string literal
#  usageMsg   | usageMsg (.data) | —        | char[56]  |  56   | the usage line, string literal
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  target      | -12($fp)    | $a0 (copy) | int       |   4   | search key (argv[1]); passed in $a0
#  n           | -16($fp)    | $a1 (copy) | int       |   4   | count of ints read (asm only); passed in $a1
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal atoi / *_search / print_result
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  args: 5
#  stdin: algorithms/binary-search/binary-search.input
#  stdout:
#  | linear: 2
#  | binary: 2

        .data
data:       .space 1024                  # 256 ints * 4 bytes
linMsg:     .asciiz "linear: "
binMsg:     .asciiz "binary: "
nfMsg:      .asciiz "not found"
usageMsg:   .asciiz "usage: binary-search TARGET   (sorted ints from stdin)\n"

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        addiu $sp, $sp, -16
        sw $ra, 12($sp)              # -> -4($fp)
        sw $fp, 8($sp)               # -> -8($fp)
        addiu $fp, $sp, 16

        li $t0, 2                    # -.  if (argc != 2)
        bne $a0, $t0, usage          # -'

        # target = atoi(argv[1])
        lw $a0, 4($a1)               # -.  target = parse_int(argv[1]);
        jal atoi                     #  |
        sw $v0, -12($fp)             # -'

        # Read ints from stdin into data[], counting n.
        li $t0, 0                    # -.  n = 0
        sw $t0, -16($fp)             # -'
read_loop:
        lw $t0, -16($fp)             # -.  while (n < 256)
        li $t1, 256                  #  |
        bge $t0, $t1, after_read     # -'
        li $v0, 5                    # -.  value = read_int(); stop at EOF
        syscall                      #  |
        bnez $a3, after_read         # -'  EOF
        lw $t0, -16($fp)             # -.  data[n] = value
        sll $t1, $t0, 2              #  |
        la $t2, data                 #  |
        add $t2, $t2, $t1            #  |  &data[n]
        sw $v0, ($t2)                # -'
        addi $t0, $t0, 1             # -.  n++
        sw $t0, -16($fp)             # -'
        j read_loop

after_read:
        # ---- linear search ----
        lw $a0, -12($fp)             # -.  print_result("linear: ",
        lw $a1, -16($fp)             #  |               linear_search(target));
        jal linear_search            #  |  $v0 = index or -1
        move $a1, $v0                #  |  index
        la $a0, linMsg               #  |  prefix
        jal print_result             # -'

        # ---- binary search ----
        lw $a0, -12($fp)             # -.  print_result("binary: ",
        lw $a1, -16($fp)             #  |               binary_search(target));
        jal binary_search            #  |  $v0 = index or -1
        move $a1, $v0                #  |  index
        la $a0, binMsg               #  |  prefix
        jal print_result             # -'

        li $v0, 0                    # -.  return 0;  (__start passes it
                                     #  |  through syscall 17)
        lw $ra, -4($fp)              #  |
        lw $fp, -8($fp)              #  |
        addiu $sp, $sp, 16           #  |
        jr $ra                       # -'

usage:
        li $v0, 4                    # -.  print_string("usage: ...");
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;
        li $v0, 17                   #  |  exit2(1)
        syscall                      # -'


# static int linear_search(int target)
#   (n arrives in $a1: the asm's data[] holds n ints read from stdin, where
#   the C's holds DATA_LEN)
#
#  SYMBOL TABLE (routine: linear_search)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  target      | -8($fp)     | $a0, $t5   | int       |   4   | search key (arrives in $a0)
#  n           | -12($fp)    | $a1, $t1   | int       |   4   | DATA_LEN here (arrives in $a1)
#  i           | -16($fp)    | $t0 (copy) | int       |   4   | index; the return when found
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  linear_search makes no `jal`, so it keeps its return address in $ra
#  and saves only $fp.
linear_search:
        addiu $sp, $sp, -16
        sw $fp, 12($sp)              # -> -4($fp)
        addiu $fp, $sp, 16
        sw $a0, -8($fp)              # target (arrives in $a0)
        sw $a1, -12($fp)             # n (arrives in $a1)

        li $t0, 0                    # -.  i = 0
        sw $t0, -16($fp)             # -'
ls_loop:
        lw $t0, -16($fp)             # -.  for (i = 0; i < DATA_LEN; i++)
        lw $t1, -12($fp)             #  |  DATA_LEN is n
        bge $t0, $t1, ls_no          # -'  (leave the loop when i >= n)
        la $t1, data                 # -.  if (data[i] == target) return i;
        sll $t2, $t0, 2              #  |
        add $t3, $t1, $t2            #  |  &data[i]
        lw $t4, ($t3)                #  |  data[i]
        lw $t5, -8($fp)              #  |  target
        beq $t4, $t5, ls_yes         # -'
        lw $t0, -16($fp)             # -.  i++
        addi $t0, $t0, 1             #  |
        sw $t0, -16($fp)             # -'
        j ls_loop
ls_yes:
        lw $v0, -16($fp)             # -.  return i;
        lw $fp, -4($fp)              #  |
        addiu $sp, $sp, 16           #  |
        jr $ra                       # -'
ls_no:
        li $v0, -1                   # -.  return -1;
        lw $fp, -4($fp)              #  |
        addiu $sp, $sp, 16           #  |
        jr $ra                       # -'


# static int binary_search(int target)
#   (n arrives in $a1, as for linear_search)
#
#  SYMBOL TABLE (routine: binary_search)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  target      | -8($fp)     | $a0, $t6   | int       |   4   | search key (arrives in $a0)
#  n           | -12($fp)    | $a1, $t1   | int       |   4   | DATA_LEN here (arrives in $a1)
#  lo          | -16($fp)    | $t1 (copy) | int       |   4   | low end of the window
#  hi          | -20($fp)    | $t2 (copy) | int       |   4   | high end of the window
#  mid         | -24($fp)    | $t3 (copy) | int       |   4   | (lo + hi) / 2; the return when found
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  binary_search makes no `jal`, so it keeps its return address in $ra
#  and saves only $fp.
binary_search:
        addiu $sp, $sp, -24
        sw $fp, 20($sp)              # -> -4($fp)
        addiu $fp, $sp, 24
        sw $a0, -8($fp)              # target (arrives in $a0)
        sw $a1, -12($fp)             # n (arrives in $a1)

        li $t0, 0                    # -.  int lo = 0, hi = DATA_LEN - 1;
        sw $t0, -16($fp)             #  |  lo = 0
        lw $t1, -12($fp)             #  |
        addi $t0, $t1, -1            #  |  hi = n - 1
        sw $t0, -20($fp)             # -'
bs_loop:
        lw $t1, -16($fp)             # -.  while (lo <= hi)
        lw $t2, -20($fp)             #  |
        bgt $t1, $t2, bs_no          # -'  (leave the loop when lo > hi)
        lw $t1, -16($fp)             # -.  mid = (lo + hi) / 2;
        lw $t2, -20($fp)             #  |
        add $t3, $t1, $t2            #  |
        srl $t3, $t3, 1              #  |  / 2 (lo + hi is never negative)
        sw $t3, -24($fp)             # -'
        la $t0, data                 # -.  if (data[mid] == target) return mid;
        lw $t3, -24($fp)             #  |
        sll $t4, $t3, 2              #  |
        add $t4, $t0, $t4            #  |  &data[mid]
        lw $t5, ($t4)                #  |  data[mid]
        lw $t6, -8($fp)              #  |  target
        beq $t5, $t6, bs_yes         # -'
        bgt $t5, $t6, bs_high        # if (data[mid] < target), else hi
        lw $t3, -24($fp)             # -.  lo = mid + 1;
        addi $t1, $t3, 1             #  |
        sw $t1, -16($fp)             # -'
        j bs_loop
bs_high:
        lw $t3, -24($fp)             # -.  hi = mid - 1;
        addi $t2, $t3, -1            #  |
        sw $t2, -20($fp)             # -'
        j bs_loop
bs_yes:
        lw $v0, -24($fp)             # -.  return mid;
        lw $fp, -4($fp)              #  |
        addiu $sp, $sp, 24           #  |
        jr $ra                       # -'
bs_no:
        li $v0, -1                   # -.  return -1;
        lw $fp, -4($fp)              #  |
        addiu $sp, $sp, 24           #  |
        jr $ra                       # -'


# static void print_result(const char* prefix, int index)
#
#  SYMBOL TABLE (routine: print_result)
#
#  C variable  | memory addr | register   | C type       | bytes | role / notes
#  ------------+-------------+------------+--------------+-------+---------------------------
#  prefix      | -8($fp)     | $a0        | const char * |   4   | "linear: " or "binary: " (arrives in $a0)
#  index       | -12($fp)    | $a1, $t0   | int          |   4   | a search's result, -1 if absent (arrives in $a1)
#  (saved $fp) | -4($fp)     | —          | frame ptr    |   4   | caller's frame pointer
#
#  print_result makes no `jal` (only syscalls), so it keeps its return
#  address in $ra and saves only $fp.
print_result:
        addiu $sp, $sp, -12
        sw $fp, 8($sp)               # -> -4($fp)
        addiu $fp, $sp, 12
        sw $a0, -8($fp)              # prefix (arrives in $a0)
        sw $a1, -12($fp)             # index (arrives in $a1)

        lw $a0, -8($fp)              # -.  print_string(prefix);
        li $v0, 4                    #  |
        syscall                      # -'
        lw $t0, -12($fp)             # -.  if (index < 0)
        bltz $t0, pr_nf              # -'
        lw $a0, -12($fp)             # -.  else print_int(index);
        li $v0, 1                    #  |
        syscall                      # -'
        j pr_nl
pr_nf:
        la $a0, nfMsg                # -.  print_string("not found");
        li $v0, 4                    #  |
        syscall                      # -'
pr_nl:
        li $v0, 11                   # -.  print_char('\n');
        li $a0, '\n'                 #  |
        syscall                      # -'
        lw $fp, -4($fp)              # -.  return;  (restore caller's $fp,
        addiu $sp, $sp, 12           #  |  pop the frame, jump back to main)
        jr $ra                       # -'


# ---------- atoi subroutine (shared leaf helper, register-based) ----
atoi:
        li $v0, 0
        li $t1, 1
        lb $t0, ($a0)
        bne $t0, '-', atoi_loop
        li $t1, -1
        addi $a0, $a0, 1
atoi_loop:
        lb $t0, ($a0)
        blt $t0, '0', atoi_done
        bgt $t0, '9', atoi_done
        addi $t0, $t0, -48
        li $t2, 10
        mult $v0, $t2
        mflo $v0
        add $v0, $v0, $t0
        addi $a0, $a0, 1
        j atoi_loop
atoi_done:
        mult $v0, $t1
        mflo $v0
        jr $ra
