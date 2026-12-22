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


# C source — see queens.c


# Invocations:
#   spimulator -f queens.asm           # 8-queens (92 solutions, default)
#   spimulator -f queens.asm 6         # 6-queens (4 solutions)
#   spimulator -f queens.asm 12        # 12-queens (14200; max)


#PURPOSE:  N-Queens with N from argv.  Default 8 (92 solutions).
#          Capped at 12 (14200 solutions).  The lesson is backtracking
#          with a per-call stack frame in solve().
#
#          STACK-VISIBLE STYLE: solve() recurses, so its C locals —
#          the parameter `row` and the loop counter `col` — live in
#          THIS call's own frame at fixed -N($fp) offsets, next to the
#          saved $ra and $fp.  Each recursive call gets an independent
#          frame, so `col` is never clobbered by a deeper call.  The
#          leaf helpers safe() and print_solution() make no `jal`, so
#          they save $fp (not $ra) and home their loop index `i`.  The
#          board state `columns[]` and the bound `N_global` are C
#          GLOBALS, so they stay in .data, not on any frame.
#
#          ONE PROCEDURE PER C FUNCTION: safe, print_solution and solve are
#          procedures of the same names, each with its SYMBOL TABLE above
#          its label; the C's my_main is main.  A bracket in the comment
#          column (-. | -') joins the instructions of one C statement, its
#          C on the first line.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
# ------------------------------------------------------------------
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr      | register | C type  | bytes | role / notes
#  ------------+------------------+----------+---------+-------+---------------------------
#  columns[]   | columns (.data)  | —        | int[12] |  48   | columns[r] = chosen column for row r
#  N_global    | N_global (.data) | —        | int     |   4   | board size / recursion depth (default 8)
#  usageMsg    | usageMsg (.data) | —        | char[]  |  36   | "usage: queens [N]   (1 <= N <= 12)\n"
#  argsMsg     | argsMsg (.data)  | —        | char[]  |  19   | "usage: queens [N]\n" (too many arguments)
#
# ------------------------------------------------------------------
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr      | register   | C type    | bytes | role / notes
#  ------------+------------------+------------+-----------+-------+---------------------------
#  argc        | —                | $a0        | int       |   4   | entry only; 2 -> parse N, > 2 -> usage, else default 8
#  argv        | —                | $a1        | char **   |   4   | entry only; argv[1] fetched for atoi
#  (saved $ra) | -4($fp)          | —          | code addr |   4   | jal atoi / jal solve
#  (saved $fp) | -8($fp)          | —          | frame ptr |   4   | caller's frame pointer
#
# ------------------------------------------------------------------
#  SNAPSHOT (input: queens 4; solve has placed row 0 (col 1) and row 1
#            (col 3) and is in solve(2) scanning columns.  Three frames
#            are live; $fp = innermost.  columns[] is the shared global.)
#
#      stack, higher addresses at top       .data (global board state)
#     +---------------------------+        +-----------------------------+
#     | solve(0): row=0 col=1 ... |        | columns: [1, 3, ?, ?]       |
#     +---------------------------+        | N_global: 4                 |
#     | solve(1): row=1 col=3 ... |        +-----------------------------+
#     +---------------------------+  solve(2):  <-- $fp here
#     | -4  saved $ra (-> solve 1)|
#     | -8  saved $fp (-> solve 1)|
#     | -12 row = 2               |
#     | -16 col = 0,1,2,...       |   (safe(2,col) fails for a while;
#     +---------------------------+    this branch dead-ends and backtracks)
#           $sp = $fp - 16
#
#   The full N=4 search finds two solutions: "1 3 0 2" and "2 0 3 1".
#
#  NO #CANONICAL block: each solution line ends with a trailing space
#  (a space is printed after every column, including the last), which a
#  comment-based expected-output anchor cannot carry robustly.
#  Correctness is gated by before/after output equivalence instead —
#  `queens 4` -> "1 3 0 2" / "2 0 3 1"; `queens 6` -> 4 lines; default
#  (8) -> 92 lines.

        .data
columns:    .word 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
N_global:   .word 8
usageMsg:   .asciiz "usage: queens [N]   (1 <= N <= 12)\n"
argsMsg:    .asciiz "usage: queens [N]\n"

        .text
        .globl main
# int my_main(int argc, char** argv)
main:
        # ---- prologue: build main's 8-byte stack frame -------------
        addiu $sp, $sp, -8
        sw $ra, 4($sp)               # save $ra          -> -4($fp)
        sw $fp, 0($sp)               # save caller's $fp -> -8($fp)
        addiu $fp, $sp, 8

        # argc dispatch   (argc arrives in $a0); N_global = DEFAULT_N is
        # the .data initial value
        li $t0, 2                    # -.  if (argc == 2)
        beq $a0, $t0, parse_n        # -'
        bgt $a0, $t0, too_many       # else if (argc > 2)
        j run                        # (otherwise N_global stays 8)

