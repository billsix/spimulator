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


# C source — see helloworld.c
# In SPIM there is no separate _start — the simulator calls `main`
# directly, so we use `main` as the entry point.  $v0 at return time
# is taken as main's exit status, which stands in for os_exit's arg.


#PURPOSE:  Print "hello world" to standard output and exit zero.
#
#          STACK-VISIBLE STYLE: this program has NO C local variables
#          — just a fixed string in .data — and makes NO `jal`, so
#          there is no stack frame (a frame with nothing in it would
#          be ceremony).  The string lives in .data; its ADDRESS is
#          what travels in a register ($a0).  Contrast
#          print1through10, whose loop counter does get a stack slot.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#          (syscall 4 = print_string; see
#           https://www.doc.ic.ac.uk/lab/secondyear/spim/node8.html)
#
# ------------------------------------------------------------------
#  SYMBOL TABLE (global)
#
#  C variable      | memory addr        | register   | C type   | bytes | role / notes
#  ----------------+--------------------+------------+----------+-------+---------------------------
#  helloworld      | helloworld (.data) | —          | char[13] |  13   | string literal (12 bytes + NUL); its address goes to print_string in $a0
#
#  SYMBOL TABLE (routine: main)
#
#  C variable | memory addr | register | C type | bytes | role / notes
#  -----------+-------------+----------+--------+-------+---------------------------
#  (none)     | —           | —        | —      |   —   | no C locals, no frame; _start in the C
#
# ------------------------------------------------------------------
#  SNAPSHOT (no args; just before the syscall)
#
#        .data                          scratch
#   +-------------------------+        +-------------------------------+
#   | helloworld:             |        | $a0 = &helloworld (its addr)
#   |   "hello world\n"       | <----- | $v0 = 4 (print_string)
#   +-------------------------+        +-------------------------------+
#
#   Writes the 12 bytes of the string, then exits 0.  There is no
#   frame and no C variable to trace — the text lives in .data.
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  args:
#  stdout:
#  | hello world

        .data
helloworld:
        .asciiz     "hello world\n"

        .text
        .globl main
# doc-region-begin main
# void _start(void)
main:
        li $v0, 4                    # -.  print_string(helloworld);
        la $a0, helloworld           #  |  arg = address of "hello world\n"
        syscall                      # -'  ask the OS to print the string

        li $v0, 0                    # -.  os_exit(0);  (exit status 0)
        jr $ra                       # -'  return to the runtime, which exits
# doc-region-end main