parse_n:
        # N = atoi(argv[1]);   (argv arrives in $a1)
        lw $a0, 4($a1)               # -.  N_global = parse_int(argv[1]);
        jal atoi                     #  |  argv[1] in $a0
        blez $v0, usage              #  |  if (N_global < 1 ||
        li $t0, 12                   #  |      N_global > MAX_N) usage
        bgt $v0, $t0, usage          #  |
        la $t0, N_global             #  |
        sw $v0, ($t0)                # -'  store into the global

run:
        # solve(0);
        li $a0, 0                    # -.  solve(0);
        jal solve                    # -'

        # ---- epilogue ----------------------------------------------
        li $v0, 0                    # -.  return 0;
        lw $ra, -4($fp)              #  |  restore $ra
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr $ra                       # -'

usage:
        li $v0, 4                    # -.  print_string("usage: ...");
        la $a0, usageMsg             #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;  (exit(1))
        li $v0, 17                   #  |
        syscall                      # -'

too_many:
        li $v0, 4                    # -.  print_string("usage: queens [N]\n");
        la $a0, argsMsg              #  |
        syscall                      # -'
        li $a0, 1                    # -.  return 1;  (exit(1))
        li $v0, 17                   #  |
        syscall                      # -'


# static void solve(int row)
#
#  SYMBOL TABLE (routine: solve)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  row         | -12($fp)    | $a0 (copy) | int       |   4   | which row we are placing a queen on
#  col         | -16($fp)    | $t0 (copy) | int       |   4   | column loop 0..N-1 for this row
#  (saved $ra) | -4($fp)     | —          | code addr |   4   | jal safe / jal solve / jal print_solution
#  (saved $fp) | -8($fp)     | —          | frame ptr |   4   | caller solve (or main) frame's $fp
#
# Recursive backtracking; one frame PER call.  Each call owns a 16-byte
# frame holding $ra, $fp, row, and the column loop counter col.
solve:
        addiu $sp, $sp, -16
        sw $ra, 12($sp)              # save $ra  -> -4($fp)
        sw $fp, 8($sp)               # save $fp  -> -8($fp)
        addiu $fp, $sp, 16
        sw $a0, -12($fp)             # row

        # if (row == N_global) { print_solution(); return; }
        la $t0, N_global             # -.  if (row == N_global)
        lw $t0, ($t0)                #  |
        lw $t1, -12($fp)             #  |  row
        bne $t1, $t0, solve_recurse  # -'
        jal print_solution           # print_solution();
        lw $ra, -4($fp)              # -.  return;
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr $ra                       # -'

solve_recurse:
        # col = 0;
        li $t0, 0                    # -.  col = 0
        sw $t0, -16($fp)             # -'

solve_col_loop:
        lw $t0, -16($fp)             # -.  for (...; col < N_global; ...)
        la $t1, N_global             #  |
        lw $t1, ($t1)                #  |
        bge $t0, $t1, solve_done     # -'  (leave the loop when col >= N)

        # if (safe(row, col)) { ... }
        lw $a0, -12($fp)             # -.  if (safe(row, col))
        lw $a1, -16($fp)             #  |  col
        jal safe                     #  |
        beqz $v0, solve_skip         # -'

        # columns[row] = col;
        lw $t0, -12($fp)             # -.  columns[row] = col;
        sll $t0, $t0, 2              #  |  row * 4
        la $t1, columns              #  |
        add $t1, $t1, $t0            #  |  &columns[row]
        lw $t2, -16($fp)             #  |  col
        sw $t2, ($t1)                # -'

        # solve(row + 1);
        lw $a0, -12($fp)             # -.  solve(row + 1);
        addi $a0, $a0, 1             #  |  row + 1
        jal solve                    # -'

solve_skip:
        # col++;
        lw $t0, -16($fp)             # -.  col++
        addi $t0, $t0, 1             #  |
        sw $t0, -16($fp)             # -'  store the new col back
        j solve_col_loop

solve_done:
        lw $ra, -4($fp)              # -.  return;  (end of the loop)
        lw $fp, -8($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr $ra                       # -'


# static int safe(int row, int col)
#
#  SYMBOL TABLE (routine: safe)
#
#  C variable    | memory addr | register   | C type    | bytes | role / notes
#  --------------+-------------+------------+-----------+-------+---------------------------
#  row           | —           | $a0        | int       |   4   | row being tested; read-only
#  col           | —           | $a1        | int       |   4   | candidate column; read-only
#  i             | -8($fp)     | $t0 (copy) | int       |   4   | scans earlier rows 0..row-1
#  c             | —           | $t3        | int       |   4   | transient columns[i]
#  column_offset | —           | $t4        | int       |   4   | c - col, then col - c
#  row_distance  | —           | $t5        | int       |   4   | row - i
#  (saved $fp)   | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
# Leaf (no jal): can a queen sit at (row, col) given the queens
# already placed on rows 0..row-1?  row/col stay in $a0/$a1 (read-only,
# never clobbered in a leaf); the scan index i lives on the stack.
safe:
        addiu $sp, $sp, -8
        sw $fp, 4($sp)               # save caller's $fp -> -4($fp)
        addiu $fp, $sp, 8

        li $t0, 0                    # -.  i = 0
        sw $t0, -8($fp)              # -'

safe_loop:
        lw $t0, -8($fp)              # -.  for (...; i < row; ...)
        bge $t0, $a0, safe_yes       # -'  (leave the loop when i >= row)

        # c = columns[i];
        sll $t1, $t0, 2              # -.  c = columns[i];
        la $t2, columns              #  |  ($t1 = i * 4)
        add $t2, $t2, $t1            #  |  &columns[i]
        lw $t3, ($t2)                # -'

        # same column?        if (c == col) return 0;
        beq $t3, $a1, safe_no        # if (c == col) return 0;
        # same '\' diagonal?  if (column_offset == row_distance) return 0;
        sub $t4, $t3, $a1            # column_offset = c - col;
        sub $t5, $a0, $t0            # row_distance = row - i;
        beq $t4, $t5, safe_no        # if (column_offset == row_distance)
        # same '/' diagonal?  if (column_offset == row_distance) return 0;
        sub $t4, $a1, $t3            # column_offset = col - c;
        beq $t4, $t5, safe_no        # if (column_offset == row_distance)

        # i++;
        lw $t0, -8($fp)              # -.  i++
        addi $t0, $t0, 1             #  |
        sw $t0, -8($fp)              # -'
        j safe_loop

safe_yes:
        li $v0, 1                    # -.  return 1;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr $ra                       # -'

safe_no:
        li $v0, 0                    # -.  return 0;
        lw $fp, -4($fp)              #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr $ra                       # -'


# static void print_solution(void)
#
#  SYMBOL TABLE (routine: print_solution)
#
#  C variable  | memory addr | register   | C type    | bytes | role / notes
#  ------------+-------------+------------+-----------+-------+---------------------------
#  i           | -8($fp)     | $t0 (copy) | int       |   4   | prints columns[0..N-1]
#  (saved $fp) | -4($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
# Leaf (syscalls only, no jal): print columns[0..N-1] separated
# by spaces, then a newline.  The index i lives on the stack (reloaded
# each pass) so no register has to survive the print syscalls.
print_solution:
        addiu $sp, $sp, -8
        sw $fp, 4($sp)               # save caller's $fp -> -4($fp)
        addiu $fp, $sp, 8

        li $t0, 0                    # -.  i = 0
        sw $t0, -8($fp)              # -'

ps_loop:
        lw $t0, -8($fp)              # -.  for (...; i < N_global; ...)
        la $t1, N_global             #  |
        lw $t1, ($t1)                #  |
        bge $t0, $t1, ps_done        # -'  (leave the loop when i >= N)

        # print_int(columns[i]);
        lw $t0, -8($fp)              # -.  print_int(columns[i]);
        sll $t0, $t0, 2              #  |  i * 4
        la $t1, columns              #  |
        add $t1, $t1, $t0            #  |  &columns[i]
        lw $a0, ($t1)                #  |  columns[i]
        li $v0, 1                    #  |
        syscall                      # -'

        # print_char(' ');
        li $a0, ' '                  # -.  print_char(' ');
        li $v0, 11                   #  |
        syscall                      # -'

        # i++;
        lw $t0, -8($fp)              # -.  i++
        addi $t0, $t0, 1             #  |
        sw $t0, -8($fp)              # -'
        j ps_loop

ps_done:
        li $a0, '\n'                 # -.  print_char('\n');
        li $v0, 11                   #  |
        syscall                      # -'
        lw $fp, -4($fp)              # -.  return;
        addiu $sp, $sp, 8            #  |  pop the frame
        jr $ra                       # -'


# ---------- atoi subroutine -----------------------------------------
# Shared leaf helper (string -> signed int), kept register-based.
#
#  SYMBOL TABLE (routine: atoi — leaf helper, register-based)
#
#  C variable | memory addr | register | C type | bytes | role / notes
#  -----------+-------------+----------+--------+-------+------------------------------
#  (arg) str  | —           | $a0      | char * |   4   | address of the string, walked
#  value      | —           | $v0      | int    |   4   | accumulator; becomes the return
#  sign       | —           | $t1      | int    |   4   | +1 or -1
#  digit      | —           | $t0      | int    |   4   | one byte decoded to 0..9
#  ten        | —           | $t2      | int    |   4   | constant multiplier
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
