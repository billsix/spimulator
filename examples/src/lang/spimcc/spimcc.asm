# Copyright (c) 2026 William Emerison Six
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



# C source: spimcc.c, beside this file.  This is that program translated to MIPS by
# hand, function by function.


# Invocations, from this file's directory (the C text comes in on stdin):
#   spimulator -ldata 8000000 -f ../../lib/libstr/libstr.asm -f spimcc.asm \
#       < ../../intro/helloworld/helloworld.c > hello.asm
#   spimulator -f hello.asm
#
#   -ldata gives it room: its arrays need about 2 MB of data, and spimulator's
#   default is 1 MB.


#PURPOSE:  spimcc, the mini C compiler: reads one SpimC program on stdin and writes
#          MIPS assembly on stdout (or an error naming a line, with exit status 1).
#          How it works is the comment at the top of spimcc.c: one pass, no syntax
#          tree, every expression's value left in the compiled program's $t0.
#
#          TWO PROGRAMS' REGISTERS.  Text such as "sw $t0, 0($sp)" in a string is an
#          instruction of the program being compiled.  The compiler's own
#          instructions use $t0 to $t3 for something else: working copies.
#
#          ONE PROCEDURE PER C FUNCTION, in the C's order and under its name; the
#          C's _start is main.  strcmp, strcpy, strlen, strncmp and strncpy come from
#          lib/libstr/libstr.asm.
#
#          STACK-VISIBLE STYLE.  Every parameter and local lives in the slot its
#          SYMBOL TABLE names, from the prologue to the epilogue, so the tables'
#          register column is a dash.  A statement copies what it needs into $t0 to
#          $t3 and stores the result back, and no register keeps a value from one
#          statement to the next.  A call takes its arguments in $a0 to $a3 and
#          returns in $v0.  `return` jumps to NAME_return, the epilogue.
#
#          RECURSION.  A nested expression or statement makes the parser call itself
#          (expression -> logical -> binary -> unary -> postfix -> primary ->
#          expression for a parenthesis).  Each call has a frame of its own, so its
#          locals are not disturbed by the inner one's.
#
#          A bracket in the comment column (-. | -') joins the instructions of one C
#          statement, its C on the first line, or on the comment line above when it
#          is long ("as above").  Labels are NAME_what, NAME the procedure's.
#          Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable          | memory addr                 | register | C type        | bytes   | role / notes
#  --------------------+-----------------------------+----------+---------------+---------+----------------------------
#  source[]            | source (.data)              | —        | char[131072]  | 131072  |
#  source_length       | source_length (.data)       | —        | int32_t       |    4    |
#  position            | position (.data)            | —        | int32_t       |    4    | next unread byte of source
#  line                | line (.data)                | —        | int32_t       |    4    | line of the next unread byte
#  token               | token (.data)               | —        | int32_t       |    4    | TOKEN_*
#  token_text[]        | token_text (.data)          | —        | char[64]      |   64    | a word or a punctuator
#  token_value         | token_value (.data)         | —        | int32_t       |    4    | a number's or a character's value
#  token_start         | token_start (.data)         | —        | int32_t       |    4    | offset of the token in source
#  token_line          | token_line (.data)          | —        | int32_t       |    4    |
#  string_bytes[]      | string_bytes (.data)        | —        | char[131072]  | 131072  | a string literal's bytes, decoded
#  string_length       | string_length (.data)       | —        | int32_t       |    4    |
#  code[]              | code (.data)                | —        | char[1048576] | 1048576 | the .text section, routine by routine
#  code_length         | code_length (.data)         | —        | int32_t       |    4    |
#  data[]              | data (.data)                | —        | char[131072]  | 131072  | the .data section
#  data_length         | data_length (.data)         | —        | int32_t       |    4    |
#  statement[]         | statement (.data)           | —        | char[32768]   | 32768   | the current statement's lines
#  statement_length    | statement_length (.data)    | —        | int32_t       |    4    |
#  line_text[]         | line_text (.data)           | —        | char[256]     |  256    | the instruction being built
#  line_text_length    | line_text_length (.data)    | —        | int32_t       |    4    |
#  note_text[]         | note_text (.data)           | —        | char[128]     |  128    | its note, after the bracket mark
#  note_text_length    | note_text_length (.data)    | —        | int32_t       |    4    |
#  names[]             | names (.data)               | —        | char[16384]   | 16384   |
#  names_length        | names_length (.data)        | —        | int32_t       |    4    |
#  symbol_count        | symbol_count (.data)        | —        | int32_t       |    4    |
#  global_symbol_count | global_symbol_count (.data) | —        | int32_t       |    4    | symbols below this are file scope
#  symbol_name[]       | symbol_name (.data)         | —        | int32_t[512]  |  2048   | offset into names
#  symbol_kind[]       | symbol_kind (.data)         | —        | int32_t[512]  |  2048   | SYMBOL_*
#  symbol_base[]       | symbol_base (.data)         | —        | int32_t[512]  |  2048   | BASE_*
#  symbol_depth[]      | symbol_depth (.data)        | —        | int32_t[512]  |  2048   | pointer depth
#  symbol_count_of[]   | symbol_count_of (.data)     | —        | int32_t[512]  |  2048   | array length, 0 if not an array
#  symbol_value[]      | symbol_value (.data)        | —        | int32_t[512]  |  2048   | frame offset, constant value, or a macro's offset in source
#  place               | place (.data)               | —        | int32_t       |    4    | PLACE_*
#  place_symbol        | place_symbol (.data)        | —        | int32_t       |    4    | for PLACE_LOCAL and PLACE_GLOBAL
#  type_base           | type_base (.data)           | —        | int32_t       |    4    | BASE_*
#  type_depth          | type_depth (.data)          | —        | int32_t       |    4    | pointer depth
#  type_is_array       | type_is_array (.data)       | —        | int32_t       |    4    | an array not yet decayed to a pointer
#  function_name[]     | function_name (.data)       | —        | char[64]      |   64    |
#  function_base       | function_base (.data)       | —        | int32_t       |    4    | what it returns
#  function_depth      | function_depth (.data)      | —        | int32_t       |    4    |
#  frame_size          | frame_size (.data)          | —        | int32_t       |    4    |
#  label_number        | label_number (.data)        | —        | int32_t       |    4    |
#  break_labels[]      | break_labels (.data)        | —        | char[1280]    |  1280   |
#  continue_labels[]   | continue_labels (.data)     | —        | char[1280]    |  1280   |
#  loop_depth          | loop_depth (.data)          | —        | int32_t       |    4    |
#  cells[]             | cells (.data)               | —        | char[626688]  | 626688  |
#  global_rows         | global_rows (.data)         | —        | int32_t       |    4    |
#  routine_rows        | routine_rows (.data)        | —        | int32_t       |    4    |
#  string_count        | string_count (.data)        | —        | int32_t       |    4    |
#  text_started        | text_started (.data)        | —        | int32_t       |    4    |
#  punctuators         | punctuators (.data)         | —        | const char *  |    4    | the punctuators, longest first
#  "..."               | s_* (.data)                 | —        | char[]        |    —    | string literals, each named for its text
#
#  SNAPSHOT (input: intro/helloworld/helloworld.c; string_data has called
#  decimal(13, number) for the size of "hello world\n", 12 characters and a NUL; at
#  decimal_copy after one pass)
#
#          decimal's stack frame                      what comes next
#     +--------------------------------+
#     | -8($fp)   value     =  13      |
#     | -12($fp)  text      =  number  |  ------>  text[0] = '1', in string_data's frame
#     | -28($fp)  digits[]  =  "31"    |  digits, last first
#     | -32($fp)  count     =   1      |  one digit left: '3'
#     | -36($fp)  index     =   1      |  where it goes
#     | -40($fp)  magnitude =   0      |  the division loop is over
#     +--------------------------------+
#
#  The next pass makes count 0, copies digits[0] ('3') to text[1], and the loop ends:
#  text is "13", the bytes column of the string's row in the output below.
#
#CANONICAL (machine-checked by tools/check_asm_canonical.py)
#  flags: -ldata 8000000
#  load: ../../lib/libstr/libstr.asm
#  stdin: intro/helloworld/helloworld.c
#  stdout:
#  | # Compiled by spimcc (examples/src/lang/spimcc) from SpimC.
#  | #
#  | #  SYMBOL TABLE (global)
#  | #
#  | #  C variable | memory addr        | register | C type   | bytes | role / notes
#  | #  -----------+--------------------+----------+----------+-------+---------------------------
#  | #  helloworld | helloworld (.data) | —        | char[13] | 13    | string literal
#  | #
#  |
#  |         .data
#  |         .align 2
#  | helloworld: .asciiz "hello world\n"
#  |
#  |         .text
#  |         .globl main
#  |
#  | #  SYMBOL TABLE (routine: main)
#  | #
#  | #  C variable  | memory addr | register | C type    | bytes | role / notes
#  | #  ------------+-------------+----------+-----------+-------+---------------------------
#  | #  (saved $ra) | -4($fp)     | —        | code addr | 4     | return address
#  | #  (saved $fp) | -8($fp)     | —        | frame ptr | 4     | caller's frame pointer
#  | #
#  | main:
#  |         addiu $sp, $sp, -8           # -.  prologue: build the frame
#  |         sw $ra, 4($sp)               #  |  save $ra -> -4($fp)
#  |         sw $fp, 0($sp)               #  |  save the caller's $fp -> -8($fp)
#  |         addiu $fp, $sp, 8            # -'  $fp = top of our frame
#  |         la $t0, helloworld           # -.  print_string(helloworld);
#  |         move $a0, $t0                #  |  argument 1
#  |         li $v0, 4                    #  |  syscall 4 = print_string
#  |         syscall                      # -'
#  |         li $t0, 0                    # -.  os_exit(0);
#  |         move $a0, $t0                #  |  argument 1
#  |         li $v0, 17                   #  |  syscall 17 = exit2 (status in $a0)
#  |         syscall                      # -'
#  | main_return:
#  |         lw $ra, -4($fp)              # -.  epilogue: pop the frame and return
#  |         move $sp, $fp                #  |
#  |         lw $fp, -8($sp)              #  |
#  |         jr $ra                       # -'

# The C's #defines, and a few that are one of them less one.  TOKEN_END, BASE_VOID
# and PLACE_VALUE are 0, so the code stores them from $zero and tests them with
# beqz and bnez; the comment beside each such line gives the name.
SOURCE_MAX        = 131072
CODE_MAX          = 1048576
DATA_MAX          = 131072
STATEMENT_MAX     = 32768
WORD_MAX          = 64
NAMES_MAX         = 16384
SYMBOLS_MAX       = 512
UNSIZED           = 1000000000    # the length of `[]` until its initializer is read
CELL_MAX          = 96
ROWS_MAX          = 1088
ROUTINE_ROW_FIRST = 1024
LOOPS_MAX         = 32
LABEL_MAX         = 40
COMMENT_COLUMN    = 37
TEXT_MAX          = 96    # a message, a title, a "label (.data)"
TOKEN_END         = 0
TOKEN_WORD        = 1
TOKEN_NUMBER      = 2
TOKEN_CHARACTER   = 3
TOKEN_STRING      = 4
TOKEN_PUNCT       = 5
BASE_VOID         = 0
BASE_CHAR         = 1
BASE_INT8         = 2
BASE_UINT8        = 3
BASE_INT16        = 4
BASE_UINT16       = 5
BASE_INT32        = 6    # also int and long
BASE_UINT32       = 7    # also uint32_t and size_t
SYMBOL_GLOBAL     = 1
SYMBOL_LOCAL      = 2
SYMBOL_FUNCTION   = 3
SYMBOL_CONSTANT   = 4
SYMBOL_MACRO      = 5    # a #define of an expression
PLACE_VALUE       = 0
PLACE_LOCAL       = 1
PLACE_GLOBAL      = 2
PLACE_ADDRESS     = 3
WORD_LAST         = 63    # WORD_MAX - 1
SOURCE_LAST       = 131071    # SOURCE_MAX - 1
SHOWN_MAX         = 88    # CELL_MAX - 8
GLOBAL_ROW_LAST   = 1023    # ROUTINE_ROW_FIRST - 1

        .data
        .align 2
source:             .space 131072
        .align 2
source_length:      .space 4
        .align 2
position:           .space 4
        .align 2
line:               .space 4
        .align 2
token:              .space 4
        .align 2
token_text:         .space 64
        .align 2
token_value:        .space 4
        .align 2
token_start:        .space 4
        .align 2
token_line:         .space 4
        .align 2
string_bytes:       .space 131072
        .align 2
string_length:      .space 4
        .align 2
code:               .space 1048576
        .align 2
code_length:        .space 4
        .align 2
data:               .space 131072
        .align 2
data_length:        .space 4
        .align 2
statement:          .space 32768
        .align 2
statement_length:   .space 4
        .align 2
line_text:          .space 256
        .align 2
line_text_length:   .space 4
        .align 2
note_text:          .space 128
        .align 2
note_text_length:   .space 4
        .align 2
names:              .space 16384
        .align 2
names_length:       .space 4
        .align 2
symbol_count:       .space 4
        .align 2
global_symbol_count: .space 4
        .align 2
symbol_name:        .space 2048
        .align 2
symbol_kind:        .space 2048
        .align 2
symbol_base:        .space 2048
        .align 2
symbol_depth:       .space 2048
        .align 2
symbol_count_of:    .space 2048
        .align 2
symbol_value:       .space 2048
        .align 2
place:              .space 4
        .align 2
place_symbol:       .space 4
        .align 2
type_base:          .space 4
        .align 2
type_depth:         .space 4
        .align 2
type_is_array:      .space 4
        .align 2
function_name:      .space 64
        .align 2
function_base:      .space 4
        .align 2
function_depth:     .space 4
        .align 2
frame_size:         .space 4
        .align 2
label_number:       .space 4
        .align 2
break_labels:       .space 1280
        .align 2
continue_labels:    .space 1280
        .align 2
loop_depth:         .space 4
        .align 2
cells:              .space 626688
        .align 2
global_rows:        .space 4
        .align 2
routine_rows:       .space 4
        .align 2
string_count:       .space 4
        .align 2
text_started:       .space 4
        .align 2
punctuators:        .word s_punctuators

# The string literals.  One with a backslash or a character past ASCII is
# written as bytes.
s_spimcc_line:                  .asciiz "spimcc: line "
s_colon:                        .asciiz ": "
s_newline:                      .asciiz "\n"
s_output_too_large:             .asciiz "output too large"
s_a_define_must_fit_on_one:     .asciiz "a #define must fit on one line"
s_define:                       .asciiz "define"
s_bad_character_literal:        .asciiz "bad character literal"
s_unexpected_character:         .asciiz "unexpected character"
s_expected:                     .asciiz "expected "
s_too_many_names:               .asciiz "too many names"
s_void:                         .asciiz "void"
s_char:                         .asciiz "char"
s_int8_t:                       .asciiz "int8_t"
s_uint8_t:                      .asciiz "uint8_t"
s_int16_t:                      .asciiz "int16_t"
s_uint16_t:                     .asciiz "uint16_t"
s_int32_t:                      .asciiz "int32_t"
s_uint32_t:                     .asciiz "uint32_t"
s_blank:                        .asciiz " "
s_star:                         .asciiz "*"
s_open_bracket:                 .asciiz "["
s_close_bracket:                .asciiz "]"
s_too_many_names_for_the:       .asciiz "too many names for the SYMBOL TABLE"
s_dash:                         .byte -30, -128, -108, 0    # '—'
s_C_variable:                   .asciiz "C variable"
s_memory_addr:                  .asciiz "memory addr"
s_register:                     .asciiz "register"
s_C_type:                       .asciiz "C type"
s_bytes:                        .asciiz "bytes"
s_role_notes:                   .asciiz "role / notes"
s_hash:                         .asciiz "#  "
s_newline_hash_newline_hash:    .asciiz "\n#\n#  "
s_blank_bar:                    .asciiz " | "
s_newline_hash:                 .asciiz "\n#  "
s_minus:                        .asciiz "-"
s_minus_plus_minus:             .asciiz "-+-"
s_hash_newline:                 .asciiz "#\n"
s_I:                            .asciiz "I"
s_tab:                          .asciiz "\t"
s_L:                            .asciiz "L"
s_colon_newline:                .asciiz ":\n"
s_blank_2:                      .asciiz "        "
s_hash_2:                       .asciiz "# "
s_hash_blank_minus_dot:         .asciiz "# -.  "
s_hash_blank_minus_tick:        .asciiz "# -'"
s_blank_3:                      .asciiz "  "
s_hash_blank_blank_bar:         .asciiz "#  |"
s_underscore:                   .asciiz "_"
s_addiu_sp_sp_4:                .asciiz "addiu $sp, $sp, -4"
s_sw_t0_0_sp:                   .asciiz "sw $t0, 0($sp)"
s_push:                         .asciiz "push"
s_lw_t1_0_sp:                   .asciiz "lw $t1, 0($sp)"
s_addiu_sp_sp_4_2:              .asciiz "addiu $sp, $sp, 4"
s_pop:                          .asciiz "pop"
s_lw:                           .asciiz "lw "
s_lb:                           .asciiz "lb "
s_lbu:                          .asciiz "lbu "
s_lh:                           .asciiz "lh "
s_lhu:                          .asciiz "lhu "
s_addiu_t0_fp:                  .asciiz "addiu $t0, $fp, "
s_and:                          .asciiz "&"
s_t0:                           .asciiz "$t0, "
s_fp:                           .asciiz "($fp)"
s_la_t0:                        .asciiz "la $t0, "
s_t0_0_t0:                      .asciiz "$t0, 0($t0)"
s_sw:                           .asciiz "sw "
s_sb:                           .asciiz "sb "
s_sh:                           .asciiz "sh "
s_t0_0_t1:                      .asciiz "$t0, 0($t1)"
s_colon_2:                      .asciiz ":"
s_asciiz:                       .asciiz " .asciiz \""
s_byte:                         .asciiz " .byte "
s_comma:                        .asciiz ", "
s_n:                            .byte 92, 110, 0    # '\\n'
s_t:                            .byte 92, 116, 0    # '\\t'
s_backslash:                    .byte 92, 0    # '\\'
s_quote_newline:                .asciiz "\"\n"
s_0:                            .asciiz "0\n"
s_char_2:                       .asciiz "char["
s_data:                         .asciiz " (.data)"
s_string_literal:               .asciiz "string literal"
s_string:                       .asciiz "string"
s_empty:                        .asciiz ""
s_size_t:                       .asciiz "size_t"
s_int:                          .asciiz "int"
s_unsigned:                     .asciiz "unsigned"
s_long:                         .asciiz "long"
s_const:                        .asciiz "const"
s_signed:                       .asciiz "signed"
s_brk:                          .asciiz "brk"
s_end:                          .asciiz "_end"
s_move_t1_a0:                   .asciiz "move $t1, $a0"
s_the_end_asked_for:            .asciiz "the end asked for"
s_li_a0_0:                      .asciiz "li $a0, 0"
s_li_v0_9:                      .asciiz "li $v0, 9"
s_syscall_9_sbrk_adding_0:      .asciiz "syscall 9 = sbrk; adding 0 gives the present end"
s_syscall:                      .asciiz "syscall"
s_move_t0_v0:                   .asciiz "move $t0, $v0"
s_beqz_t1:                      .asciiz "beqz $t1, "
s_subu_a0_t1_t0:                .asciiz "subu $a0, $t1, $t0"
s_the_bytes_to_add:             .asciiz "the bytes to add"
s_move_t0_t1:                   .asciiz "move $t0, $t1"
s_close:                        .asciiz ")"
s_comma_2:                      .asciiz ","
s_more_than_four_arguments:     .asciiz "more than four arguments"
s_move_a:                       .asciiz "move $a"
s_t0_2:                         .asciiz ", $t0"
s_argument:                     .asciiz "argument "
s_lw_a:                         .asciiz "lw $a"
s_0_sp:                         .asciiz ", 0($sp)"
s_print_string:                 .asciiz "print_string"
s_li_v0_4:                      .asciiz "li $v0, 4"
s_syscall_4_print_string:       .asciiz "syscall 4 = print_string"
s_print_int:                    .asciiz "print_int"
s_li_v0_1:                      .asciiz "li $v0, 1"
s_syscall_1_print_int:          .asciiz "syscall 1 = print_int"
s_print_char:                   .asciiz "print_char"
s_li_v0_11:                     .asciiz "li $v0, 11"
s_syscall_11_print_char:        .asciiz "syscall 11 = print_char"
s_read_char:                    .asciiz "read_char"
s_li_v0_12:                     .asciiz "li $v0, 12"
s_syscall_12_read_char_1_at:    .asciiz "syscall 12 = read_char (-1 at EOF)"
s_os_exit:                      .asciiz "os_exit"
s_li_v0_17:                     .asciiz "li $v0, 17"
s_syscall_17_exit2_status_in:   .asciiz "syscall 17 = exit2 (status in $a0)"
s_os_read:                      .asciiz "os_read"
s_li_v0_14:                     .asciiz "li $v0, 14"
s_os_write:                     .asciiz "os_write"
s_li_v0_15:                     .asciiz "li $v0, 15"
s_os_open:                      .asciiz "os_open"
s_li_v0_13:                     .asciiz "li $v0, 13"
s_os_close:                     .asciiz "os_close"
s_li_v0_16:                     .asciiz "li $v0, 16"
s_os_brk:                       .asciiz "os_brk"
s_read_int_from_stdin:          .asciiz "read_int_from_stdin"
s_li_v0_5:                      .asciiz "li $v0, 5"
s_syscall_5_read_int:           .asciiz "syscall 5 = read_int"
s_sw_v0_0_a0:                   .asciiz "sw $v0, 0($a0)"
s_the_number_through_the:       .asciiz "the number, through the pointer"
s_move_t0_a3:                   .asciiz "move $t0, $a3"
s_0_or_not_0_at_EOF:            .asciiz "0, or not 0 at EOF"
s_jal:                          .asciiz "jal "
s_a_define_must_be_one:         .asciiz "a #define must be one expression"
s_open:                         .asciiz "("
s_CHAR_MIN:                     .asciiz "CHAR_MIN"
s_128:                          .asciiz "-128"
s_CHAR_MAX:                     .asciiz "CHAR_MAX"
s_127:                          .asciiz "127"
s_INT_MIN:                      .asciiz "INT_MIN"
s_INT32_MIN:                    .asciiz "INT32_MIN"
s_2147483648:                   .asciiz "-2147483648"
s_INT_MAX:                      .asciiz "INT_MAX"
s_INT32_MAX:                    .asciiz "INT32_MAX"
s_2147483647:                   .asciiz "2147483647"
s_li_t0:                        .asciiz "li $t0, "
s_undeclared_name:              .asciiz "undeclared name "
s_the_function_s_address:       .asciiz "the function's address"
s_expected_an_expression:       .asciiz "expected an expression"
s_sll:                          .asciiz "sll "
s_index:                        .asciiz "index * "
s_t0_3:                         .asciiz "$t0"
s_and_need_a_pointer_or_an:     .asciiz "* and [] need a pointer or an array"
s_t1:                           .asciiz "$t1"
s_addu_t0_t1_t0:                .asciiz "addu $t0, $t1, $t0"
s_address_of_the_element:       .asciiz "address of the element"
s_andi_t0_t0_255:               .asciiz "andi $t0, $t0, 255"
s_keep_the_low_byte:            .asciiz "keep the low byte: "
s_andi_t0_t0_65535:             .asciiz "andi $t0, $t0, 65535"
s_keep_the_low_two_bytes:       .asciiz "keep the low two bytes: "
s_sll_t0_t0:                    .asciiz "sll $t0, $t0, "
s_sra_t0_t0:                    .asciiz "sra $t0, $t0, "
s_keep_the_low_bytes_with:      .asciiz "keep the low bytes, with their sign: "
s_negu_t0_t0:                   .asciiz "negu $t0, $t0"
s_not:                          .asciiz "!"
s_seq_t0_t0_zero:               .asciiz "seq $t0, $t0, $zero"
s_tilde:                        .asciiz "~"
s_not_t0_t0:                    .asciiz "not $t0, $t0"
s_needs_a_variable:             .asciiz "& needs a variable"
s_sizeof:                       .asciiz "sizeof"
s_sizeof_needs_a_declared:      .asciiz "sizeof needs a declared name or a type"
s_sizeof_name_N_needs_a:        .asciiz "sizeof name[N] needs a number for N"
s_plus:                         .asciiz "+"
s_addu:                         .asciiz "addu"
s_subu:                         .asciiz "subu"
s_mul:                          .asciiz "mul"
s_slash:                        .asciiz "/"
s_div:                          .asciiz "div"
s_percent:                      .asciiz "%"
s_rem:                          .asciiz "rem"
s_and_2:                        .asciiz "and"
s_bar:                          .asciiz "|"
s_or:                           .asciiz "or"
s_caret:                        .asciiz "^"
s_xor:                          .asciiz "xor"
s_less_less:                    .asciiz "<<"
s_sllv:                         .asciiz "sllv"
s_greater_greater:              .asciiz ">>"
s_srav:                         .asciiz "srav"
s_equal_equal:                  .asciiz "=="
s_seq:                          .asciiz "seq"
s_not_equal:                    .asciiz "!="
s_sne:                          .asciiz "sne"
s_less:                         .asciiz "<"
s_slt:                          .asciiz "slt"
s_less_equal:                   .asciiz "<="
s_sle:                          .asciiz "sle"
s_greater:                      .asciiz ">"
s_sgt:                          .asciiz "sgt"
s_greater_equal:                .asciiz ">="
s_sge:                          .asciiz "sge"
s_divu:                         .asciiz "divu"
s_remu:                         .asciiz "remu"
s_srlv:                         .asciiz "srlv"
s_sltu:                         .asciiz "sltu"
s_sleu:                         .asciiz "sleu"
s_sgtu:                         .asciiz "sgtu"
s_sgeu:                         .asciiz "sgeu"
s_t0_t1_t0:                     .asciiz " $t0, $t1, $t0"
s_left:                         .asciiz "left "
s_right:                        .asciiz " right"
s_bytes_to_elements:            .asciiz "bytes to elements"
s_bar_bar:                      .asciiz "||"
s_and_and:                      .asciiz "&&"
s_true:                         .asciiz "_true"
s_bnez_t0:                      .asciiz "bnez $t0, "
s_false:                        .asciiz "_false"
s_beqz_t0:                      .asciiz "beqz $t0, "
s_sne_t0_t0_zero:               .asciiz "sne $t0, $t0, $zero"
s_j:                            .asciiz "j "
s_li_t0_1:                      .asciiz "li $t0, 1"
s_li_t0_0:                      .asciiz "li $t0, 0"
s_plus_plus:                    .asciiz "++"
s_minus_minus:                  .asciiz "--"
s_equal:                        .asciiz "="
s_less_less_equal:              .asciiz "<<="
s_greater_greater_equal:        .asciiz ">>="
s_a_statement_must_assign_or:   .asciiz "a statement must assign or call"
s_assignment_needs_a:           .asciiz "assignment needs a variable"
s_addiu_t0_t0:                  .asciiz "addiu $t0, $t0, "
s_if:                           .asciiz "if"
s_else:                         .asciiz "_else"
s_expected_2:                   .asciiz "expected )"
s_else_2:                       .asciiz "else"
s_skip_the_else:                .asciiz "(skip the else)"
s_loops_nested_too_deeply:      .asciiz "loops nested too deeply"
s_while:                        .asciiz "while"
s_top:                          .asciiz "_top"
s_back_to_the_test:             .asciiz "(back to the test)"
s_do:                           .asciiz "do"
s_test:                         .asciiz "_test"
s_semicolon:                    .asciiz ";"
s_for:                          .asciiz "for"
s_step:                         .asciiz "_step"
s_unfinished_for:               .asciiz "unfinished for"
s_move_v0_t0:                   .asciiz "move $v0, $t0"
s_return:                       .asciiz "_return"
s_open_brace:                   .asciiz "{"
s_close_brace:                  .asciiz "}"
s_missing:                      .asciiz "missing }"
s_static:                       .asciiz "static"
s_declarations_go_at_the_top:   .asciiz "declarations go at the top of the function, before any statement"
s_return_2:                     .asciiz "return"
s_break:                        .asciiz "break"
s_continue:                     .asciiz "continue"
s_break_or_continue_outside:    .asciiz "break or continue outside a loop"
s_switch:                       .asciiz "switch"
s_goto:                         .asciiz "goto"
s_struct:                       .asciiz "struct"
s_enum:                         .asciiz "enum"
s_typedef:                      .asciiz "typedef"
s_union:                        .asciiz "union"
s_float:                        .asciiz "float"
s_double:                       .asciiz "double"
s_not_in_SpimC_tasks:           .asciiz "not in SpimC (tasks/reference/spimc-subset.md)"
s_expected_a_name:              .asciiz "expected a name"
s_an_array_length_must_be_a:    .asciiz "an array length must be a number or a #define"
s_arrays_have_one_dimension:    .asciiz "arrays have one dimension in SpimC"
s_4:                            .asciiz "4"
s_start:                        .asciiz "_start"
s_my_main:                      .asciiz "my_main"
s_main:                         .asciiz "main"
s_saved_ra:                     .asciiz "(saved $ra)"
s_4_fp:                         .asciiz "-4($fp)"
s_code_addr:                    .asciiz "code addr"
s_return_address:               .asciiz "return address"
s_saved_fp:                     .asciiz "(saved $fp)"
s_8_fp:                         .asciiz "-8($fp)"
s_frame_ptr:                    .asciiz "frame ptr"
s_caller_s_frame_pointer:       .asciiz "caller's frame pointer"
s_a_parameter_cannot_be_an:     .asciiz "a parameter cannot be an array: write a pointer"
s_parameter:                    .asciiz "parameter"
s_more_than_four_parameters:    .asciiz "more than four parameters"
s_SpimC_has_no_static_local:    .asciiz "SpimC has no static local: declare it at file scope"
s_local:                        .asciiz "local"
s_one_name_per_declaration:     .asciiz "one name per declaration in SpimC"
s_text:                         .asciiz "\n        .text\n"
s_globl_main:                   .asciiz "        .globl main\n"
s_SYMBOL_TABLE_routine:         .asciiz "SYMBOL TABLE (routine: "
s_addiu_sp_sp:                  .asciiz "addiu $sp, $sp, -"
s_sw_ra:                        .asciiz "sw $ra, "
s_sp:                           .asciiz "($sp)"
s_save_ra_4_fp:                 .asciiz "save $ra -> -4($fp)"
s_sw_fp:                        .asciiz "sw $fp, "
s_save_the_caller_s_fp_8_fp:    .asciiz "save the caller's $fp -> -8($fp)"
s_addiu_fp_sp:                  .asciiz "addiu $fp, $sp, "
s_fp_top_of_our_frame:          .asciiz "$fp = top of our frame"
s_sw_a:                         .asciiz "sw $a"
s_prologue_build_the_frame:     .asciiz "prologue: build the frame"
s_lw_ra_4_fp:                   .asciiz "lw $ra, -4($fp)"
s_move_sp_fp:                   .asciiz "move $sp, $fp"
s_lw_fp_8_sp:                   .asciiz "lw $fp, -8($sp)"
s_jr_ra:                        .asciiz "jr $ra"
s_epilogue_pop_the_frame_and:   .asciiz "epilogue: pop the frame and return"
s_align_2:                      .asciiz "        .align 2\n"
s_space:                        .asciiz "        .space "
s_word:                         .asciiz ": .word "
s_half:                         .asciiz " .half "
s_word_2:                       .asciiz " .word "
s_an_initializer_must_be_a:     .asciiz "an initializer must be a constant or an array's name"
s_an_array_written_needs_an:    .asciiz "an array written [] needs an initializer"
s_space_2:                      .asciiz ": .space "
s_file_scope:                   .asciiz "file scope"
s_true_2:                       .asciiz "true"
s_false_2:                      .asciiz "false"
s_NULL:                         .asciiz "NULL"
s_STDIN:                        .asciiz "STDIN"
s_STDOUT:                       .asciiz "STDOUT"
s_STDERR:                       .asciiz "STDERR"
s_OS_O_RDONLY:                  .asciiz "OS_O_RDONLY"
s_OS_O_WRONLY:                  .asciiz "OS_O_WRONLY"
s_OS_O_CREAT:                   .asciiz "OS_O_CREAT"
s_OS_O_TRUNC:                   .asciiz "OS_O_TRUNC"
s_attribute:                    .asciiz "__attribute__"
s_expected_a_declaration:       .asciiz "expected a declaration"
s_source_too_large:             .asciiz "source too large"
s_none:                         .asciiz "(none)"
s_no_file_scope_data:           .asciiz "no file-scope data"
s_SYMBOL_TABLE_global:          .asciiz "SYMBOL TABLE (global)"
s_Compiled_by_spimcc:           .asciiz "# Compiled by spimcc (examples/src/lang/spimcc) from SpimC.\n#\n"
s_data_2:                       .asciiz "\n        .data\n"
s_punctuators:                  .asciiz "<<= >>= && || == != <= >= << >> ++ -- += -= *= /= %= &= |= ^= -> + - * / % = < > ! ~ & | ^ ( ) [ ] { } ; , ? : ."

        .text
        .globl main


# void fail(const char* message)
#
#  Report an error at the current token's line and stop.
#
#  SYMBOL TABLE (routine: fail)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  message     | -8($fp)     | —        | const char * |    4  | parameter: what is wrong
#  number[]    | -24($fp)    | —        | char[16]     |   16  | the line number's digits, last first
#  length      | -28($fp)    | —        | int32_t      |    4  | digits in number
#  value       | -32($fp)    | —        | int32_t      |    4  | what is left of the line number
#  index       | -36($fp)    | —        | int32_t      |    4  | the digit to print next
#  (saved $fp) | -4($fp)     | —        | frame ptr    |    4  | caller's frame pointer
fail:
        addiu $sp, $sp, -36          # -.  prologue: build the frame
        sw   $fp, 32($sp)            #  |  -> -4($fp)
        addiu $fp, $sp, 36           #  |  $fp = top of our frame
        sw   $a0, -8($fp)            # -'  message

        la   $a0, s_spimcc_line      # -.  print_string("spimcc: line ");
        li   $v0, 4                  #  |
        syscall                      # -'
        sw   $zero, -28($fp)         # length = 0;
        lw   $t0, token_line         # -.  value = token_line;
        sw   $t0, -32($fp)           # -'
        lw   $t0, -32($fp)           # -.  if (value == 0)
        bnez $t0, fail_digits        # -'
        lw   $t0, -28($fp)           # -.  number[length] = '0';
        addiu $t1, $fp, -24          #  |
        addu $t1, $t1, $t0           #  |
        li   $t2, '0'                #  |
        sb   $t2, 0($t1)             # -'
        lw   $t0, -28($fp)           # -.  length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -28($fp)           # -'
fail_digits:
        lw   $t0, -32($fp)           # -.  while (value > 0)
        blez $t0, fail_print         # -'
        lw   $t0, -32($fp)           # -.  number[length] = (char)('0' + value
        rem  $t0, $t0, 10            #  |      % 10);
        addiu $t0, $t0, '0'          #  |
        lw   $t1, -28($fp)           #  |
        addiu $t2, $fp, -24          #  |
        addu $t2, $t2, $t1           #  |
        sb   $t0, 0($t2)             # -'
        lw   $t0, -28($fp)           # -.  length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -28($fp)           # -'
        lw   $t0, -32($fp)           # -.  value = value / 10;
        div  $t0, $t0, 10            #  |
        sw   $t0, -32($fp)           # -'
        j    fail_digits             # (back to the loop's top)
fail_print:
        lw   $t0, -28($fp)           # -.  index = length - 1;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -36($fp)           # -'
fail_print_digit:
        lw   $t0, -36($fp)           # -.  while (index >= 0)
        bltz $t0, fail_message       # -'
        lw   $t0, -36($fp)           # -.  print_char(number[index]);
        addiu $t1, $fp, -24          #  |
        addu $t1, $t1, $t0           #  |
        lb   $a0, 0($t1)             #  |
        li   $v0, 11                 #  |
        syscall                      # -'
        lw   $t0, -36($fp)           # -.  index--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -36($fp)           # -'
        j    fail_print_digit        # (back to the loop's top)
fail_message:
        la   $a0, s_colon            # -.  print_string(": ");
        li   $v0, 4                  #  |
        syscall                      # -'
        lw   $a0, -8($fp)            # -.  print_string(message);
        li   $v0, 4                  #  |
        syscall                      # -'
        la   $a0, s_newline          # -.  print_string("\n");
        li   $v0, 4                  #  |
        syscall                      # -'
        li   $a0, 1                  # -.  os_exit(1);
        li   $v0, 17                 #  |
        syscall                      # -'


# void append(char* buffer, int32_t* length, int32_t capacity, const char* text)
#
#  Append text to one of the output buffers.
#
#  SYMBOL TABLE (routine: append)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  buffer      | -12($fp)    | —        | char *       |    4  | parameter: the output buffer
#  length      | -16($fp)    | —        | int32_t *    |    4  | parameter: where its length is
#  capacity    | -20($fp)    | —        | int32_t      |    4  | parameter: its size
#  text        | -24($fp)    | —        | const char * |    4  | parameter: what to add
#  index       | -28($fp)    | —        | int32_t      |    4  | the byte of text to copy next
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
append:
        addiu $sp, $sp, -28          # -.  prologue: build the frame
        sw   $ra, 24($sp)            #  |  -> -4($fp)
        sw   $fp, 20($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 28           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  buffer
        sw   $a1, -16($fp)           #  |  length
        sw   $a2, -20($fp)           #  |  capacity
        sw   $a3, -24($fp)           # -'  text

        sw   $zero, -28($fp)         # index = 0;
append_next:
        lw   $t0, -24($fp)           # -.  while (text[index] != 0)
        lw   $t1, -28($fp)           #  |
        addu $t0, $t0, $t1           #  |
        lb   $t2, 0($t0)             #  |
        beqz $t2, append_end         # -'
        lw   $t0, -16($fp)           # -.  if (*length >= capacity - 1)
        lw   $t0, 0($t0)             #  |  *length
        lw   $t1, -20($fp)           #  |
        addiu $t1, $t1, -1           #  |
        blt  $t0, $t1, append_room   # -'
        la   $a0, s_output_too_large # -.  fail("output too large");
        jal  fail                    # -'
append_room:
        lw   $t0, -24($fp)           # -.  buffer[*length] = text[index];
        lw   $t1, -28($fp)           #  |
        addu $t0, $t0, $t1           #  |
        lb   $t2, 0($t0)             #  |  text[index]
        lw   $t0, -16($fp)           #  |
        lw   $t0, 0($t0)             #  |  *length
        lw   $t1, -12($fp)           #  |
        addu $t1, $t1, $t0           #  |
        sb   $t2, 0($t1)             # -'
        lw   $t0, -16($fp)           # -.  *length = *length + 1;
        lw   $t1, 0($t0)             #  |
        addiu $t1, $t1, 1            #  |
        sw   $t1, 0($t0)             # -'
        lw   $t0, -28($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -28($fp)           # -'
        j    append_next             # (back to the loop's top)
append_end:
        lw   $t0, -16($fp)           # -.  buffer[*length] = 0;
        lw   $t0, 0($t0)             #  |
        lw   $t1, -12($fp)           #  |
        addu $t1, $t1, $t0           #  |
        sb   $zero, 0($t1)           # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 28           #  |  pop the frame
        jr   $ra                     # -'


# void decimal(int32_t value, char* text)
#
#  Write value in decimal into text (at least 16 bytes).
#
#  SYMBOL TABLE (routine: decimal)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  value       | -8($fp)     | —        | int32_t   |    4  | parameter: the number
#  text        | -12($fp)    | —        | char *    |    4  | parameter: where its digits go
#  digits[]    | -28($fp)    | —        | char[16]  |   16  | the digits, last first
#  count       | -32($fp)    | —        | int32_t   |    4  | digits in digits
#  index       | -36($fp)    | —        | int32_t   |    4  | next byte of text
#  magnitude   | -40($fp)    | —        | uint32_t  |    4  | value without its sign
#  (saved $fp) | -4($fp)     | —        | frame ptr |    4  | caller's frame pointer
decimal:
        addiu $sp, $sp, -40          # -.  prologue: build the frame
        sw   $fp, 36($sp)            #  |  -> -4($fp)
        addiu $fp, $sp, 40           #  |  $fp = top of our frame
        sw   $a0, -8($fp)            #  |  value
        sw   $a1, -12($fp)           # -'  text

        sw   $zero, -32($fp)         # count = 0;
        sw   $zero, -36($fp)         # index = 0;
        lw   $t0, -8($fp)            # -.  if (value < 0)
        bgez $t0, decimal_positive   # -'
        lw   $t0, -12($fp)           # -.  text[index] = '-';
        lw   $t1, -36($fp)           #  |
        addu $t0, $t0, $t1           #  |
        li   $t2, '-'                #  |
        sb   $t2, 0($t0)             # -'
        lw   $t0, -36($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -36($fp)           # -'
        # magnitude = (uint32_t)0 - (uint32_t)value;
        lw   $t0, -8($fp)            # -.  (as above)
        subu $t0, $zero, $t0         #  |
        sw   $t0, -40($fp)           # -'
        j    decimal_zero            # (skip the else)
decimal_positive:
        lw   $t0, -8($fp)            # -.  magnitude = (uint32_t)value;
        sw   $t0, -40($fp)           # -'
decimal_zero:
        lw   $t0, -40($fp)           # -.  if (magnitude == 0)
        bnez $t0, decimal_digits     # -'
        lw   $t0, -32($fp)           # -.  digits[count] = '0';
        addiu $t1, $fp, -28          #  |
        addu $t1, $t1, $t0           #  |
        li   $t2, '0'                #  |
        sb   $t2, 0($t1)             # -'
        lw   $t0, -32($fp)           # -.  count++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -32($fp)           # -'
decimal_digits:
        lw   $t0, -40($fp)           # -.  while (magnitude > 0)
        beqz $t0, decimal_copy       # -'  unsigned: not 0 is more than 0
        lw   $t0, -40($fp)           # -.  digits[count] = (char)('0' +
        remu $t0, $t0, 10            #  |      magnitude % 10);
        addiu $t0, $t0, '0'          #  |
        lw   $t1, -32($fp)           #  |
        addiu $t2, $fp, -28          #  |
        addu $t2, $t2, $t1           #  |
        sb   $t0, 0($t2)             # -'
        lw   $t0, -32($fp)           # -.  count++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -32($fp)           # -'
        lw   $t0, -40($fp)           # -.  magnitude = magnitude / 10;
        divu $t0, $t0, 10            #  |
        sw   $t0, -40($fp)           # -'
        j    decimal_digits          # (back to the loop's top)
decimal_copy:
        lw   $t0, -32($fp)           # -.  while (count > 0)
        blez $t0, decimal_end        # -'
        lw   $t0, -32($fp)           # -.  count--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -32($fp)           # -'
        lw   $t0, -32($fp)           # -.  text[index] = digits[count];
        addiu $t1, $fp, -28          #  |
        addu $t1, $t1, $t0           #  |
        lb   $t2, 0($t1)             #  |
        lw   $t0, -12($fp)           #  |
        lw   $t1, -36($fp)           #  |
        addu $t0, $t0, $t1           #  |
        sb   $t2, 0($t0)             # -'
        lw   $t0, -36($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -36($fp)           # -'
        j    decimal_copy            # (back to the loop's top)
decimal_end:
        lw   $t0, -12($fp)           # -.  text[index] = 0;
        lw   $t1, -36($fp)           #  |
        addu $t0, $t0, $t1           #  |
        sb   $zero, 0($t0)           # -'
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 40           #  |  pop the frame
        jr   $ra                     # -'


# int32_t is_letter(int32_t c)
#
#  SYMBOL TABLE (routine: is_letter)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  c           | -8($fp)     | —        | int32_t   |    4  | parameter: the character
#  (saved $fp) | -4($fp)     | —        | frame ptr |    4  | caller's frame pointer
is_letter:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $fp, 4($sp)             #  |  -> -4($fp)
        addiu $fp, $sp, 8            #  |  $fp = top of our frame
        sw   $a0, -8($fp)            # -'  c

        lw   $t0, -8($fp)            # -.  if (c >= 'a' && c <= 'z')
        blt  $t0, 'a', is_letter_upper #  |
        lw   $t0, -8($fp)            #  |
        bgt  $t0, 'z', is_letter_upper # -'
        li   $v0, 1                  # -.  return 1;
        j    is_letter_return                       # -'
is_letter_upper:
        lw   $t0, -8($fp)            # -.  if (c >= 'A' && c <= 'Z')
        blt  $t0, 'A', is_letter_underscore #  |
        lw   $t0, -8($fp)            #  |
        bgt  $t0, 'Z', is_letter_underscore # -'
        li   $v0, 1                  # -.  return 1;
        j    is_letter_return                       # -'
is_letter_underscore:
        lw   $t0, -8($fp)            # -.  return c == '_';
        seq  $v0, $t0, '_'           # -'
is_letter_return:
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# int32_t is_digit(int32_t c)
#
#  SYMBOL TABLE (routine: is_digit)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  c           | -8($fp)     | —        | int32_t   |    4  | parameter: the character
#  (saved $fp) | -4($fp)     | —        | frame ptr |    4  | caller's frame pointer
is_digit:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $fp, 4($sp)             #  |  -> -4($fp)
        addiu $fp, $sp, 8            #  |  $fp = top of our frame
        sw   $a0, -8($fp)            # -'  c

        lw   $t0, -8($fp)            # -.  return c >= '0' && c <= '9';
        sge  $t1, $t0, '0'           #  |
        sle  $t2, $t0, '9'           #  |
        and  $v0, $t1, $t2           # -'
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# int32_t peek(int32_t offset)
#
#  SYMBOL TABLE (routine: peek)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  offset      | -8($fp)     | —        | int32_t   |    4  | parameter: how far past the next unread byte
#  (saved $fp) | -4($fp)     | —        | frame ptr |    4  | caller's frame pointer
peek:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $fp, 4($sp)             #  |  -> -4($fp)
        addiu $fp, $sp, 8            #  |  $fp = top of our frame
        sw   $a0, -8($fp)            # -'  offset

        lw   $t0, position           # -.  if (position + offset >=
        lw   $t1, -8($fp)            #  |      source_length)
        addu $t0, $t0, $t1           #  |
        lw   $t1, source_length      #  |
        blt  $t0, $t1, peek_inside   # -'
        li   $v0, 0                  # -.  return 0;
        j    peek_return                       # -'
peek_inside:
        lw   $t0, position           # -.  return source[position + offset];
        lw   $t1, -8($fp)            #  |
        addu $t0, $t0, $t1           #  |
        lb   $v0, source($t0)        # -'
peek_return:
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void advance(void)
#
#  SYMBOL TABLE (routine: advance)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $fp) | -4($fp)     | —        | frame ptr |    4  | caller's frame pointer
advance:
        addiu $sp, $sp, -4           # -.  prologue: build the frame
        sw   $fp, 0($sp)             #  |  -> -4($fp)
        addiu $fp, $sp, 4            # -'  $fp = top of our frame

        lw   $t0, position           # -.  if (source[position] == '\n')
        lb   $t0, source($t0)        #  |
        bne  $t0, '\n', advance_move # -'
        lw   $t0, line               # -.  line++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, line               # -'
advance_move:
        lw   $t0, position           # -.  position++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, position           # -'
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 4            #  |  pop the frame
        jr   $ra                     # -'


# int32_t escape(void)
#
#  Read one escape sequence after a backslash; return the byte.
#
#  SYMBOL TABLE (routine: escape)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  c           | -12($fp)    | —        | int32_t   |    4  | the character after the backslash
#  value       | -16($fp)    | —        | int32_t   |    4  | an octal escape's value
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
escape:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           # -'  $fp = top of our frame

        li   $a0, 0                  # -.  c = peek(0);
        jal  peek                    #  |
        sw   $v0, -12($fp)           # -'
        jal  advance                 # advance();
        lw   $t0, -12($fp)           # -.  if (c == 'n')
        bne  $t0, 'n', escape_t      # -'
        li   $v0, '\n'               # -.  return '\n';
        j    escape_return                       # -'
escape_t:
        lw   $t0, -12($fp)           # -.  if (c == 't')
        bne  $t0, 't', escape_r      # -'
        li   $v0, '\t'               # -.  return '\t';
        j    escape_return                       # -'
escape_r:
        lw   $t0, -12($fp)           # -.  if (c == 'r')
        bne  $t0, 'r', escape_a      # -'
        li   $v0, 13                 # -.  return 13;
        j    escape_return                       # -'  '\r'
escape_a:
        lw   $t0, -12($fp)           # -.  if (c == 'a')
        bne  $t0, 'a', escape_b      # -'
        li   $v0, 7                  # -.  return 7;
        j    escape_return                       # -'  '\a'
escape_b:
        lw   $t0, -12($fp)           # -.  if (c == 'b')
        bne  $t0, 'b', escape_f      # -'
        li   $v0, 8                  # -.  return 8;
        j    escape_return                       # -'  '\b'
escape_f:
        lw   $t0, -12($fp)           # -.  if (c == 'f')
        bne  $t0, 'f', escape_v      # -'
        li   $v0, 12                 # -.  return 12;
        j    escape_return                       # -'  '\f'
escape_v:
        lw   $t0, -12($fp)           # -.  if (c == 'v')
        bne  $t0, 'v', escape_octal  # -'
        li   $v0, 11                 # -.  return 11;
        j    escape_return                       # -'  '\v'
escape_octal:
        lw   $t0, -12($fp)           # -.  if (c >= '0' && c <= '7')
        blt  $t0, '0', escape_itself #  |
        lw   $t0, -12($fp)           #  |
        bgt  $t0, '7', escape_itself # -'
        lw   $t0, -12($fp)           # -.  value = c - '0';
        addiu $t0, $t0, -48          #  |
        sw   $t0, -16($fp)           # -'
escape_octal_digit:
        li   $a0, 0                  # -.  while (peek(0) >= '0' && peek(0) <=
        jal  peek                    #  |      '7')
        blt  $v0, '0', escape_octal_end #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        bgt  $v0, '7', escape_octal_end # -'
        li   $a0, 0                  # -.  value = value * 8 + (peek(0) - '0');
        jal  peek                    #  |
        addiu $t0, $v0, -48          #  |
        lw   $t1, -16($fp)           #  |
        sll  $t1, $t1, 3             #  |
        addu $t0, $t1, $t0           #  |
        sw   $t0, -16($fp)           # -'
        jal  advance                 # advance();
        j    escape_octal_digit      # (back to the loop's top)
escape_octal_end:
        lw   $v0, -16($fp)           # -.  return value;
        j    escape_return                       # -'
escape_itself:
        lw   $v0, -12($fp)           # return c;
escape_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# int32_t digit_value(int32_t c)
#
#  The value of the character c as a digit, or 99 if it is none.
#
#  SYMBOL TABLE (routine: digit_value)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  c           | -12($fp)    | —        | int32_t   |    4  | parameter: the character
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
digit_value:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  c

        lw   $a0, -12($fp)           # -.  if (is_digit(c))
        jal  is_digit                #  |
        beqz $v0, digit_value_lower  # -'
        lw   $t0, -12($fp)           # -.  return c - '0';
        addiu $v0, $t0, -48          #  |
        j    digit_value_return                       # -'
digit_value_lower:
        lw   $t0, -12($fp)           # -.  if (c >= 'a' && c <= 'f')
        blt  $t0, 'a', digit_value_upper #  |
        lw   $t0, -12($fp)           #  |
        bgt  $t0, 'f', digit_value_upper # -'
        lw   $t0, -12($fp)           # -.  return c - 'a' + 10;
        addiu $v0, $t0, -87          #  |
        j    digit_value_return                       # -'
digit_value_upper:
        lw   $t0, -12($fp)           # -.  if (c >= 'A' && c <= 'F')
        blt  $t0, 'A', digit_value_none #  |
        lw   $t0, -12($fp)           #  |
        bgt  $t0, 'F', digit_value_none # -'
        lw   $t0, -12($fp)           # -.  return c - 'A' + 10;
        addiu $v0, $t0, -55          #  |
        j    digit_value_return                       # -'
digit_value_none:
        li   $v0, 99                 # return 99;
digit_value_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# int32_t read_number(void)
#
#  Read a decimal, hexadecimal (0x) or octal (0) number and its suffix.
#
#  SYMBOL TABLE (routine: read_number)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  value       | -12($fp)    | —        | uint32_t  |    4  | the number so far
#  radix       | -16($fp)    | —        | int32_t   |    4  | 10, 16 or 8
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
read_number:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           # -'  $fp = top of our frame

        li   $t0, 10                 # -.  radix = 10;
        sw   $t0, -16($fp)           # -'
        li   $a0, 0                  # -.  if (peek(0) == '0' && (peek(1) ==
        jal  peek                    #  |      'x' || peek(1) == 'X'))
        bne  $v0, '0', read_number_octal #  |
        li   $a0, 1                  #  |
        jal  peek                    #  |
        beq  $v0, 'x', read_number_hexadecimal #  |
        li   $a0, 1                  #  |
        jal  peek                    #  |
        bne  $v0, 'X', read_number_octal # -'
read_number_hexadecimal:
        li   $t0, 16                 # -.  radix = 16;
        sw   $t0, -16($fp)           # -'
        jal  advance                 # advance();
        jal  advance                 # advance();
        j    read_number_start       # (skip the else)
read_number_octal:
        li   $a0, 0                  # -.  else if (peek(0) == '0')
        jal  peek                    #  |
        bne  $v0, '0', read_number_start # -'
        li   $t0, 8                  # -.  radix = 8;
        sw   $t0, -16($fp)           # -'
read_number_start:
        sw   $zero, -12($fp)         # value = 0;
read_number_digit:
        li   $a0, 0                  # -.  while (digit_value(peek(0)) < radix)
        jal  peek                    #  |
        move $a0, $v0                #  |
        jal  digit_value             #  |
        lw   $t1, -16($fp)           #  |
        bge  $v0, $t1, read_number_suffix # -'
        # value = value * (uint32_t)radix + (uint32_t)digit_value(peek(0));
        li   $a0, 0                  # -.  (as above)
        jal  peek                    #  |
        move $a0, $v0                #  |
        jal  digit_value             #  |
        lw   $t0, -12($fp)           #  |
        lw   $t1, -16($fp)           #  |
        mul  $t0, $t0, $t1           #  |
        addu $t0, $t0, $v0           #  |
        sw   $t0, -12($fp)           # -'
        jal  advance                 # advance();
        j    read_number_digit       # (back to the loop's top)
read_number_suffix:
        li   $a0, 0                  # -.  while (peek(0) is 'u', 'U', 'l' or
        jal  peek                    #  |      'L')
        beq  $v0, 'u', read_number_skip #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        beq  $v0, 'U', read_number_skip #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        beq  $v0, 'l', read_number_skip #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        bne  $v0, 'L', read_number_end # -'
read_number_skip:
        jal  advance                 # advance();
        j    read_number_suffix      # (back to the loop's top)
read_number_end:
        lw   $v0, -12($fp)           # return value;
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# void read_define(void)
#
#  SYMBOL TABLE (routine: read_define)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  name[]      | -72($fp)    | —        | char[64]  |   64  | the constant's name
#  length      | -76($fp)    | —        | int32_t   |    4  | characters in name
#  value       | -80($fp)    | —        | int32_t   |    4  | the number after it
#  start       | -84($fp)    | —        | int32_t   |    4  | where what follows the name starts
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
read_define:
        addiu $sp, $sp, -84          # -.  prologue: build the frame
        sw   $ra, 80($sp)            #  |  -> -4($fp)
        sw   $fp, 76($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 84           # -'  $fp = top of our frame

        lw   $t0, line               # -.  token_line = line;
        sw   $t0, token_line         # -'  for fail()
read_define_blank:
        li   $a0, 0                  # -.  while (peek(0) == ' ')
        jal  peek                    #  |
        bne  $v0, ' ', read_define_name_start # -'
        jal  advance                 # advance();
        j    read_define_blank       # (back to the loop's top)
read_define_name_start:
        sw   $zero, -76($fp)         # length = 0;
read_define_letter:
        li   $a0, 0                  # -.  while (is_letter(peek(0)) ||
        jal  peek                    #  |      is_digit(peek(0)))
        move $a0, $v0                #  |
        jal  is_letter               #  |
        bnez $v0, read_define_keep   #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        move $a0, $v0                #  |
        jal  is_digit                #  |
        beqz $v0, read_define_name_end # -'
read_define_keep:
        lw   $t0, -76($fp)           # -.  if (length < WORD_MAX - 1)
        bge  $t0, WORD_LAST, read_define_next_letter # -'
        li   $a0, 0                  # -.  name[length] = (char)peek(0);
        jal  peek                    #  |
        lw   $t0, -76($fp)           #  |
        addiu $t1, $fp, -72          #  |
        addu $t1, $t1, $t0           #  |
        sb   $v0, 0($t1)             # -'
        lw   $t0, -76($fp)           # -.  length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -76($fp)           # -'
read_define_next_letter:
        jal  advance                 # advance();
        j    read_define_letter      # (back to the loop's top)
read_define_name_end:
        lw   $t0, -76($fp)           # -.  name[length] = 0;
        addiu $t1, $fp, -72          #  |
        addu $t1, $t1, $t0           #  |
        sb   $zero, 0($t1)           # -'
read_define_gap:
        li   $a0, 0                  # -.  while (peek(0) == ' ')
        jal  peek                    #  |
        bne  $v0, ' ', read_define_value # -'
        jal  advance                 # advance();
        j    read_define_gap         # (back to the loop's top)
read_define_value:
        li   $a0, 0                  # -.  if (peek(0) == '\\')
        jal  peek                    #  |
        bne  $v0, '\\', read_define_one_line # -'
        # fail("a #define must fit on one line");
        la   $a0, s_a_define_must_fit_on_one # -.  (as above)
        jal  fail                    # -'
read_define_one_line:
        lw   $t0, position           # -.  start = position;
        sw   $t0, -84($fp)           # -'
        sw   $zero, -80($fp)         # value = 0;
        li   $a0, 0                  # -.  if (is_digit(peek(0)))
        jal  peek                    #  |
        move $a0, $v0                #  |
        jal  is_digit                #  |
        beqz $v0, read_define_after  # -'
        jal  read_number             # -.  value = read_number();
        sw   $v0, -80($fp)           # -'
read_define_after:
        li   $a0, 0                  # -.  while (peek(0) == ' ')
        jal  peek                    #  |
        bne  $v0, ' ', read_define_which # -'
        jal  advance                 # advance();
        j    read_define_after       # (back to the loop's top)
read_define_which:
        lw   $t0, position           # -.  if (position > start && (peek(0) ==
        lw   $t1, -84($fp)           #  |      '\n' || peek(0) == 0 ||
        ble  $t0, $t1, read_define_macro #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        beq  $v0, '\n', read_define_constant #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        beqz $v0, read_define_constant # -'
        li   $a0, 0                  # -.  (peek(0) == '/' && (peek(1) == '*'
        jal  peek                    #  |      || peek(1) == '/')))
        bne  $v0, '/', read_define_macro #  |
        li   $a0, 1                  #  |
        jal  peek                    #  |
        beq  $v0, '*', read_define_constant #  |
        li   $a0, 1                  #  |
        jal  peek                    #  |
        bne  $v0, '/', read_define_macro # -'
read_define_constant:
        addiu $a0, $fp, -72          # -.  add_symbol(name, SYMBOL_CONSTANT,
        li   $a1, SYMBOL_CONSTANT    #  |      BASE_INT32, 0);
        li   $a2, BASE_INT32         #  |
        li   $a3, 0                  #  |
        jal  add_symbol              # -'
        # symbol_value[symbol_count - 1] = value;
        lw   $t0, symbol_count       # -.  (as above)
        addiu $t0, $t0, -1           #  |
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t1, -80($fp)           #  |
        sw   $t1, symbol_value($t0)  # -'
        j    read_define_end         # (skip the else)
read_define_macro:
        addiu $a0, $fp, -72          # -.  add_symbol(name, SYMBOL_MACRO,
        li   $a1, SYMBOL_MACRO       #  |      BASE_INT32, 0);
        li   $a2, BASE_INT32         #  |
        li   $a3, 0                  #  |
        jal  add_symbol              # -'
        # symbol_value[symbol_count - 1] = start;
        lw   $t0, symbol_count       # -.  (as above)
        addiu $t0, $t0, -1           #  |
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t1, -84($fp)           #  |
        sw   $t1, symbol_value($t0)  # -'
read_define_end:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 84           #  |  pop the frame
        jr   $ra                     # -'


# void skip_comment(void)
#
#  Skip blanks, comments and preprocessor lines (reading #define).
#
#  SYMBOL TABLE (routine: skip_comment)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
skip_comment:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        jal  advance                 # advance();
        jal  advance                 # advance();
skip_comment_next:
        lw   $t0, position           # -.  while (position < source_length &&
        lw   $t1, source_length      #  |      !(peek(0) == '*' &&
        bge  $t0, $t1, skip_comment_close #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        bne  $v0, '*', skip_comment_inside # -'
        li   $a0, 1                  # -.  peek(1) == '/'))
        jal  peek                    #  |
        beq  $v0, '/', skip_comment_close # -'
skip_comment_inside:
        jal  advance                 # advance();
        j    skip_comment_next       # (back to the loop's top)
skip_comment_close:
        jal  advance                 # advance();
        jal  advance                 # advance();
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void skip_blanks(void)
#
#  SYMBOL TABLE (routine: skip_blanks)
#
#  C variable    | memory addr | register | C type    | bytes | role / notes
#  --------------+-------------+----------+-----------+-------+----------------------------
#  at_line_start | -12($fp)    | —        | int32_t   |    4  | only blanks since the line began
#  word[]        | -76($fp)    | —        | char[64]  |   64  | the word after a #
#  length        | -80($fp)    | —        | int32_t   |    4  | characters in word
#  (saved $ra)   | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)   | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
skip_blanks:
        addiu $sp, $sp, -80          # -.  prologue: build the frame
        sw   $ra, 76($sp)            #  |  -> -4($fp)
        sw   $fp, 72($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 80           # -'  $fp = top of our frame

        li   $t0, 1                  # -.  at_line_start = 1;
        sw   $t0, -12($fp)           # -'
skip_blanks_next:
        lw   $t0, position           # -.  while (position < source_length)
        lw   $t1, source_length      #  |
        bge  $t0, $t1, skip_blanks_end # -'
        li   $a0, 0                  # -.  if (peek(0) == '\n')
        jal  peek                    #  |
        bne  $v0, '\n', skip_blanks_space # -'
        li   $t0, 1                  # -.  at_line_start = 1;
        sw   $t0, -12($fp)           # -'
        jal  advance                 # advance();
        j    skip_blanks_next        # (back to the loop's top)
skip_blanks_space:
        li   $a0, 0                  # -.  else if (peek(0) == ' ' || peek(0)
        jal  peek                    #  |      == '\t' || peek(0) == '\r')
        beq  $v0, ' ', skip_blanks_one #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        beq  $v0, '\t', skip_blanks_one #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        bne  $v0, 13, skip_blanks_comment # -'
skip_blanks_one:
        jal  advance                 # advance();
        j    skip_blanks_next        # (back to the loop's top)
skip_blanks_comment:
        li   $a0, 0                  # -.  else if (peek(0) == '/' && peek(1)
        jal  peek                    #  |      == '*')
        bne  $v0, '/', skip_blanks_hash #  |
        li   $a0, 1                  #  |
        jal  peek                    #  |
        bne  $v0, '*', skip_blanks_line_comment # -'
        jal  skip_comment            # skip_comment();
        j    skip_blanks_next        # (back to the loop's top)
skip_blanks_line_comment:
        li   $a0, 1                  # -.  else if (peek(0) == '/' && peek(1)
        jal  peek                    #  |      == '/')
        bne  $v0, '/', skip_blanks_end # -'  the first / is seen
skip_blanks_to_end:
        lw   $t0, position           # -.  while (position < source_length &&
        lw   $t1, source_length      #  |      peek(0) != '\n')
        bge  $t0, $t1, skip_blanks_next #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        beq  $v0, '\n', skip_blanks_next # -'
        jal  advance                 # advance();
        j    skip_blanks_to_end      # (back to the loop's top)
skip_blanks_hash:
        li   $a0, 0                  # -.  else if (peek(0) == '#' &&
        jal  peek                    #  |      at_line_start)
        bne  $v0, '#', skip_blanks_end #  |
        lw   $t0, -12($fp)           #  |
        beqz $t0, skip_blanks_end    # -'
        jal  advance                 # advance();
        sw   $zero, -80($fp)         # length = 0;
skip_blanks_letter:
        li   $a0, 0                  # -.  while (is_letter(peek(0)))
        jal  peek                    #  |
        move $a0, $v0                #  |
        jal  is_letter               #  |
        beqz $v0, skip_blanks_word_end # -'
        lw   $t0, -80($fp)           # -.  if (length < WORD_MAX - 1)
        bge  $t0, WORD_LAST, skip_blanks_next_letter # -'
        li   $a0, 0                  # -.  word[length] = (char)peek(0);
        jal  peek                    #  |
        lw   $t0, -80($fp)           #  |
        addiu $t1, $fp, -76          #  |
        addu $t1, $t1, $t0           #  |
        sb   $v0, 0($t1)             # -'
        lw   $t0, -80($fp)           # -.  length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -80($fp)           # -'
skip_blanks_next_letter:
        jal  advance                 # advance();
        j    skip_blanks_letter      # (back to the loop's top)
skip_blanks_word_end:
        lw   $t0, -80($fp)           # -.  word[length] = 0;
        addiu $t1, $fp, -76          #  |
        addu $t1, $t1, $t0           #  |
        sb   $zero, 0($t1)           # -'
        addiu $a0, $fp, -76          # -.  if (strcmp(word, "define") == 0)
        la   $a1, s_define           #  |
        jal  strcmp                  #  |
        bnez $v0, skip_blanks_rest   # -'
        jal  read_define             # read_define();
skip_blanks_rest:
        lw   $t0, position           # -.  while (position < source_length &&
        lw   $t1, source_length      #  |      peek(0) != '\n')
        bge  $t0, $t1, skip_blanks_next #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        beq  $v0, '\n', skip_blanks_next # -'
        li   $a0, 0                  # -.  if (peek(0) == '/' && peek(1) == '*')
        jal  peek                    #  |
        bne  $v0, '/', skip_blanks_rest_one #  |
        li   $a0, 1                  #  |
        jal  peek                    #  |
        bne  $v0, '*', skip_blanks_rest_one # -'
        # it may run on over several lines
        jal  skip_comment            # skip_comment();
        j    skip_blanks_rest        # (back to the loop's top)
skip_blanks_rest_one:
        jal  advance                 # advance();
        j    skip_blanks_rest        # (back to the loop's top)
skip_blanks_end:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 80           #  |  pop the frame
        jr   $ra                     # -'


# void next(void)
#
#  Read the next token into token, token_text and token_value.
#
#  SYMBOL TABLE (routine: next)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  length      | -12($fp)    | —        | int32_t   |    4  | characters in the token
#  index       | -16($fp)    | —        | int32_t   |    4  | a position in punctuators
#  start       | -20($fp)    | —        | int32_t   |    4  | where the punctuator tried starts
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
next:
        addiu $sp, $sp, -20          # -.  prologue: build the frame
        sw   $ra, 16($sp)            #  |  -> -4($fp)
        sw   $fp, 12($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 20           # -'  $fp = top of our frame

        jal  skip_blanks             # skip_blanks();
        lw   $t0, position           # -.  token_start = position;
        sw   $t0, token_start        # -'
        lw   $t0, line               # -.  token_line = line;
        sw   $t0, token_line         # -'
        sb   $zero, token_text       # token_text[0] = 0;
        lw   $t0, position           # -.  if (position >= source_length)
        lw   $t1, source_length      #  |
        blt  $t0, $t1, next_word     # -'
        sw   $zero, token            # token = TOKEN_END;
        j    next_return                       # return;
next_word:
        li   $a0, 0                  # -.  if (is_letter(peek(0)))
        jal  peek                    #  |
        move $a0, $v0                #  |
        jal  is_letter               #  |
        beqz $v0, next_number        # -'
        sw   $zero, -12($fp)         # length = 0;
next_letter:
        li   $a0, 0                  # -.  while (is_letter(peek(0)) ||
        jal  peek                    #  |      is_digit(peek(0)))
        move $a0, $v0                #  |
        jal  is_letter               #  |
        bnez $v0, next_keep          #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        move $a0, $v0                #  |
        jal  is_digit                #  |
        beqz $v0, next_word_end      # -'
next_keep:
        lw   $t0, -12($fp)           # -.  if (length < WORD_MAX - 1)
        bge  $t0, WORD_LAST, next_next_letter # -'
        li   $a0, 0                  # -.  token_text[length] = (char)peek(0);
        jal  peek                    #  |
        lw   $t0, -12($fp)           #  |
        sb   $v0, token_text($t0)    # -'
        lw   $t0, -12($fp)           # -.  length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -12($fp)           # -'
next_next_letter:
        jal  advance                 # advance();
        j    next_letter             # (back to the loop's top)
next_word_end:
        lw   $t0, -12($fp)           # -.  token_text[length] = 0;
        sb   $zero, token_text($t0)  # -'
        li   $t0, TOKEN_WORD         # -.  token = TOKEN_WORD;
        sw   $t0, token              # -'
        j    next_return                       # return;
next_number:
        li   $a0, 0                  # -.  if (is_digit(peek(0)))
        jal  peek                    #  |
        move $a0, $v0                #  |
        jal  is_digit                #  |
        beqz $v0, next_character     # -'
        li   $t0, TOKEN_NUMBER       # -.  token = TOKEN_NUMBER;
        sw   $t0, token              # -'
        jal  read_number             # -.  token_value = read_number();
        sw   $v0, token_value        # -'
        j    next_return                       # return;
next_character:
        li   $a0, 0                  # -.  if (peek(0) == '\'')
        jal  peek                    #  |
        bne  $v0, '\'', next_string  # -'
        jal  advance                 # advance();
        li   $a0, 0                  # -.  token_value = peek(0);
        jal  peek                    #  |
        sw   $v0, token_value        # -'
        jal  advance                 # advance();
        lw   $t0, token_value        # -.  if (token_value == '\\')
        bne  $t0, '\\', next_quote   # -'
        jal  escape                  # -.  token_value = (char)escape();
        sll  $t0, $v0, 24            #  |
        sra  $t0, $t0, 24            #  |  a char is -128..127
        sw   $t0, token_value        # -'
next_quote:
        li   $a0, 0                  # -.  if (peek(0) != '\'')
        jal  peek                    #  |
        beq  $v0, '\'', next_quote_seen # -'
        la   $a0, s_bad_character_literal # -.  fail("bad character literal");
        jal  fail                    # -'
next_quote_seen:
        jal  advance                 # advance();
        li   $t0, TOKEN_CHARACTER    # -.  token = TOKEN_CHARACTER;
        sw   $t0, token              # -'
        j    next_return                       # return;
next_string:
        li   $a0, 0                  # -.  if (peek(0) == '"')
        jal  peek                    #  |
        bne  $v0, '"', next_punctuator # -'
        sw   $zero, string_length    # string_length = 0;
next_literal:
        li   $a0, 0                  # -.  while (peek(0) == '"')
        jal  peek                    #  |
        bne  $v0, '"', next_string_end # -'
        jal  advance                 # advance();
next_string_byte:
        lw   $t0, position           # -.  while (position < source_length &&
        lw   $t1, source_length      #  |      peek(0) != '"')
        bge  $t0, $t1, next_literal_end #  |
        li   $a0, 0                  #  |
        jal  peek                    #  |
        beq  $v0, '"', next_literal_end # -'
        li   $a0, 0                  # -.  if (peek(0) == '\\')
        jal  peek                    #  |
        bne  $v0, '\\', next_plain   # -'
        jal  advance                 # advance();
        # string_bytes[string_length] = (char)escape();
        jal  escape                  # -.  (as above)
        lw   $t0, string_length      #  |
        sb   $v0, string_bytes($t0)  # -'
        j    next_counted            # (skip the else)
next_plain:
        # string_bytes[string_length] = (char)peek(0);
        li   $a0, 0                  # -.  (as above)
        jal  peek                    #  |
        lw   $t0, string_length      #  |
        sb   $v0, string_bytes($t0)  # -'
        jal  advance                 # advance();
next_counted:
        lw   $t0, string_length      # -.  string_length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, string_length      # -'
        j    next_string_byte        # (back to the loop's top)
next_literal_end:
        jal  advance                 # advance();
        jal  skip_blanks             # skip_blanks();
        j    next_literal            # (back to the loop's top)
next_string_end:
        li   $t0, TOKEN_STRING       # -.  token = TOKEN_STRING;
        sw   $t0, token              # -'
        j    next_return                       # return;
next_punctuator:
        # A punctuator: the longest one in the list that matches here.
        sw   $zero, -16($fp)         # index = 0;
next_try:
        lw   $t0, punctuators        # -.  while (punctuators[index] != 0)
        lw   $t1, -16($fp)           #  |
        addu $t0, $t0, $t1           #  |
        lb   $t0, 0($t0)             #  |
        beqz $t0, next_none          # -'
        lw   $t0, -16($fp)           # -.  start = index;
        sw   $t0, -20($fp)           # -'
        sw   $zero, -12($fp)         # length = 0;
next_measure:
        lw   $t0, punctuators        # -.  while (punctuators[index] != ' ' &&
        lw   $t1, -16($fp)           #  |      punctuators[index] != 0)
        addu $t0, $t0, $t1           #  |
        lb   $t0, 0($t0)             #  |
        beq  $t0, ' ', next_compare  #  |
        beqz $t0, next_compare       # -'
        lw   $t0, -12($fp)           # -.  length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -12($fp)           # -'
        lw   $t0, -16($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -16($fp)           # -'
        j    next_measure            # (back to the loop's top)
next_compare:
        lw   $t0, punctuators        # -.  if (strncmp(&punctuators[start],
        lw   $t1, -20($fp)           #  |      &source[position], length) == 0)
        addu $a0, $t0, $t1           #  |
        la   $t0, source             #  |
        lw   $t1, position           #  |
        addu $a1, $t0, $t1           #  |
        lw   $a2, -12($fp)           #  |
        jal  strncmp                 #  |
        bnez $v0, next_no_match      # -'
        la   $a0, token_text         # -.  strncpy(token_text,
        lw   $t0, punctuators        #  |      &punctuators[start], length);
        lw   $t1, -20($fp)           #  |
        addu $a1, $t0, $t1           #  |
        lw   $a2, -12($fp)           #  |
        jal  strncpy                 # -'
        lw   $t0, -12($fp)           # -.  token_text[length] = 0;
        sb   $zero, token_text($t0)  # -'
        sw   $zero, -16($fp)         # index = 0;
next_consume:
        lw   $t0, -16($fp)           # -.  while (index < length)
        lw   $t1, -12($fp)           #  |
        bge  $t0, $t1, next_consumed # -'
        jal  advance                 # advance();
        lw   $t0, -16($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -16($fp)           # -'
        j    next_consume            # (back to the loop's top)
next_consumed:
        li   $t0, TOKEN_PUNCT        # -.  token = TOKEN_PUNCT;
        sw   $t0, token              # -'
        j    next_return                       # return;
next_no_match:
        lw   $t0, punctuators        # -.  if (punctuators[index] == ' ')
        lw   $t1, -16($fp)           #  |
        addu $t0, $t0, $t1           #  |
        lb   $t0, 0($t0)             #  |
        bne  $t0, ' ', next_try      # -'
        lw   $t0, -16($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -16($fp)           # -'
        j    next_try                # (back to the loop's top)
next_none:
        la   $a0, s_unexpected_character # -.  fail("unexpected character");
        jal  fail                    # -'
next_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 20           #  |  pop the frame
        jr   $ra                     # -'


# int32_t is(const char* text)
#
#  SYMBOL TABLE (routine: is)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  text        | -12($fp)    | —        | const char * |    4  | parameter: the word or punctuator asked about
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
is:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  text

        lw   $t0, token              # -.  return (token == TOKEN_PUNCT ||
        beq  $t0, TOKEN_PUNCT, is_compare #  |      token == TOKEN_WORD) &&
        lw   $t0, token              #  |
        beq  $t0, TOKEN_WORD, is_compare #  |
        li   $v0, 0                  #  |
        j    is_return                       # -'
is_compare:
        la   $a0, token_text         # -.  strcmp(token_text, text) == 0;
        lw   $a1, -12($fp)           #  |
        jal  strcmp                  #  |
        seq  $v0, $v0, $zero         # -'
is_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void expect(const char* text)
#
#  SYMBOL TABLE (routine: expect)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  text        | -12($fp)    | —        | const char * |    4  | parameter: the word or punctuator that must come next
#  message[]   | -108($fp)   | —        | char[96]     |   96  | "expected ", then text
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
expect:
        addiu $sp, $sp, -108         # -.  prologue: build the frame
        sw   $ra, 104($sp)           #  |  -> -4($fp)
        sw   $fp, 100($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 108          #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  text

        lw   $a0, -12($fp)           # -.  if (!is(text))
        jal  is                      #  |
        bnez $v0, expect_found       # -'
        addiu $a0, $fp, -108         # -.  strcpy(message, "expected ");
        la   $a1, s_expected         #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -108         # -.  strcpy(&message[9], text);
        addiu $a0, $a0, 9            #  |
        lw   $a1, -12($fp)           #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -108         # -.  fail(message);
        jal  fail                    # -'
expect_found:
        jal  next                    # next();
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 108          #  |  pop the frame
        jr   $ra                     # -'


# void rewind_to(int32_t saved_position, int32_t saved_line)
#
#  Move the lexer to a saved position and read the token there.
#
#  SYMBOL TABLE (routine: rewind_to)
#
#  C variable     | memory addr | register | C type    | bytes | role / notes
#  ---------------+-------------+----------+-----------+-------+----------------------------
#  saved_position | -12($fp)    | —        | int32_t   |    4  | parameter: where to go back to
#  saved_line     | -16($fp)    | —        | int32_t   |    4  | parameter: the line there
#  (saved $ra)    | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)    | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
rewind_to:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  saved_position
        sw   $a1, -16($fp)           # -'  saved_line

        lw   $t0, -12($fp)           # -.  position = saved_position;
        sw   $t0, position           # -'
        lw   $t0, -16($fp)           # -.  line = saved_line;
        sw   $t0, line               # -'
        jal  next                    # next();
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# void add_symbol(const char* name, int32_t kind, int32_t base, int32_t depth)
#
#  SYMBOL TABLE (routine: add_symbol)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  name        | -12($fp)    | —        | const char * |    4  | parameter: its name
#  kind        | -16($fp)    | —        | int32_t      |    4  | parameter: SYMBOL_*
#  base        | -20($fp)    | —        | int32_t      |    4  | parameter: BASE_*
#  depth       | -24($fp)    | —        | int32_t      |    4  | parameter: pointer depth
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
add_symbol:
        addiu $sp, $sp, -24          # -.  prologue: build the frame
        sw   $ra, 20($sp)            #  |  -> -4($fp)
        sw   $fp, 16($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 24           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  name
        sw   $a1, -16($fp)           #  |  kind
        sw   $a2, -20($fp)           #  |  base
        sw   $a3, -24($fp)           # -'  depth

        lw   $t0, symbol_count       # -.  if (symbol_count >= SYMBOLS_MAX)
        blt  $t0, SYMBOLS_MAX, add_symbol_room # -'
        la   $a0, s_too_many_names   # -.  fail("too many names");
        jal  fail                    # -'
add_symbol_room:
        # symbol_name[symbol_count] = names_length;
        lw   $t0, symbol_count       # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t1, names_length       #  |
        sw   $t1, symbol_name($t0)   # -'
        la   $a0, names              # -.  append(names, &names_length,
        la   $a1, names_length       #  |      NAMES_MAX, name);
        li   $a2, NAMES_MAX          #  |
        lw   $a3, -12($fp)           #  |
        jal  append                  # -'
        lw   $t0, names_length       # -.  names_length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, names_length       # -'  keep the NUL
        lw   $t0, symbol_count       # -.  symbol_kind[symbol_count] = kind;
        sll  $t0, $t0, 2             #  |
        lw   $t1, -16($fp)           #  |
        sw   $t1, symbol_kind($t0)   # -'
        lw   $t0, symbol_count       # -.  symbol_base[symbol_count] = base;
        sll  $t0, $t0, 2             #  |
        lw   $t1, -20($fp)           #  |
        sw   $t1, symbol_base($t0)   # -'
        lw   $t0, symbol_count       # -.  symbol_depth[symbol_count] = depth;
        sll  $t0, $t0, 2             #  |
        lw   $t1, -24($fp)           #  |
        sw   $t1, symbol_depth($t0)  # -'
        lw   $t0, symbol_count       # -.  symbol_count_of[symbol_count] = 0;
        sll  $t0, $t0, 2             #  |
        sw   $zero, symbol_count_of($t0) # -'
        lw   $t0, symbol_count       # -.  symbol_value[symbol_count] = 0;
        sll  $t0, $t0, 2             #  |
        sw   $zero, symbol_value($t0) # -'
        lw   $t0, symbol_count       # -.  symbol_count++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, symbol_count       # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


# int32_t find_symbol(const char* name)
#
#  The newest symbol called name, or -1.
#
#  SYMBOL TABLE (routine: find_symbol)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  name        | -12($fp)    | —        | const char * |    4  | parameter: the name to look for
#  index       | -16($fp)    | —        | int32_t      |    4  | the symbol tried
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
find_symbol:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  name

        lw   $t0, symbol_count       # -.  index = symbol_count - 1;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -16($fp)           # -'
find_symbol_next:
        lw   $t0, -16($fp)           # -.  while (index >= 0)
        bltz $t0, find_symbol_none   # -'
        # if (strcmp(&names[symbol_name[index]], name) == 0)
        lw   $t0, -16($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $a0, $t1, $t0           #  |
        lw   $a1, -12($fp)           #  |
        jal  strcmp                  #  |
        bnez $v0, find_symbol_older  # -'
        lw   $v0, -16($fp)           # -.  return index;
        j    find_symbol_return                       # -'
find_symbol_older:
        lw   $t0, -16($fp)           # -.  index--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -16($fp)           # -'
        j    find_symbol_next        # (back to the loop's top)
find_symbol_none:
        li   $v0, -1                 # return -1;
find_symbol_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# int32_t base_size(int32_t base)
#
#  Bytes a base type takes; void's 1 makes void * arithmetic count bytes, as
#  GNU C does.
#
#  SYMBOL TABLE (routine: base_size)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  base        | -8($fp)     | —        | int32_t   |    4  | parameter: BASE_*
#  (saved $fp) | -4($fp)     | —        | frame ptr |    4  | caller's frame pointer
base_size:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $fp, 4($sp)             #  |  -> -4($fp)
        addiu $fp, $sp, 8            #  |  $fp = top of our frame
        sw   $a0, -8($fp)            # -'  base

        lw   $t0, -8($fp)            # -.  if (base == BASE_INT16 || base ==
        beq  $t0, BASE_INT16, base_size_two #  |      BASE_UINT16)
        lw   $t0, -8($fp)            #  |
        bne  $t0, BASE_UINT16, base_size_word # -'
base_size_two:
        li   $v0, 2                  # -.  return 2;
        j    base_size_return                       # -'
base_size_word:
        lw   $t0, -8($fp)            # -.  if (base == BASE_INT32 || base ==
        beq  $t0, BASE_INT32, base_size_four #  |      BASE_UINT32)
        lw   $t0, -8($fp)            #  |
        bne  $t0, BASE_UINT32, base_size_one # -'
base_size_four:
        li   $v0, 4                  # -.  return 4;
        j    base_size_return                       # -'
base_size_one:
        li   $v0, 1                  # return 1;
base_size_return:
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# int32_t element_size(int32_t base, int32_t depth)
#
#  Bytes of one element a pointer of this type points at.
#
#  SYMBOL TABLE (routine: element_size)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  base        | -12($fp)    | —        | int32_t   |    4  | parameter: the pointer's base type
#  depth       | -16($fp)    | —        | int32_t   |    4  | parameter: the pointer's depth
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
element_size:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  base
        sw   $a1, -16($fp)           # -'  depth

        lw   $t0, -16($fp)           # -.  if (depth > 1)
        ble  $t0, 1, element_size_base # -'
        li   $v0, 4                  # -.  return 4;
        j    element_size_return                       # -'
element_size_base:
        lw   $a0, -12($fp)           # -.  return base_size(base);
        jal  base_size               # -'
element_size_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# int32_t symbol_bytes(int32_t index)
#
#  SYMBOL TABLE (routine: symbol_bytes)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  index       | -12($fp)    | —        | int32_t   |    4  | parameter: the symbol
#  size        | -16($fp)    | —        | int32_t   |    4  | bytes of one element
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
symbol_bytes:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  index

        # size = element_size(symbol_base[index], symbol_depth[index] + 1);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_base($t0)   #  |
        lw   $a1, symbol_depth($t0)  #  |
        addiu $a1, $a1, 1            #  |
        jal  element_size            #  |
        sw   $v0, -16($fp)           # -'
        lw   $t0, -12($fp)           # -.  if (symbol_count_of[index] > 0)
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_count_of($t0) #  |
        blez $t0, symbol_bytes_one   # -'
        lw   $t0, -12($fp)           # -.  return size * symbol_count_of[index];
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_count_of($t0) #  |
        lw   $t1, -16($fp)           #  |
        mul  $v0, $t1, $t0           #  |
        j    symbol_bytes_return                       # -'
symbol_bytes_one:
        lw   $v0, -16($fp)           # return size;
symbol_bytes_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# void type_name(int32_t base, int32_t depth, int32_t count, char* text)
#
#  Write a type as C spells it ("uint32_t", "char *", "char[16]").
#
#  SYMBOL TABLE (routine: type_name)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  base        | -12($fp)    | —        | int32_t   |    4  | parameter: BASE_*
#  depth       | -16($fp)    | —        | int32_t   |    4  | parameter: pointer depth
#  count       | -20($fp)    | —        | int32_t   |    4  | parameter: array length, 0 if not an array
#  text        | -24($fp)    | —        | char *    |    4  | parameter: where the name goes
#  number[]    | -40($fp)    | —        | char[16]  |   16  | the length in digits
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
type_name:
        addiu $sp, $sp, -40          # -.  prologue: build the frame
        sw   $ra, 36($sp)            #  |  -> -4($fp)
        sw   $fp, 32($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 40           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  base
        sw   $a1, -16($fp)           #  |  depth
        sw   $a2, -20($fp)           #  |  count
        sw   $a3, -24($fp)           # -'  text

        lw   $t0, -24($fp)           # -.  text[0] = 0;
        sb   $zero, 0($t0)           # -'
        lw   $t0, -12($fp)           # -.  if (base == BASE_VOID)
        bnez $t0, type_name_char     # -'
        lw   $a0, -24($fp)           # -.  strcpy(text, "void");
        la   $a1, s_void             #  |
        jal  strcpy                  # -'
type_name_char:
        lw   $t0, -12($fp)           # -.  if (base == BASE_CHAR)
        bne  $t0, BASE_CHAR, type_name_int8 # -'
        lw   $a0, -24($fp)           # -.  strcpy(text, "char");
        la   $a1, s_char             #  |
        jal  strcpy                  # -'
type_name_int8:
        lw   $t0, -12($fp)           # -.  if (base == BASE_INT8)
        bne  $t0, BASE_INT8, type_name_uint8 # -'
        lw   $a0, -24($fp)           # -.  strcpy(text, "int8_t");
        la   $a1, s_int8_t           #  |
        jal  strcpy                  # -'
type_name_uint8:
        lw   $t0, -12($fp)           # -.  if (base == BASE_UINT8)
        bne  $t0, BASE_UINT8, type_name_int16 # -'
        lw   $a0, -24($fp)           # -.  strcpy(text, "uint8_t");
        la   $a1, s_uint8_t          #  |
        jal  strcpy                  # -'
type_name_int16:
        lw   $t0, -12($fp)           # -.  if (base == BASE_INT16)
        bne  $t0, BASE_INT16, type_name_uint16 # -'
        lw   $a0, -24($fp)           # -.  strcpy(text, "int16_t");
        la   $a1, s_int16_t          #  |
        jal  strcpy                  # -'
type_name_uint16:
        lw   $t0, -12($fp)           # -.  if (base == BASE_UINT16)
        bne  $t0, BASE_UINT16, type_name_int32 # -'
        lw   $a0, -24($fp)           # -.  strcpy(text, "uint16_t");
        la   $a1, s_uint16_t         #  |
        jal  strcpy                  # -'
type_name_int32:
        lw   $t0, -12($fp)           # -.  if (base == BASE_INT32)
        bne  $t0, BASE_INT32, type_name_uint32 # -'
        lw   $a0, -24($fp)           # -.  strcpy(text, "int32_t");
        la   $a1, s_int32_t          #  |
        jal  strcpy                  # -'
type_name_uint32:
        lw   $t0, -12($fp)           # -.  if (base == BASE_UINT32)
        bne  $t0, BASE_UINT32, type_name_pointer # -'
        lw   $a0, -24($fp)           # -.  strcpy(text, "uint32_t");
        la   $a1, s_uint32_t         #  |
        jal  strcpy                  # -'
type_name_pointer:
        lw   $t0, -16($fp)           # -.  if (depth > 0)
        blez $t0, type_name_star     # -'
        lw   $a0, -24($fp)           # -.  strcpy(&text[strlen(text)], " ");
        jal  strlen                  #  |
        lw   $t0, -24($fp)           #  |
        addu $a0, $t0, $v0           #  |  &text[strlen(text)]
        la   $a1, s_blank            #  |
        jal  strcpy                  # -'
type_name_star:
        lw   $t0, -16($fp)           # -.  while (depth > 0)
        blez $t0, type_name_array    # -'
        lw   $a0, -24($fp)           # -.  strcpy(&text[strlen(text)], "*");
        jal  strlen                  #  |
        lw   $t0, -24($fp)           #  |
        addu $a0, $t0, $v0           #  |  &text[strlen(text)]
        la   $a1, s_star             #  |
        jal  strcpy                  # -'
        lw   $t0, -16($fp)           # -.  depth--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -16($fp)           # -'
        j    type_name_star          # (back to the loop's top)
type_name_array:
        lw   $t0, -20($fp)           # -.  if (count > 0)
        blez $t0, type_name_end      # -'
        lw   $a0, -20($fp)           # -.  decimal(count, number);
        addiu $a1, $fp, -40          #  |
        jal  decimal                 # -'
        lw   $a0, -24($fp)           # -.  strcpy(&text[strlen(text)], "[");
        jal  strlen                  #  |
        lw   $t0, -24($fp)           #  |
        addu $a0, $t0, $v0           #  |  &text[strlen(text)]
        la   $a1, s_open_bracket     #  |
        jal  strcpy                  # -'
        lw   $a0, -24($fp)           # -.  strcpy(&text[strlen(text)], number);
        jal  strlen                  #  |
        lw   $t0, -24($fp)           #  |
        addu $a0, $t0, $v0           #  |  &text[strlen(text)]
        addiu $a1, $fp, -40          #  |
        jal  strcpy                  # -'
        lw   $a0, -24($fp)           # -.  strcpy(&text[strlen(text)], "]");
        jal  strlen                  #  |
        lw   $t0, -24($fp)           #  |
        addu $a0, $t0, $v0           #  |  &text[strlen(text)]
        la   $a1, s_close_bracket    #  |
        jal  strcpy                  # -'
type_name_end:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 40           #  |  pop the frame
        jr   $ra                     # -'


# void set_cell(int32_t row, int32_t column, const char* text)
#
#  SYMBOL TABLE (routine: set_cell)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  row         | -12($fp)    | —        | int32_t      |    4  | parameter: the row
#  column      | -16($fp)    | —        | int32_t      |    4  | parameter: the column, 0 to 5
#  text        | -20($fp)    | —        | const char * |    4  | parameter: the cell's text
#  offset      | -24($fp)    | —        | int32_t      |    4  | where the cell is in cells
#  index       | -28($fp)    | —        | int32_t      |    4  | the byte to copy next
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
set_cell:
        addiu $sp, $sp, -28          # -.  prologue: build the frame
        sw   $ra, 24($sp)            #  |  -> -4($fp)
        sw   $fp, 20($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 28           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  row
        sw   $a1, -16($fp)           #  |  column
        sw   $a2, -20($fp)           # -'  text

        lw   $t0, -12($fp)           # -.  if (row >= ROWS_MAX || row ==
        bge  $t0, ROWS_MAX, set_cell_full #  |      ROUTINE_ROW_FIRST - 1)
        lw   $t0, -12($fp)           #  |
        bne  $t0, GLOBAL_ROW_LAST, set_cell_fits # -'
set_cell_full:
        # fail("too many names for the SYMBOL TABLE");
        la   $a0, s_too_many_names_for_the # -.  (as above)
        jal  fail                    # -'
set_cell_fits:
        lw   $t0, -12($fp)           # -.  offset = (row * 6 +
        mul  $t0, $t0, 6             #  |      column) * CELL_MAX;
        lw   $t1, -16($fp)           #  |
        addu $t0, $t0, $t1           #  |
        mul  $t0, $t0, CELL_MAX      #  |
        sw   $t0, -24($fp)           # -'
        sw   $zero, -28($fp)         # index = 0;
set_cell_next:
        lw   $t0, -20($fp)           # -.  while (text[index] != 0 && index <
        lw   $t1, -28($fp)           #  |      CELL_MAX - 1)
        addu $t0, $t0, $t1           #  |
        lb   $t0, 0($t0)             #  |
        beqz $t0, set_cell_end       #  |
        bge  $t1, 95, set_cell_end   # -'  CELL_MAX - 1
        lw   $t0, -20($fp)           # -.  cells[offset + index] = text[index];
        lw   $t1, -28($fp)           #  |
        addu $t0, $t0, $t1           #  |
        lb   $t2, 0($t0)             #  |
        lw   $t0, -24($fp)           #  |
        addu $t0, $t0, $t1           #  |
        sb   $t2, cells($t0)         # -'
        lw   $t0, -28($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -28($fp)           # -'
        j    set_cell_next           # (back to the loop's top)
set_cell_end:
        lw   $t0, -24($fp)           # -.  cells[offset + index] = 0;
        lw   $t1, -28($fp)           #  |
        addu $t0, $t0, $t1           #  |
        sb   $zero, cells($t0)       # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 28           #  |  pop the frame
        jr   $ra                     # -'


# void add_row(int32_t row, const char* name, const char* where, const char* type)
#
#  SYMBOL TABLE (routine: add_row)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  row         | -12($fp)    | —        | int32_t      |    4  | parameter: the row
#  name        | -16($fp)    | —        | const char * |    4  | parameter: the C variable cell
#  where       | -20($fp)    | —        | const char * |    4  | parameter: the memory addr cell
#  type        | -24($fp)    | —        | const char * |    4  | parameter: the C type cell
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
add_row:
        addiu $sp, $sp, -24          # -.  prologue: build the frame
        sw   $ra, 20($sp)            #  |  -> -4($fp)
        sw   $fp, 16($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 24           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  row
        sw   $a1, -16($fp)           #  |  name
        sw   $a2, -20($fp)           #  |  where
        sw   $a3, -24($fp)           # -'  type

        lw   $a0, -12($fp)           # -.  set_cell(row, 0, name);
        li   $a1, 0                  #  |
        lw   $a2, -16($fp)           #  |
        jal  set_cell                # -'
        lw   $a0, -12($fp)           # -.  set_cell(row, 1, where);
        li   $a1, 1                  #  |
        lw   $a2, -20($fp)           #  |
        jal  set_cell                # -'
        lw   $a0, -12($fp)           # -.  set_cell(row, 2, "—");
        li   $a1, 2                  #  |
        la   $a2, s_dash             #  |
        jal  set_cell                # -'
        lw   $a0, -12($fp)           # -.  set_cell(row, 3, type);
        li   $a1, 3                  #  |
        lw   $a2, -24($fp)           #  |
        jal  set_cell                # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


# int32_t display_width(const char* text)
#
#  SYMBOL TABLE (routine: display_width)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  text        | -8($fp)     | —        | const char * |    4  | parameter: UTF-8 text
#  index       | -12($fp)    | —        | int32_t      |    4  | the byte looked at
#  width       | -16($fp)    | —        | int32_t      |    4  | characters so far
#  (saved $fp) | -4($fp)     | —        | frame ptr    |    4  | caller's frame pointer
display_width:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $fp, 12($sp)            #  |  -> -4($fp)
        addiu $fp, $sp, 16           #  |  $fp = top of our frame
        sw   $a0, -8($fp)            # -'  text

        sw   $zero, -12($fp)         # index = 0;
        sw   $zero, -16($fp)         # width = 0;
display_width_next:
        lw   $t0, -8($fp)            # -.  while (text[index] != 0)
        lw   $t1, -12($fp)           #  |
        addu $t0, $t0, $t1           #  |
        lb   $t0, 0($t0)             #  |
        beqz $t0, display_width_end  # -'
        lw   $t0, -8($fp)            # -.  if ((text[index] & 0xC0) != 0x80)
        lw   $t1, -12($fp)           #  |
        addu $t0, $t0, $t1           #  |
        lb   $t0, 0($t0)             #  |
        andi $t0, $t0, 0xC0          #  |
        beq  $t0, 0x80, display_width_inner # -'
        lw   $t0, -16($fp)           # -.  width++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -16($fp)           # -'  count UTF-8 lead bytes
display_width_inner:
        lw   $t0, -12($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -12($fp)           # -'
        j    display_width_next      # (back to the loop's top)
display_width_end:
        lw   $v0, -16($fp)           # return width;
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# void pad(char* buffer, int32_t* length, int32_t capacity, int32_t count)
#
#  SYMBOL TABLE (routine: pad)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  buffer      | -12($fp)    | —        | char *    |    4  | parameter: the output buffer
#  length      | -16($fp)    | —        | int32_t * |    4  | parameter: where its length is
#  capacity    | -20($fp)    | —        | int32_t   |    4  | parameter: its size
#  count       | -24($fp)    | —        | int32_t   |    4  | parameter: blanks still to write
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
pad:
        addiu $sp, $sp, -24          # -.  prologue: build the frame
        sw   $ra, 20($sp)            #  |  -> -4($fp)
        sw   $fp, 16($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 24           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  buffer
        sw   $a1, -16($fp)           #  |  length
        sw   $a2, -20($fp)           #  |  capacity
        sw   $a3, -24($fp)           # -'  count

pad_next:
        lw   $t0, -24($fp)           # -.  while (count > 0)
        blez $t0, pad_end            # -'
        lw   $a0, -12($fp)           # -.  append(buffer, length, capacity,
        lw   $a1, -16($fp)           #  |      " ");
        lw   $a2, -20($fp)           #  |
        la   $a3, s_blank            #  |
        jal  append                  # -'
        lw   $t0, -24($fp)           # -.  count--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -24($fp)           # -'
        j    pad_next                # (back to the loop's top)
pad_end:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


# void write_table(const char* title, int32_t first, int32_t count)
#
#  Write a table's header and rows first..first+count-1 into code.
#
#  SYMBOL TABLE (routine: write_table)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  title       | -12($fp)    | —        | const char * |    4  | parameter: the first line
#  first       | -16($fp)    | —        | int32_t      |    4  | parameter: the first row
#  count       | -20($fp)    | —        | int32_t      |    4  | parameter: rows to write
#  widths[]    | -44($fp)    | —        | int32_t[6]   |   24  | each column's width
#  column      | -48($fp)    | —        | int32_t      |    4  | the column
#  row         | -52($fp)    | —        | int32_t      |    4  | the row
#  width       | -56($fp)    | —        | int32_t      |    4  | a cell's width, or dashes left
#  headers     | -60($fp)    | —        | const char * |    4  | header's address
#  header[]    | -156($fp)   | —        | char[96]     |   96  | six headings, 16 bytes each
#  offset      | -160($fp)   | —        | int32_t      |    4  | where a cell is in cells
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
write_table:
        addiu $sp, $sp, -160         # -.  prologue: build the frame
        sw   $ra, 156($sp)           #  |  -> -4($fp)
        sw   $fp, 152($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 160          #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  title
        sw   $a1, -16($fp)           #  |  first
        sw   $a2, -20($fp)           # -'  count

        addiu $a0, $fp, -156         # -.  strcpy(header, "C variable");
        la   $a1, s_C_variable       #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -140         # -.  strcpy(&header[16], "memory addr");
        la   $a1, s_memory_addr      #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -124         # -.  strcpy(&header[32], "register");
        la   $a1, s_register         #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -108         # -.  strcpy(&header[48], "C type");
        la   $a1, s_C_type           #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -92          # -.  strcpy(&header[64], "bytes");
        la   $a1, s_bytes            #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -76          # -.  strcpy(&header[80], "role / notes");
        la   $a1, s_role_notes       #  |
        jal  strcpy                  # -'
        addiu $t0, $fp, -156         # -.  headers = header;
        sw   $t0, -60($fp)           # -'
        # Each column is as wide as its widest cell.
        sw   $zero, -48($fp)         # column = 0;
write_table_measure:
        lw   $t0, -48($fp)           # -.  while (column < 6)
        bge  $t0, 6, write_table_title # -'
        # widths[column] = display_width(&headers[column * 16]);
        lw   $t0, -48($fp)           # -.  (as above)
        sll  $t0, $t0, 4             #  |
        lw   $t1, -60($fp)           #  |
        addu $a0, $t1, $t0           #  |
        jal  display_width           #  |
        lw   $t0, -48($fp)           #  |
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -44          #  |
        addu $t1, $t1, $t0           #  |
        sw   $v0, 0($t1)             # -'
        lw   $t0, -16($fp)           # -.  row = first;
        sw   $t0, -52($fp)           # -'
write_table_measure_row:
        lw   $t0, -52($fp)           # -.  while (row < first + count)
        lw   $t1, -16($fp)           #  |
        lw   $t2, -20($fp)           #  |
        addu $t1, $t1, $t2           #  |
        bge  $t0, $t1, write_table_measured # -'
        lw   $t0, -52($fp)           # -.  width = display_width(&cells[(row *
        mul  $t0, $t0, 6             #  |      6 + column) * CELL_MAX]);
        lw   $t1, -48($fp)           #  |
        addu $t0, $t0, $t1           #  |
        mul  $t0, $t0, CELL_MAX      #  |
        la   $t1, cells              #  |
        addu $a0, $t1, $t0           #  |
        jal  display_width           #  |
        sw   $v0, -56($fp)           # -'
        lw   $t0, -48($fp)           # -.  if (width > widths[column])
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -44          #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, 0($t1)             #  |
        lw   $t0, -56($fp)           #  |
        ble  $t0, $t2, write_table_narrower # -'
        lw   $t0, -48($fp)           # -.  widths[column] = width;
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -44          #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, -56($fp)           #  |
        sw   $t2, 0($t1)             # -'
write_table_narrower:
        lw   $t0, -52($fp)           # -.  row++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -52($fp)           # -'
        j    write_table_measure_row # (back to the loop's top)
write_table_measured:
        lw   $t0, -48($fp)           # -.  column++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -48($fp)           # -'
        j    write_table_measure     # (back to the loop's top)
write_table_title:
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "#  ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_hash             #  |
        jal  append                  # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      title);
        li   $a2, CODE_MAX           #  |
        lw   $a3, -12($fp)           #  |
        jal  append                  # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "\n#\n#  ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_newline_hash_newline_hash #  |
        jal  append                  # -'
        # The headings, padded.
        sw   $zero, -48($fp)         # column = 0;
write_table_heading:
        lw   $t0, -48($fp)           # -.  while (column < 6)
        bge  $t0, 6, write_table_rule # -'
        lw   $t0, -48($fp)           # -.  append(code, &code_length, CODE_MAX,
        sll  $t0, $t0, 4             #  |      &headers[column * 16]);
        lw   $t1, -60($fp)           #  |
        addu $t3, $t1, $t0           #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
        lw   $t0, -48($fp)           # -.  if (column < 5)
        bge  $t0, 5, write_table_heading_next # -'
        lw   $t0, -48($fp)           # -.  pad(code, &code_length, CODE_MAX,
        sll  $t0, $t0, 4             #  |      widths[column] -
        lw   $t1, -60($fp)           #  |      display_width(&headers[column *
        addu $a0, $t1, $t0           #  |      16]));
        jal  display_width           #  |
        lw   $t0, -48($fp)           #  |
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -44          #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, 0($t1)             #  |
        subu $t3, $t2, $v0           #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  pad                     # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      " | ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_blank_bar        #  |
        jal  append                  # -'
write_table_heading_next:
        lw   $t0, -48($fp)           # -.  column++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -48($fp)           # -'
        j    write_table_heading     # (back to the loop's top)
write_table_rule:
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "\n#  ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_newline_hash     #  |
        jal  append                  # -'
        sw   $zero, -48($fp)         # column = 0;
write_table_rule_column:
        lw   $t0, -48($fp)           # -.  while (column < 6)
        bge  $t0, 6, write_table_rows # -'
        lw   $t0, -48($fp)           # -.  width = widths[column];
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -44          #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, 0($t1)             #  |
        sw   $t2, -56($fp)           # -'
        lw   $t0, -48($fp)           # -.  if (column == 5)
        bne  $t0, 5, write_table_dash # -'
        li   $t0, 26                 # -.  width = 26;
        sw   $t0, -56($fp)           # -'
write_table_dash:
        lw   $t0, -56($fp)           # -.  while (width > 0)
        blez $t0, write_table_dashed # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "-");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_minus            #  |
        jal  append                  # -'
        lw   $t0, -56($fp)           # -.  width--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -56($fp)           # -'
        j    write_table_dash        # (back to the loop's top)
write_table_dashed:
        lw   $t0, -48($fp)           # -.  if (column < 5)
        bge  $t0, 5, write_table_rule_next # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "-+-");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_minus_plus_minus #  |
        jal  append                  # -'
write_table_rule_next:
        lw   $t0, -48($fp)           # -.  column++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -48($fp)           # -'
        j    write_table_rule_column # (back to the loop's top)
write_table_rows:
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "\n");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
        lw   $t0, -16($fp)           # -.  row = first;
        sw   $t0, -52($fp)           # -'
write_table_row:
        lw   $t0, -52($fp)           # -.  while (row < first + count)
        lw   $t1, -16($fp)           #  |
        lw   $t2, -20($fp)           #  |
        addu $t1, $t1, $t2           #  |
        bge  $t0, $t1, write_table_end # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "#  ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_hash             #  |
        jal  append                  # -'
        sw   $zero, -48($fp)         # column = 0;
write_table_cell:
        lw   $t0, -48($fp)           # -.  while (column < 6)
        bge  $t0, 6, write_table_row_next # -'
        lw   $t0, -52($fp)           # -.  offset = (row * 6 +
        mul  $t0, $t0, 6             #  |      column) * CELL_MAX;
        lw   $t1, -48($fp)           #  |
        addu $t0, $t0, $t1           #  |
        mul  $t0, $t0, CELL_MAX      #  |
        sw   $t0, -160($fp)          # -'
        lw   $t0, -160($fp)          # -.  append(code, &code_length, CODE_MAX,
        la   $t1, cells              #  |      &cells[offset]);
        addu $t3, $t1, $t0           #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
        lw   $t0, -48($fp)           # -.  if (column < 5)
        bge  $t0, 5, write_table_cell_next # -'
        lw   $t0, -160($fp)          # -.  pad(code, &code_length, CODE_MAX,
        la   $t1, cells              #  |      widths[column] -
        addu $a0, $t1, $t0           #  |      display_width(&cells[offset]));
        jal  display_width           #  |
        lw   $t0, -48($fp)           #  |
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -44          #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, 0($t1)             #  |
        subu $t3, $t2, $v0           #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  pad                     # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      " | ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_blank_bar        #  |
        jal  append                  # -'
write_table_cell_next:
        lw   $t0, -48($fp)           # -.  column++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -48($fp)           # -'
        j    write_table_cell        # (back to the loop's top)
write_table_row_next:
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "\n");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
        lw   $t0, -52($fp)           # -.  row++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -52($fp)           # -'
        j    write_table_row         # (back to the loop's top)
write_table_end:
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "#\n");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_hash_newline     #  |
        jal  append                  # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 160          #  |  pop the frame
        jr   $ra                     # -'


# void op(const char* text)
#
#  Start an instruction line.
#
#  SYMBOL TABLE (routine: op)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  text        | -12($fp)    | —        | const char * |    4  | parameter: how the instruction starts
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
op:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  text

        la   $a0, line_text          # -.  strcpy(line_text, text);
        lw   $a1, -12($fp)           #  |
        jal  strcpy                  # -'
        # line_text_length = (int32_t)strlen(text);
        lw   $a0, -12($fp)           # -.  (as above)
        jal  strlen                  #  |
        sw   $v0, line_text_length   # -'
        sb   $zero, note_text        # note_text[0] = 0;
        sw   $zero, note_text_length # note_text_length = 0;
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void op_text(const char* text)
#
#  SYMBOL TABLE (routine: op_text)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  text        | -12($fp)    | —        | const char * |    4  | parameter: what to add to the instruction
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
op_text:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  text

        la   $t0, line_text          # -.  strcpy(&line_text[line_text_length],
        lw   $t1, line_text_length   #  |      text);
        addu $a0, $t0, $t1           #  |
        lw   $a1, -12($fp)           #  |
        jal  strcpy                  # -'
        # line_text_length = line_text_length + (int32_t)strlen(text);
        lw   $a0, -12($fp)           # -.  (as above)
        jal  strlen                  #  |
        lw   $t0, line_text_length   #  |
        addu $t0, $t0, $v0           #  |
        sw   $t0, line_text_length   # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void op_number(int32_t value)
#
#  SYMBOL TABLE (routine: op_number)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  value       | -12($fp)    | —        | int32_t   |    4  | parameter: the number to add
#  number[]    | -28($fp)    | —        | char[16]  |   16  | its digits
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
op_number:
        addiu $sp, $sp, -28          # -.  prologue: build the frame
        sw   $ra, 24($sp)            #  |  -> -4($fp)
        sw   $fp, 20($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 28           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  value

        lw   $a0, -12($fp)           # -.  decimal(value, number);
        addiu $a1, $fp, -28          #  |
        jal  decimal                 # -'
        addiu $a0, $fp, -28          # -.  op_text(number);
        jal  op_text                 # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 28           #  |  pop the frame
        jr   $ra                     # -'


# void note(const char* text)
#
#  SYMBOL TABLE (routine: note)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  text        | -12($fp)    | —        | const char * |    4  | parameter: what to add to the note
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
note:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  text

        la   $t0, note_text          # -.  strcpy(&note_text[note_text_length],
        lw   $t1, note_text_length   #  |      text);
        addu $a0, $t0, $t1           #  |
        lw   $a1, -12($fp)           #  |
        jal  strcpy                  # -'
        # note_text_length = note_text_length + (int32_t)strlen(text);
        lw   $a0, -12($fp)           # -.  (as above)
        jal  strlen                  #  |
        lw   $t0, note_text_length   #  |
        addu $t0, $t0, $v0           #  |
        sw   $t0, note_text_length   # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void note_number(int32_t value)
#
#  SYMBOL TABLE (routine: note_number)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  value       | -12($fp)    | —        | int32_t   |    4  | parameter: the number to add
#  number[]    | -28($fp)    | —        | char[16]  |   16  | its digits
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
note_number:
        addiu $sp, $sp, -28          # -.  prologue: build the frame
        sw   $ra, 24($sp)            #  |  -> -4($fp)
        sw   $fp, 20($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 28           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  value

        lw   $a0, -12($fp)           # -.  decimal(value, number);
        addiu $a1, $fp, -28          #  |
        jal  decimal                 # -'
        addiu $a0, $fp, -28          # -.  note(number);
        jal  note                    # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 28           #  |  pop the frame
        jr   $ra                     # -'


# void done(void)
#
#  Finish the instruction line: add it to the current statement.
#
#  SYMBOL TABLE (routine: done)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
done:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        la   $a0, statement          # -.  append(statement, &statement_length,
        la   $a1, statement_length   #  |      STATEMENT_MAX, "I");
        li   $a2, STATEMENT_MAX      #  |
        la   $a3, s_I                #  |
        jal  append                  # -'
        la   $a0, statement          # -.  append(statement, &statement_length,
        la   $a1, statement_length   #  |      STATEMENT_MAX, line_text);
        li   $a2, STATEMENT_MAX      #  |
        la   $a3, line_text          #  |
        jal  append                  # -'
        la   $a0, statement          # -.  append(statement, &statement_length,
        la   $a1, statement_length   #  |      STATEMENT_MAX, "\t");
        li   $a2, STATEMENT_MAX      #  |
        la   $a3, s_tab              #  |
        jal  append                  # -'
        la   $a0, statement          # -.  append(statement, &statement_length,
        la   $a1, statement_length   #  |      STATEMENT_MAX, note_text);
        li   $a2, STATEMENT_MAX      #  |
        la   $a3, note_text          #  |
        jal  append                  # -'
        la   $a0, statement          # -.  append(statement, &statement_length,
        la   $a1, statement_length   #  |      STATEMENT_MAX, "\n");
        li   $a2, STATEMENT_MAX      #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void emit(const char* text)
#
#  An instruction with no operands to build.
#
#  SYMBOL TABLE (routine: emit)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  text        | -12($fp)    | —        | const char * |    4  | parameter: the whole instruction
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
emit:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  text

        lw   $a0, -12($fp)           # -.  op(text);
        jal  op                      # -'
        jal  done                    # done();
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void emit_label(const char* label)
#
#  SYMBOL TABLE (routine: emit_label)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  label       | -12($fp)    | —        | const char * |    4  | parameter: the label's name
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
emit_label:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  label

        la   $a0, statement          # -.  append(statement, &statement_length,
        la   $a1, statement_length   #  |      STATEMENT_MAX, "L");
        li   $a2, STATEMENT_MAX      #  |
        la   $a3, s_L                #  |
        jal  append                  # -'
        la   $a0, statement          # -.  append(statement, &statement_length,
        la   $a1, statement_length   #  |      STATEMENT_MAX, label);
        li   $a2, STATEMENT_MAX      #  |
        lw   $a3, -12($fp)           #  |
        jal  append                  # -'
        la   $a0, statement          # -.  append(statement, &statement_length,
        la   $a1, statement_length   #  |      STATEMENT_MAX, "\n");
        li   $a2, STATEMENT_MAX      #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void source_text(int32_t start, int32_t end, char* text, int32_t capacity)
#
#  Copy source[start..end) into text, each run of blanks as one space.
#
#  SYMBOL TABLE (routine: source_text)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  start       | -8($fp)     | —        | int32_t   |    4  | parameter: the next byte of source
#  end         | -12($fp)    | —        | int32_t   |    4  | parameter: where to stop
#  text        | -16($fp)    | —        | char *    |    4  | parameter: where the copy goes
#  capacity    | -20($fp)    | —        | int32_t   |    4  | parameter: its size
#  length      | -24($fp)    | —        | int32_t   |    4  | bytes copied
#  blank       | -28($fp)    | —        | int32_t   |    4  | a blank was just passed
#  (saved $fp) | -4($fp)     | —        | frame ptr |    4  | caller's frame pointer
source_text:
        addiu $sp, $sp, -28          # -.  prologue: build the frame
        sw   $fp, 24($sp)            #  |  -> -4($fp)
        addiu $fp, $sp, 28           #  |  $fp = top of our frame
        sw   $a0, -8($fp)            #  |  start
        sw   $a1, -12($fp)           #  |  end
        sw   $a2, -16($fp)           #  |  text
        sw   $a3, -20($fp)           # -'  capacity

        sw   $zero, -24($fp)         # length = 0;
        sw   $zero, -28($fp)         # blank = 0;
source_text_next:
        lw   $t0, -8($fp)            # -.  while (start < end && length <
        lw   $t1, -12($fp)           #  |      capacity - 1)
        bge  $t0, $t1, source_text_end #  |
        lw   $t0, -24($fp)           #  |
        lw   $t1, -20($fp)           #  |
        addiu $t1, $t1, -1           #  |
        bge  $t0, $t1, source_text_end # -'
        lw   $t0, -8($fp)            # -.  if (source[start] == ' ' ||
        lb   $t0, source($t0)        #  |      source[start] == '\n' ||
        beq  $t0, ' ', source_text_blank #  |
        beq  $t0, '\n', source_text_blank # -'
        # $t0 is still source[start]
        bne  $t0, '\t', source_text_other # source[start] == '\t')
source_text_blank:
        li   $t0, 1                  # -.  blank = 1;
        sw   $t0, -28($fp)           # -'
        j    source_text_step        # (skip the else)
source_text_other:
        lw   $t0, -28($fp)           # -.  if (blank && length > 0)
        beqz $t0, source_text_copy   #  |
        lw   $t0, -24($fp)           #  |
        blez $t0, source_text_copy   # -'
        lw   $t0, -16($fp)           # -.  text[length] = ' ';
        lw   $t1, -24($fp)           #  |
        addu $t0, $t0, $t1           #  |
        li   $t2, ' '                #  |
        sb   $t2, 0($t0)             # -'
        lw   $t0, -24($fp)           # -.  length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -24($fp)           # -'
source_text_copy:
        sw   $zero, -28($fp)         # blank = 0;
        lw   $t0, -8($fp)            # -.  text[length] = source[start];
        lb   $t2, source($t0)        #  |
        lw   $t0, -16($fp)           #  |
        lw   $t1, -24($fp)           #  |
        addu $t0, $t0, $t1           #  |
        sb   $t2, 0($t0)             # -'
        lw   $t0, -24($fp)           # -.  length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -24($fp)           # -'
source_text_step:
        lw   $t0, -8($fp)            # -.  start++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -8($fp)            # -'
        j    source_text_next        # (back to the loop's top)
source_text_end:
        lw   $t0, -16($fp)           # -.  text[length] = 0;
        lw   $t1, -24($fp)           #  |
        addu $t0, $t0, $t1           #  |
        sb   $zero, 0($t0)           # -'
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 28           #  |  pop the frame
        jr   $ra                     # -'


# void flush(const char* c_text)
#
#  Write the current statement's lines into code: each run of instructions
#  between labels is joined by a bracket, the first run's first line carrying
#  the C text.
#
#  SYMBOL TABLE (routine: flush)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  c_text      | -12($fp)    | —        | const char * |    4  | parameter: the statement's C text
#  index       | -16($fp)    | —        | int32_t      |    4  | the line to write
#  end         | -20($fp)    | —        | int32_t      |    4  | where that line ends
#  run_end     | -24($fp)    | —        | int32_t      |    4  | where the run of instructions ends
#  in_run      | -28($fp)    | —        | int32_t      |    4  | a bracket is open
#  first_run   | -32($fp)    | —        | int32_t      |    4  | no run is written yet
#  count       | -36($fp)    | —        | int32_t      |    4  | instructions in the run
#  width       | -40($fp)    | —        | int32_t      |    4  | where the line's note starts
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
flush:
        addiu $sp, $sp, -40          # -.  prologue: build the frame
        sw   $ra, 36($sp)            #  |  -> -4($fp)
        sw   $fp, 32($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 40           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  c_text

        sw   $zero, -16($fp)         # index = 0;
        li   $t0, 1                  # -.  first_run = 1;
        sw   $t0, -32($fp)           # -'
        sw   $zero, -28($fp)         # in_run = 0;
flush_next:
        lw   $t0, -16($fp)           # -.  while (index < statement_length)
        lw   $t1, statement_length   #  |
        bge  $t0, $t1, flush_end     # -'
        lw   $t0, -16($fp)           # -.  end = index;
        sw   $t0, -20($fp)           # -'
flush_line_end:
        lw   $t0, -20($fp)           # -.  while (statement[end] != '\n')
        lb   $t0, statement($t0)     #  |
        beq  $t0, '\n', flush_line_found # -'
        lw   $t0, -20($fp)           # -.  end++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -20($fp)           # -'
        j    flush_line_end          # (back to the loop's top)
flush_line_found:
        lw   $t0, -16($fp)           # -.  if (statement[index] == 'L')
        lb   $t0, statement($t0)     #  |
        bne  $t0, 'L', flush_instructions # -'
        lw   $t0, -20($fp)           # -.  statement[end] = 0;
        sb   $zero, statement($t0)   # -'
        lw   $t0, -16($fp)           # -.  append(code, &code_length, CODE_MAX,
        la   $t1, statement          #  |      &statement[index + 1]);
        addu $t3, $t1, $t0           #  |
        addiu $t3, $t3, 1            #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      ":\n");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_colon_newline    #  |
        jal  append                  # -'
        sw   $zero, -28($fp)         # in_run = 0;
        lw   $t0, -20($fp)           # -.  index = end + 1;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -16($fp)           # -'
        j    flush_next              # (back to the loop's top)
flush_instructions:
        # Count this run's instructions, to know which line is last.
        sw   $zero, -36($fp)         # count = 0;
        lw   $t0, -16($fp)           # -.  run_end = index;
        sw   $t0, -24($fp)           # -'
flush_count:
        lw   $t0, -24($fp)           # -.  while (run_end < statement_length &&
        lw   $t1, statement_length   #  |      statement[run_end] == 'I')
        bge  $t0, $t1, flush_counted #  |
        lw   $t0, -24($fp)           #  |
        lb   $t0, statement($t0)     #  |
        bne  $t0, 'I', flush_counted # -'
flush_count_line:
        lw   $t0, -24($fp)           # -.  while (statement[run_end] != '\n')
        lb   $t0, statement($t0)     #  |
        beq  $t0, '\n', flush_count_one # -'
        lw   $t0, -24($fp)           # -.  run_end++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -24($fp)           # -'
        j    flush_count_line        # (back to the loop's top)
flush_count_one:
        lw   $t0, -24($fp)           # -.  run_end++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -24($fp)           # -'
        lw   $t0, -36($fp)           # -.  count++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -36($fp)           # -'
        j    flush_count             # (back to the loop's top)
flush_counted:
        lw   $t0, -16($fp)           # -.  while (index < run_end)
        lw   $t1, -24($fp)           #  |
        bge  $t0, $t1, flush_run_done # -'
        lw   $t0, -16($fp)           # -.  end = index;
        sw   $t0, -20($fp)           # -'
flush_instruction_end:
        lw   $t0, -20($fp)           # -.  while (statement[end] != '\n')
        lb   $t0, statement($t0)     #  |
        beq  $t0, '\n', flush_instruction_found # -'
        lw   $t0, -20($fp)           # -.  end++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -20($fp)           # -'
        j    flush_instruction_end   # (back to the loop's top)
flush_instruction_found:
        lw   $t0, -20($fp)           # -.  statement[end] = 0;
        sb   $zero, statement($t0)   # -'
        lw   $t0, -16($fp)           # -.  width = index + 1;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -40($fp)           # -'
flush_find_note:
        lw   $t0, -40($fp)           # -.  while (statement[width] != '\t')
        lb   $t0, statement($t0)     #  |
        beq  $t0, '\t', flush_note_found # -'
        lw   $t0, -40($fp)           # -.  width++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -40($fp)           # -'
        j    flush_find_note         # (back to the loop's top)
flush_note_found:
        lw   $t0, -40($fp)           # -.  statement[width] = 0;
        sb   $zero, statement($t0)   # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "        ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_blank_2          #  |
        jal  append                  # -'
        lw   $t0, -16($fp)           # -.  append(code, &code_length, CODE_MAX,
        la   $t1, statement          #  |      &statement[index + 1]);
        addu $t3, $t1, $t0           #  |
        addiu $t3, $t3, 1            #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
        lw   $t0, -16($fp)           # -.  pad(code, &code_length, CODE_MAX,
        la   $t1, statement          #  |      COMMENT_COLUMN - 8 -
        addu $a0, $t1, $t0           #  |      display_width(&statement[index +
        addiu $a0, $a0, 1            #  |      1]));
        jal  display_width           #  |
        li   $t0, 29                 #  |  COMMENT_COLUMN - 8
        subu $t3, $t0, $v0           #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  pad                     # -'
        lw   $t0, -16($fp)           # -.  if (COMMENT_COLUMN - 8 -
        la   $t1, statement          #  |      display_width(&statement[index +
        addu $a0, $t1, $t0           #  |      1]) < 1)
        addiu $a0, $a0, 1            #  |
        jal  display_width           #  |
        li   $t0, 29                 #  |  COMMENT_COLUMN - 8
        subu $t0, $t0, $v0           #  |
        bge  $t0, 1, flush_mark      # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      " ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_blank            #  |
        jal  append                  # -'
flush_mark:
        lw   $t0, -36($fp)           # -.  if (count == 1)
        bne  $t0, 1, flush_opening   # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "# ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_hash_2           #  |
        jal  append                  # -'
        lw   $t0, -32($fp)           # -.  if (first_run)
        beqz $t0, flush_lone_note    # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      c_text);
        li   $a2, CODE_MAX           #  |
        lw   $a3, -12($fp)           #  |
        jal  append                  # -'
        j    flush_trim              # (skip the else)
flush_lone_note:
        lw   $t0, -40($fp)           # -.  append(code, &code_length, CODE_MAX,
        la   $t1, statement          #  |      &statement[width + 1]);
        addu $t3, $t1, $t0           #  |
        addiu $t3, $t3, 1            #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
        j    flush_trim              # (skip the else)
flush_opening:
        lw   $t0, -28($fp)           # -.  else if (!in_run)
        bnez $t0, flush_closing      # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "# -.  ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_hash_blank_minus_dot #  |
        jal  append                  # -'
        lw   $t0, -32($fp)           # -.  if (first_run)
        beqz $t0, flush_opening_note # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      c_text);
        li   $a2, CODE_MAX           #  |
        lw   $a3, -12($fp)           #  |
        jal  append                  # -'
        j    flush_opened            # (skip the else)
flush_opening_note:
        lw   $t0, -40($fp)           # -.  append(code, &code_length, CODE_MAX,
        la   $t1, statement          #  |      &statement[width + 1]);
        addu $t3, $t1, $t0           #  |
        addiu $t3, $t3, 1            #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
flush_opened:
        li   $t0, 1                  # -.  in_run = 1;
        sw   $t0, -28($fp)           # -'
        j    flush_trim              # (skip the else)
flush_closing:
        lw   $t0, -20($fp)           # -.  else if (end + 1 >= run_end)
        addiu $t0, $t0, 1            #  |
        lw   $t1, -24($fp)           #  |
        blt  $t0, $t1, flush_middle  # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "# -'");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_hash_blank_minus_tick #  |
        jal  append                  # -'
        lw   $t0, -40($fp)           # -.  if (statement[width + 1] != 0)
        addiu $t0, $t0, 1            #  |
        lb   $t0, statement($t0)     #  |
        beqz $t0, flush_closing_note # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "  ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_blank_3          #  |
        jal  append                  # -'
flush_closing_note:
        lw   $t0, -40($fp)           # -.  append(code, &code_length, CODE_MAX,
        la   $t1, statement          #  |      &statement[width + 1]);
        addu $t3, $t1, $t0           #  |
        addiu $t3, $t3, 1            #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
        sw   $zero, -28($fp)         # in_run = 0;
        j    flush_trim              # (skip the else)
flush_middle:
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "#  |");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_hash_blank_blank_bar #  |
        jal  append                  # -'
        lw   $t0, -40($fp)           # -.  if (statement[width + 1] != 0)
        addiu $t0, $t0, 1            #  |
        lb   $t0, statement($t0)     #  |
        beqz $t0, flush_middle_note  # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "  ");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_blank_3          #  |
        jal  append                  # -'
flush_middle_note:
        lw   $t0, -40($fp)           # -.  append(code, &code_length, CODE_MAX,
        la   $t1, statement          #  |      &statement[width + 1]);
        addu $t3, $t1, $t0           #  |
        addiu $t3, $t3, 1            #  |
        la   $a0, code               #  |
        la   $a1, code_length        #  |
        li   $a2, CODE_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
flush_trim:
        # Trim trailing blanks from the line just written.
        lw   $t0, code_length        # -.  while (code[code_length - 1] == ' ')
        addiu $t0, $t0, -1           #  |
        lb   $t0, code($t0)          #  |
        bne  $t0, ' ', flush_trimmed # -'
        lw   $t0, code_length        # -.  code_length--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, code_length        # -'
        j    flush_trim              # (back to the loop's top)
flush_trimmed:
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "\n");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
        lw   $t0, -20($fp)           # -.  index = end + 1;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -16($fp)           # -'
        j    flush_counted           # (back to the loop's top)
flush_run_done:
        sw   $zero, -28($fp)         # in_run = 0;
        sw   $zero, -32($fp)         # first_run = 0;
        j    flush_next              # (back to the loop's top)
flush_end:
        sw   $zero, statement_length # statement_length = 0;
        sb   $zero, statement        # statement[0] = 0;
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 40           #  |  pop the frame
        jr   $ra                     # -'


# void flush_range(int32_t start, int32_t end)
#
#  Flush the statement whose source runs from start to end.
#
#  SYMBOL TABLE (routine: flush_range)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  start       | -12($fp)    | —        | int32_t   |    4  | parameter: where the C text starts in source
#  end         | -16($fp)    | —        | int32_t   |    4  | parameter: where it ends
#  text[]      | -216($fp)   | —        | char[200] |  200  | the C text
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
flush_range:
        addiu $sp, $sp, -216         # -.  prologue: build the frame
        sw   $ra, 212($sp)           #  |  -> -4($fp)
        sw   $fp, 208($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 216          #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  start
        sw   $a1, -16($fp)           # -'  end

        lw   $a0, -12($fp)           # -.  source_text(start, end, text, 200);
        lw   $a1, -16($fp)           #  |
        addiu $a2, $fp, -216         #  |
        li   $a3, 200                #  |
        jal  source_text             # -'
        addiu $a0, $fp, -216         # -.  flush(text);
        jal  flush                   # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 216          #  |  pop the frame
        jr   $ra                     # -'


# void flush_source(int32_t start)
#
#  Flush the statement whose source runs from start to the current token.
#
#  SYMBOL TABLE (routine: flush_source)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  start       | -12($fp)    | —        | int32_t   |    4  | parameter: where the C text starts in source
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
flush_source:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  start

        lw   $a0, -12($fp)           # -.  flush_range(start, token_start);
        lw   $a1, token_start        #  |
        jal  flush_range             # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void make_label(const char* kind, int32_t number, const char* suffix, char* text)
#
#  Make a fresh label "kind_N" (with a suffix) in text.
#
#  SYMBOL TABLE (routine: make_label)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  kind        | -12($fp)    | —        | const char * |    4  | parameter: the label's first word
#  number      | -16($fp)    | —        | int32_t      |    4  | parameter: its number
#  suffix      | -20($fp)    | —        | const char * |    4  | parameter: its end
#  text        | -24($fp)    | —        | char *       |    4  | parameter: where it goes
#  digits[]    | -40($fp)    | —        | char[16]     |   16  | the number's digits
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
make_label:
        addiu $sp, $sp, -40          # -.  prologue: build the frame
        sw   $ra, 36($sp)            #  |  -> -4($fp)
        sw   $fp, 32($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 40           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  kind
        sw   $a1, -16($fp)           #  |  number
        sw   $a2, -20($fp)           #  |  suffix
        sw   $a3, -24($fp)           # -'  text

        lw   $a0, -24($fp)           # -.  strcpy(text, kind);
        lw   $a1, -12($fp)           #  |
        jal  strcpy                  # -'
        lw   $a0, -24($fp)           # -.  strcpy(&text[strlen(text)], "_");
        jal  strlen                  #  |
        lw   $t0, -24($fp)           #  |
        addu $a0, $t0, $v0           #  |  &text[strlen(text)]
        la   $a1, s_underscore       #  |
        jal  strcpy                  # -'
        lw   $a0, -16($fp)           # -.  decimal(number, digits);
        addiu $a1, $fp, -40          #  |
        jal  decimal                 # -'
        lw   $a0, -24($fp)           # -.  strcpy(&text[strlen(text)], digits);
        jal  strlen                  #  |
        lw   $t0, -24($fp)           #  |
        addu $a0, $t0, $v0           #  |  &text[strlen(text)]
        addiu $a1, $fp, -40          #  |
        jal  strcpy                  # -'
        lw   $a0, -24($fp)           # -.  strcpy(&text[strlen(text)], suffix);
        jal  strlen                  #  |
        lw   $t0, -24($fp)           #  |
        addu $a0, $t0, $v0           #  |  &text[strlen(text)]
        lw   $a1, -20($fp)           #  |
        jal  strcpy                  # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 40           #  |  pop the frame
        jr   $ra                     # -'


# void push_t0(void)
#
#  SYMBOL TABLE (routine: push_t0)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
push_t0:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        la   $a0, s_addiu_sp_sp_4    # -.  emit("addiu $sp, $sp, -4");
        jal  emit                    # -'
        la   $a0, s_sw_t0_0_sp       # -.  op("sw $t0, 0($sp)");
        jal  op                      # -'
        la   $a0, s_push             # -.  note("push");
        jal  note                    # -'
        jal  done                    # done();
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void pop_t1(void)
#
#  SYMBOL TABLE (routine: pop_t1)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
pop_t1:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        la   $a0, s_lw_t1_0_sp       # -.  emit("lw $t1, 0($sp)");
        jal  emit                    # -'
        la   $a0, s_addiu_sp_sp_4_2  # -.  op("addiu $sp, $sp, 4");
        jal  op                      # -'
        la   $a0, s_pop              # -.  note("pop");
        jal  note                    # -'
        jal  done                    # done();
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void load(void)
#
#  Load the parsed lvalue's value into $t0 (an array becomes its address).
#
#  SYMBOL TABLE (routine: load)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  load_op     | -12($fp)    | —        | const char * |    4  | the load instruction for the type
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
load:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           # -'  $fp = top of our frame

        la   $t0, s_lw               # -.  load_op = "lw ";
        sw   $t0, -12($fp)           # -'
        lw   $t0, type_depth         # -.  if (type_depth == 0)
        bnez $t0, load_place         # -'
        lw   $t0, type_base          # -.  if (type_base == BASE_CHAR ||
        beq  $t0, BASE_CHAR, load_signed_byte #  |      type_base == BASE_INT8)
        lw   $t0, type_base          #  |
        bne  $t0, BASE_INT8, load_unsigned_byte # -'
load_signed_byte:
        la   $t0, s_lb               # -.  load_op = "lb ";
        sw   $t0, -12($fp)           # -'
load_unsigned_byte:
        lw   $t0, type_base          # -.  if (type_base == BASE_UINT8)
        bne  $t0, BASE_UINT8, load_signed_half # -'
        la   $t0, s_lbu              # -.  load_op = "lbu ";
        sw   $t0, -12($fp)           # -'
load_signed_half:
        lw   $t0, type_base          # -.  if (type_base == BASE_INT16)
        bne  $t0, BASE_INT16, load_unsigned_half # -'
        la   $t0, s_lh               # -.  load_op = "lh ";
        sw   $t0, -12($fp)           # -'
load_unsigned_half:
        lw   $t0, type_base          # -.  if (type_base == BASE_UINT16)
        bne  $t0, BASE_UINT16, load_place # -'
        la   $t0, s_lhu              # -.  load_op = "lhu ";
        sw   $t0, -12($fp)           # -'
load_place:
        lw   $t0, place              # -.  if (place == PLACE_LOCAL)
        bne  $t0, PLACE_LOCAL, load_global # -'
        lw   $t0, type_is_array      # -.  if (type_is_array)
        beqz $t0, load_local_value   # -'
        la   $a0, s_addiu_t0_fp      # -.  op("addiu $t0, $fp, ");
        jal  op                      # -'
        # op_number(symbol_value[place_symbol]);
        lw   $t0, place_symbol       # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_value($t0)  #  |
        jal  op_number               # -'
        la   $a0, s_and              # -.  note("&");
        jal  note                    # -'
        # note(&names[symbol_name[place_symbol]]);
        lw   $t0, place_symbol       # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a0, $t0                #  |
        jal  note                    # -'
        j    load_local_done         # (skip the else)
load_local_value:
        lw   $a0, -12($fp)           # -.  op(load_op);
        jal  op                      # -'
        la   $a0, s_t0               # -.  op_text("$t0, ");
        jal  op_text                 # -'
        # op_number(symbol_value[place_symbol]);
        lw   $t0, place_symbol       # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_value($t0)  #  |
        jal  op_number               # -'
        la   $a0, s_fp               # -.  op_text("($fp)");
        jal  op_text                 # -'
        # note(&names[symbol_name[place_symbol]]);
        lw   $t0, place_symbol       # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a0, $t0                #  |
        jal  note                    # -'
load_local_done:
        jal  done                    # done();
        j    load_decay              # (skip the else)
load_global:
        lw   $t0, place              # -.  else if (place == PLACE_GLOBAL)
        bne  $t0, PLACE_GLOBAL, load_address # -'
        lw   $t0, type_is_array      # -.  if (type_is_array)
        beqz $t0, load_global_value  # -'
        la   $a0, s_la_t0            # -.  op("la $t0, ");
        jal  op                      # -'
        j    load_global_name        # (skip the else)
load_global_value:
        lw   $a0, -12($fp)           # -.  op(load_op);
        jal  op                      # -'
        la   $a0, s_t0               # -.  op_text("$t0, ");
        jal  op_text                 # -'
load_global_name:
        # op_text(&names[symbol_name[place_symbol]]);
        lw   $t0, place_symbol       # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a0, $t0                #  |
        jal  op_text                 # -'
        jal  done                    # done();
        j    load_decay              # (skip the else)
load_address:
        lw   $t0, place              # -.  else if (place == PLACE_ADDRESS)
        bne  $t0, PLACE_ADDRESS, load_decay # -'
        lw   $t0, type_is_array      # -.  if (!type_is_array)
        bnez $t0, load_decay         # -'
        lw   $a0, -12($fp)           # -.  op(load_op);
        jal  op                      # -'
        la   $a0, s_t0_0_t0          # -.  op_text("$t0, 0($t0)");
        jal  op_text                 # -'
        jal  done                    # done();
load_decay:
        lw   $t0, type_is_array      # -.  if (type_is_array)
        beqz $t0, load_value         # -'
        lw   $t0, type_depth         # -.  type_depth++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, type_depth         # -'
        sw   $zero, type_is_array    # type_is_array = 0;
load_value:
        sw   $zero, place            # place = PLACE_VALUE;
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void store(int32_t target_place, int32_t target_symbol, int32_t base, int32_t depth)
#
#  Store $t0 into the lvalue whose address is in $t1 (PLACE_ADDRESS) or whose
#  slot is place_symbol; size from the lvalue's type.
#
#  SYMBOL TABLE (routine: store)
#
#  C variable    | memory addr | register | C type       | bytes | role / notes
#  --------------+-------------+----------+--------------+-------+----------------------------
#  target_place  | -12($fp)    | —        | int32_t      |    4  | parameter: PLACE_*
#  target_symbol | -16($fp)    | —        | int32_t      |    4  | parameter: for PLACE_LOCAL and PLACE_GLOBAL
#  base          | -20($fp)    | —        | int32_t      |    4  | parameter: BASE_*
#  depth         | -24($fp)    | —        | int32_t      |    4  | parameter: pointer depth
#  store_op      | -28($fp)    | —        | const char * |    4  | the store instruction for the type
#  (saved $ra)   | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp)   | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
store:
        addiu $sp, $sp, -28          # -.  prologue: build the frame
        sw   $ra, 24($sp)            #  |  -> -4($fp)
        sw   $fp, 20($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 28           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  target_place
        sw   $a1, -16($fp)           #  |  target_symbol
        sw   $a2, -20($fp)           #  |  base
        sw   $a3, -24($fp)           # -'  depth

        la   $t0, s_sw               # -.  store_op = "sw ";
        sw   $t0, -28($fp)           # -'
        lw   $t0, -24($fp)           # -.  if (depth == 0 && base_size(base) ==
        bnez $t0, store_start        #  |      1)
        lw   $a0, -20($fp)           #  |
        jal  base_size               #  |
        bne  $v0, 1, store_half      # -'
        la   $t0, s_sb               # -.  store_op = "sb ";
        sw   $t0, -28($fp)           # -'
store_half:
        lw   $a0, -20($fp)           # -.  if (depth == 0 && base_size(base) ==
        jal  base_size               #  |      2)
        bne  $v0, 2, store_start     # -'  depth is 0 here
        la   $t0, s_sh               # -.  store_op = "sh ";
        sw   $t0, -28($fp)           # -'
store_start:
        lw   $a0, -28($fp)           # -.  op(store_op);
        jal  op                      # -'
        lw   $t0, -12($fp)           # -.  if (target_place == PLACE_LOCAL)
        bne  $t0, PLACE_LOCAL, store_global # -'
        la   $a0, s_t0               # -.  op_text("$t0, ");
        jal  op_text                 # -'
        # op_number(symbol_value[target_symbol]);
        lw   $t0, -16($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_value($t0)  #  |
        jal  op_number               # -'
        la   $a0, s_fp               # -.  op_text("($fp)");
        jal  op_text                 # -'
        # note(&names[symbol_name[target_symbol]]);
        lw   $t0, -16($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a0, $t0                #  |
        jal  note                    # -'
        j    store_end               # (skip the else)
store_global:
        lw   $t0, -12($fp)           # -.  else if (target_place ==
        bne  $t0, PLACE_GLOBAL, store_address # -'      PLACE_GLOBAL)
        la   $a0, s_t0               # -.  op_text("$t0, ");
        jal  op_text                 # -'
        # op_text(&names[symbol_name[target_symbol]]);
        lw   $t0, -16($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a0, $t0                #  |
        jal  op_text                 # -'
        j    store_end               # (skip the else)
store_address:
        la   $a0, s_t0_0_t1          # -.  op_text("$t0, 0($t1)");
        jal  op_text                 # -'
store_end:
        jal  done                    # done();
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 28           #  |  pop the frame
        jr   $ra                     # -'


# void string_data(const char* label)
#
#  The string literal just read, as .data under label, with its row in the
#  global SYMBOL TABLE.
#
#  SYMBOL TABLE (routine: string_data)
#
#  C variable   | memory addr | register | C type       | bytes | role / notes
#  -------------+-------------+----------+--------------+-------+----------------------------
#  label        | -12($fp)    | —        | const char * |    4  | parameter: the .data label
#  where[]      | -108($fp)   | —        | char[96]     |   96  | the table's memory addr cell
#  number[]     | -124($fp)   | —        | char[16]     |   16  | a byte, or a count, as text
#  shown[]      | -220($fp)   | —        | char[96]     |   96  | the table's first cell
#  type[]       | -252($fp)   | —        | char[32]     |   32  | the table's type cell
#  index        | -256($fp)   | —        | int32_t      |    4  | the byte looked at
#  printable    | -260($fp)   | —        | int32_t      |    4  | .asciiz can hold it
#  shown_length | -264($fp)   | —        | int32_t      |    4  | characters in shown
#  (saved $ra)  | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp)  | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
string_data:
        addiu $sp, $sp, -264         # -.  prologue: build the frame
        sw   $ra, 260($sp)           #  |  -> -4($fp)
        sw   $fp, 256($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 264          #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  label

        li   $t0, 1                  # -.  printable = 1;
        sw   $t0, -260($fp)          # -'
        sw   $zero, -256($fp)        # index = 0;
string_data_check:
        lw   $t0, -256($fp)          # -.  while (index < string_length)
        lw   $t1, string_length      #  |
        bge  $t0, $t1, string_data_checked # -'
        lw   $t0, -256($fp)          # -.  if ((string_bytes[index] < ' ' &&
        lb   $t0, string_bytes($t0)  #  |      string_bytes[index] != '\n' &&
        bge  $t0, ' ', string_data_check_high #  |
        beq  $t0, '\n', string_data_check_next # -'
        # string_bytes[index] != '\t') || string_bytes[index] == 127 ||
        bne  $t0, '\t', string_data_unprintable # $t0 is still the byte
        j    string_data_check_next  # (back to the loop's top)
string_data_check_high:
        # string_bytes[index] == '\\')
        beq  $t0, 127, string_data_unprintable # -.  (as above)
        bne  $t0, '\\', string_data_check_next # -'
string_data_unprintable:
        # spimulator reads "\\n" in .asciiz as \ then \n
        sw   $zero, -260($fp)        # printable = 0;
string_data_check_next:
        lw   $t0, -256($fp)          # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -256($fp)          # -'
        j    string_data_check       # (back to the loop's top)
string_data_checked:
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      label);
        li   $a2, DATA_MAX           #  |
        lw   $a3, -12($fp)           #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      ":");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_colon_2          #  |
        jal  append                  # -'
        li   $t0, '"'                # -.  shown[0] = '"';
        sb   $t0, -220($fp)          # -'
        li   $t0, 1                  # -.  shown_length = 1;
        sw   $t0, -264($fp)          # -'
        lw   $t0, -260($fp)          # -.  if (printable)
        beqz $t0, string_data_bytes  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      " .asciiz \"");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_asciiz           #  |
        jal  append                  # -'
        j    string_data_start       # (skip the else)
string_data_bytes:
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      " .byte ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_byte             #  |
        jal  append                  # -'
string_data_start:
        sw   $zero, -256($fp)        # index = 0;
string_data_byte:
        lw   $t0, -256($fp)          # -.  while (index < string_length)
        lw   $t1, string_length      #  |
        bge  $t0, $t1, string_data_close # -'
        lw   $t0, -256($fp)          # -.  number[0] = string_bytes[index];
        lb   $t0, string_bytes($t0)  #  |
        sb   $t0, -124($fp)          # -'
        addiu $t0, $fp, -124         # -.  number[1] = 0;
        sb   $zero, 1($t0)           # -'
        lw   $t0, -260($fp)          # -.  if (!printable)
        bnez $t0, string_data_newline # -'
        lw   $t0, -256($fp)          # -.  decimal(string_bytes[index], number);
        lb   $t0, string_bytes($t0)  #  |
        move $a0, $t0                #  |
        addiu $a1, $fp, -124         #  |
        jal  decimal                 # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      number);
        li   $a2, DATA_MAX           #  |
        addiu $a3, $fp, -124         #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      ", ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_comma            #  |
        jal  append                  # -'
        j    string_data_show        # (skip the else)
string_data_newline:
        lw   $t0, -256($fp)          # -.  else if (string_bytes[index] == '\n')
        lb   $t0, string_bytes($t0)  #  |
        bne  $t0, '\n', string_data_tab # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "\\n");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_n                #  |
        jal  append                  # -'
        j    string_data_show        # (skip the else)
string_data_tab:
        lw   $t0, -256($fp)          # -.  else if (string_bytes[index] == '\t')
        lb   $t0, string_bytes($t0)  #  |
        bne  $t0, '\t', string_data_quote # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "\\t");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_t                #  |
        jal  append                  # -'
        j    string_data_show        # (skip the else)
string_data_quote:
        # else if (string_bytes[index] == '"' || string_bytes[index] == '\\')
        lw   $t0, -256($fp)          # -.  (as above)
        lb   $t0, string_bytes($t0)  #  |
        beq  $t0, '"', string_data_escaped #  |
        bne  $t0, '\\', string_data_itself # -'
string_data_escaped:
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "\\");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_backslash        #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      number);
        li   $a2, DATA_MAX           #  |
        addiu $a3, $fp, -124         #  |
        jal  append                  # -'
        j    string_data_show        # (skip the else)
string_data_itself:
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      number);
        li   $a2, DATA_MAX           #  |
        addiu $a3, $fp, -124         #  |
        jal  append                  # -'
string_data_show:
        lw   $t0, -264($fp)          # -.  if (shown_length < CELL_MAX - 8)
        bge  $t0, SHOWN_MAX, string_data_byte_next # -'
        lw   $t0, -256($fp)          # -.  if (string_bytes[index] == '\n')
        lb   $t0, string_bytes($t0)  #  |
        bne  $t0, '\n', string_data_show_dot # -'
        lw   $t0, -264($fp)          # -.  shown[shown_length] = '\\';
        addiu $t1, $fp, -220         #  |
        addu $t1, $t1, $t0           #  |
        li   $t2, '\\'               #  |
        sb   $t2, 0($t1)             # -'
        lw   $t0, -264($fp)          # -.  shown_length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -264($fp)          # -'
        lw   $t0, -264($fp)          # -.  shown[shown_length] = 'n';
        addiu $t1, $fp, -220         #  |
        addu $t1, $t1, $t0           #  |
        li   $t2, 'n'                #  |
        sb   $t2, 0($t1)             # -'
        j    string_data_shown       # (skip the else)
string_data_show_dot:
        lw   $t0, -256($fp)          # -.  else if (string_bytes[index] < ' '
        lb   $t0, string_bytes($t0)  #  |      || string_bytes[index] == '|')
        blt  $t0, ' ', string_data_dot #  |
        bne  $t0, '|', string_data_show_itself # -'
string_data_dot:
        lw   $t0, -264($fp)          # -.  shown[shown_length] = '.';
        addiu $t1, $fp, -220         #  |
        addu $t1, $t1, $t0           #  |
        li   $t2, '.'                #  |
        sb   $t2, 0($t1)             # -'
        j    string_data_shown       # (skip the else)
string_data_show_itself:
        # shown[shown_length] = string_bytes[index];
        lw   $t0, -256($fp)          # -.  (as above)
        lb   $t2, string_bytes($t0)  #  |
        lw   $t0, -264($fp)          #  |
        addiu $t1, $fp, -220         #  |
        addu $t1, $t1, $t0           #  |
        sb   $t2, 0($t1)             # -'
string_data_shown:
        lw   $t0, -264($fp)          # -.  shown_length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -264($fp)          # -'
string_data_byte_next:
        lw   $t0, -256($fp)          # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -256($fp)          # -'
        j    string_data_byte        # (back to the loop's top)
string_data_close:
        lw   $t0, -260($fp)          # -.  if (printable)
        beqz $t0, string_data_close_bytes # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "\"\n");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_quote_newline    #  |
        jal  append                  # -'
        j    string_data_row         # (skip the else)
string_data_close_bytes:
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "0\n");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_0                #  |
        jal  append                  # -'
string_data_row:
        lw   $t0, -264($fp)          # -.  shown[shown_length] = '"';
        addiu $t1, $fp, -220         #  |
        addu $t1, $t1, $t0           #  |
        li   $t2, '"'                #  |
        sb   $t2, 0($t1)             # -'
        lw   $t0, -264($fp)          # -.  shown[shown_length + 1] = 0;
        addiu $t1, $fp, -220         #  |
        addu $t1, $t1, $t0           #  |
        sb   $zero, 1($t1)           # -'
        addiu $a0, $fp, -252         # -.  strcpy(type, "char[");
        la   $a1, s_char_2           #  |
        jal  strcpy                  # -'
        lw   $t0, string_length      # -.  decimal(string_length + 1, number);
        addiu $t0, $t0, 1            #  |
        move $a0, $t0                #  |
        addiu $a1, $fp, -124         #  |
        jal  decimal                 # -'
        addiu $a0, $fp, -247         # -.  strcpy(&type[5], number);
        addiu $a1, $fp, -124         #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -252         # -.  strcpy(&type[strlen(type)], "]");
        jal  strlen                  #  |
        addiu $t0, $fp, -252         #  |
        addu $a0, $t0, $v0           #  |  &type[strlen(type)]
        la   $a1, s_close_bracket    #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -108         # -.  strcpy(where, label);
        lw   $a1, -12($fp)           #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -108         # -.  strcpy(&where[strlen(where)],
        jal  strlen                  #  |      " (.data)");
        addiu $t0, $fp, -108         #  |
        addu $a0, $t0, $v0           #  |  &where[strlen(where)]
        la   $a1, s_data             #  |
        jal  strcpy                  # -'
        lw   $a0, global_rows        # -.  add_row(global_rows, shown, where,
        addiu $a1, $fp, -220         #  |      type);
        addiu $a2, $fp, -108         #  |
        addiu $a3, $fp, -252         #  |
        jal  add_row                 # -'
        lw   $t0, string_length      # -.  decimal(string_length + 1, number);
        addiu $t0, $t0, 1            #  |
        move $a0, $t0                #  |
        addiu $a1, $fp, -124         #  |
        jal  decimal                 # -'
        lw   $a0, global_rows        # -.  set_cell(global_rows, 4, number);
        li   $a1, 4                  #  |
        addiu $a2, $fp, -124         #  |
        jal  set_cell                # -'
        lw   $a0, global_rows        # -.  set_cell(global_rows, 5,
        li   $a1, 5                  #  |      "string literal");
        la   $a2, s_string_literal   #  |
        jal  set_cell                # -'
        lw   $t0, global_rows        # -.  global_rows++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, global_rows        # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 264          #  |  pop the frame
        jr   $ra                     # -'


# void string_literal(void)
#
#  SYMBOL TABLE (routine: string_literal)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  label[]     | -48($fp)    | —        | char[40]  |   40  | the string's .data label
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
string_literal:
        addiu $sp, $sp, -48          # -.  prologue: build the frame
        sw   $ra, 44($sp)            #  |  -> -4($fp)
        sw   $fp, 40($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 48           # -'  $fp = top of our frame

        la   $a0, s_string           # -.  make_label("string", string_count,
        lw   $a1, string_count       #  |      "", label);
        la   $a2, s_empty            #  |
        addiu $a3, $fp, -48          #  |
        jal  make_label              # -'
        lw   $t0, string_count       # -.  string_count++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, string_count       # -'
        addiu $a0, $fp, -48          # -.  string_data(label);
        jal  string_data             # -'
        la   $a0, s_la_t0            # -.  op("la $t0, ");
        jal  op                      # -'
        addiu $a0, $fp, -48          # -.  op_text(label);
        jal  op_text                 # -'
        jal  done                    # done();
        sw   $zero, place            # place = PLACE_VALUE;
        li   $t0, BASE_CHAR          # -.  type_base = BASE_CHAR;
        sw   $t0, type_base          # -'
        li   $t0, 1                  # -.  type_depth = 1;
        sw   $t0, type_depth         # -'
        sw   $zero, type_is_array    # type_is_array = 0;
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 48           #  |  pop the frame
        jr   $ra                     # -'


# int32_t sized_type(void)
#
#  The base type the current token names, if it is one of <stdint.h>'s and
#  <stddef.h>'s names; -1 if not.
#
#  SYMBOL TABLE (routine: sized_type)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
sized_type:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        la   $a0, s_int8_t           # -.  if (is("int8_t"))
        jal  is                      #  |
        beqz $v0, sized_type_uint8   # -'
        li   $v0, BASE_INT8          # -.  return BASE_INT8;
        j    sized_type_return                       # -'
sized_type_uint8:
        la   $a0, s_uint8_t          # -.  if (is("uint8_t"))
        jal  is                      #  |
        beqz $v0, sized_type_int16   # -'
        li   $v0, BASE_UINT8         # -.  return BASE_UINT8;
        j    sized_type_return                       # -'
sized_type_int16:
        la   $a0, s_int16_t          # -.  if (is("int16_t"))
        jal  is                      #  |
        beqz $v0, sized_type_uint16  # -'
        li   $v0, BASE_INT16         # -.  return BASE_INT16;
        j    sized_type_return                       # -'
sized_type_uint16:
        la   $a0, s_uint16_t         # -.  if (is("uint16_t"))
        jal  is                      #  |
        beqz $v0, sized_type_int32   # -'
        li   $v0, BASE_UINT16        # -.  return BASE_UINT16;
        j    sized_type_return                       # -'
sized_type_int32:
        la   $a0, s_int32_t          # -.  if (is("int32_t"))
        jal  is                      #  |
        beqz $v0, sized_type_uint32  # -'
        li   $v0, BASE_INT32         # -.  return BASE_INT32;
        j    sized_type_return                       # -'
sized_type_uint32:
        la   $a0, s_uint32_t         # -.  if (is("uint32_t") || is("size_t"))
        jal  is                      #  |
        bnez $v0, sized_type_word    #  |
        la   $a0, s_size_t           #  |
        jal  is                      #  |
        beqz $v0, sized_type_none    # -'
sized_type_word:
        li   $v0, BASE_UINT32        # -.  return BASE_UINT32;
        j    sized_type_return                       # -'
sized_type_none:
        li   $v0, -1                 # return -1;
sized_type_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# int32_t is_type_word(void)
#
#  Is the current token the first word of a type?
#
#  SYMBOL TABLE (routine: is_type_word)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
is_type_word:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        # return sized_type() >= 0 || is("int") || is("char") ||
        jal  sized_type              # -.  (as above)
        bgez $v0, is_type_word_yes   #  |
        la   $a0, s_int              #  |
        jal  is                      #  |
        bnez $v0, is_type_word_yes   #  |
        la   $a0, s_char             #  |
        jal  is                      #  |
        bnez $v0, is_type_word_yes   # -'
        # is("unsigned") || is("long") || is("void") || is("const") ||
        la   $a0, s_unsigned         # -.  (as above)
        jal  is                      #  |
        bnez $v0, is_type_word_yes   #  |
        la   $a0, s_long             #  |
        jal  is                      #  |
        bnez $v0, is_type_word_yes   #  |
        la   $a0, s_void             #  |
        jal  is                      #  |
        bnez $v0, is_type_word_yes   #  |
        la   $a0, s_const            #  |
        jal  is                      #  |
        bnez $v0, is_type_word_yes   # -'
        la   $a0, s_signed           # -.  is("signed");
        jal  is                      #  |
        bnez $v0, is_type_word_yes   #  |
        li   $v0, 0                  #  |
        j    is_type_word_return                       # -'
is_type_word_yes:
        li   $v0, 1                  # (one of them is true)
is_type_word_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void read_type(void)
#
#  Read a type's base and the stars after it into type_base, type_depth.
#
#  SYMBOL TABLE (routine: read_type)
#
#  C variable    | memory addr | register | C type    | bytes | role / notes
#  --------------+-------------+----------+-----------+-------+----------------------------
#  unsigned_seen | -12($fp)    | —        | int32_t   |    4  | the word unsigned was read
#  (saved $ra)   | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)   | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
read_type:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           # -'  $fp = top of our frame

        sw   $zero, -12($fp)         # unsigned_seen = 0;
        li   $t0, BASE_INT32         # -.  type_base = BASE_INT32;
        sw   $t0, type_base          # -'
read_type_word:
        jal  is_type_word            # -.  while (is_type_word())
        beqz $v0, read_type_combine  # -'
        jal  sized_type              # -.  if (sized_type() >= 0)
        bltz $v0, read_type_unsigned # -'
        jal  sized_type              # -.  type_base = sized_type();
        sw   $v0, type_base          # -'
read_type_unsigned:
        la   $a0, s_unsigned         # -.  if (is("unsigned"))
        jal  is                      #  |
        beqz $v0, read_type_char     # -'
        li   $t0, 1                  # -.  unsigned_seen = 1;
        sw   $t0, -12($fp)           # -'
read_type_char:
        la   $a0, s_char             # -.  if (is("char"))
        jal  is                      #  |
        beqz $v0, read_type_void     # -'
        li   $t0, BASE_CHAR          # -.  type_base = BASE_CHAR;
        sw   $t0, type_base          # -'
read_type_void:
        la   $a0, s_void             # -.  if (is("void"))
        jal  is                      #  |
        beqz $v0, read_type_word_next # -'
        sw   $zero, type_base        # type_base = BASE_VOID;
read_type_word_next:
        jal  next                    # next();
        j    read_type_word          # (back to the loop's top)
read_type_combine:
        lw   $t0, -12($fp)           # -.  if (unsigned_seen && type_base ==
        beqz $t0, read_type_stars    #  |      BASE_CHAR)
        lw   $t0, type_base          #  |
        bne  $t0, BASE_CHAR, read_type_unsigned_int # -'
        li   $t0, BASE_UINT8         # -.  type_base = BASE_UINT8;
        sw   $t0, type_base          # -'
read_type_unsigned_int:
        # if (unsigned_seen && type_base == BASE_INT32)
        lw   $t0, type_base          # -.  (as above)
        bne  $t0, BASE_INT32, read_type_stars # -'  unsigned_seen is 1 here
        li   $t0, BASE_UINT32        # -.  type_base = BASE_UINT32;
        sw   $t0, type_base          # -'
read_type_stars:
        sw   $zero, type_depth       # type_depth = 0;
read_type_star:
        la   $a0, s_star             # -.  while (is("*") || is("const"))
        jal  is                      #  |
        bnez $v0, read_type_star_seen #  |
        la   $a0, s_const            #  |
        jal  is                      #  |
        beqz $v0, read_type_end      # -'
read_type_star_seen:
        la   $a0, s_star             # -.  if (is("*"))
        jal  is                      #  |
        beqz $v0, read_type_star_next # -'
        lw   $t0, type_depth         # -.  type_depth++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, type_depth         # -'
read_type_star_next:
        jal  next                    # next();
        j    read_type_star          # (back to the loop's top)
read_type_end:
        sw   $zero, type_is_array    # type_is_array = 0;
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void os_brk_call(void)
#
#  os_brk(address), its argument in $a0: the new end of the heap, or the
#  present one for 0. spim's syscall 9 takes a byte count to add instead, and
#  returns the old end.
#
#  SYMBOL TABLE (routine: os_brk_call)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  label[]     | -48($fp)    | —        | char[40]  |   40  | where to go when the address is 0
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
os_brk_call:
        addiu $sp, $sp, -48          # -.  prologue: build the frame
        sw   $ra, 44($sp)            #  |  -> -4($fp)
        sw   $fp, 40($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 48           # -'  $fp = top of our frame

        lw   $t0, label_number       # -.  label_number++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, label_number       # -'
        la   $a0, s_brk              # -.  make_label("brk", label_number,
        lw   $a1, label_number       #  |      "_end", label);
        la   $a2, s_end              #  |
        addiu $a3, $fp, -48          #  |
        jal  make_label              # -'
        la   $a0, s_move_t1_a0       # -.  op("move $t1, $a0");
        jal  op                      # -'
        la   $a0, s_the_end_asked_for # -.  note("the end asked for");
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_li_a0_0          # -.  emit("li $a0, 0");
        jal  emit                    # -'
        la   $a0, s_li_v0_9          # -.  op("li $v0, 9");
        jal  op                      # -'
        # note("syscall 9 = sbrk; adding 0 gives the present end");
        la   $a0, s_syscall_9_sbrk_adding_0 # -.  (as above)
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_syscall          # -.  emit("syscall");
        jal  emit                    # -'
        la   $a0, s_move_t0_v0       # -.  emit("move $t0, $v0");
        jal  emit                    # -'
        la   $a0, s_beqz_t1          # -.  op("beqz $t1, ");
        jal  op                      # -'
        addiu $a0, $fp, -48          # -.  op_text(label);
        jal  op_text                 # -'
        jal  done                    # done();
        la   $a0, s_subu_a0_t1_t0    # -.  op("subu $a0, $t1, $t0");
        jal  op                      # -'
        la   $a0, s_the_bytes_to_add # -.  note("the bytes to add");
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_li_v0_9          # -.  emit("li $v0, 9");
        jal  emit                    # -'
        la   $a0, s_syscall          # -.  emit("syscall");
        jal  emit                    # -'
        la   $a0, s_move_t0_t1       # -.  emit("move $t0, $t1");
        jal  emit                    # -'
        addiu $a0, $fp, -48          # -.  emit_label(label);
        jal  emit_label              # -'
        sw   $zero, type_base        # type_base = BASE_VOID;
        li   $t0, 1                  # -.  type_depth = 1;
        sw   $t0, type_depth         # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 48           #  |  pop the frame
        jr   $ra                     # -'


# void call(const char* name)
#
#  A call: arguments pushed left to right, popped into $a0..$a3.
#
#  SYMBOL TABLE (routine: call)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  name        | -12($fp)    | —        | const char * |    4  | parameter: the function's name
#  count       | -16($fp)    | —        | int32_t      |    4  | arguments so far
#  index       | -20($fp)    | —        | int32_t      |    4  | the argument to pop
#  function    | -24($fp)    | —        | int32_t      |    4  | its symbol, or -1
#  callee[]    | -88($fp)    | —        | char[64]     |   64  | a copy of name
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
call:
        addiu $sp, $sp, -88          # -.  prologue: build the frame
        sw   $ra, 84($sp)            #  |  -> -4($fp)
        sw   $fp, 80($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 88           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  name

        addiu $a0, $fp, -88          # -.  strcpy(callee, name);
        lw   $a1, -12($fp)           #  |
        jal  strcpy                  # -'
        sw   $zero, -16($fp)         # count = 0;
        jal  next                    # next();  the (
call_argument:
        la   $a0, s_close            # -.  while (!is(")"))
        jal  is                      #  |
        bnez $v0, call_arguments_read # -'
        jal  expression              # expression();
        jal  load                    # load();
        lw   $t0, -16($fp)           # -.  count++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -16($fp)           # -'
        la   $a0, s_comma_2          # -.  if (is(","))
        jal  is                      #  |
        beqz $v0, call_argument      # -'
        # the last argument stays in $t0
        jal  push_t0                 # push_t0();
        jal  next                    # next();
        j    call_argument           # (back to the loop's top)
call_arguments_read:
        jal  next                    # next();
        lw   $t0, -16($fp)           # -.  if (count > 4)
        ble  $t0, 4, call_last       # -'
        # fail("more than four arguments");
        la   $a0, s_more_than_four_arguments # -.  (as above)
        jal  fail                    # -'
call_last:
        lw   $t0, -16($fp)           # -.  if (count > 0)
        blez $t0, call_pop           # -'
        la   $a0, s_move_a           # -.  op("move $a");
        jal  op                      # -'
        lw   $t0, -16($fp)           # -.  op_number(count - 1);
        addiu $a0, $t0, -1           #  |
        jal  op_number               # -'
        la   $a0, s_t0_2             # -.  op_text(", $t0");
        jal  op_text                 # -'
        la   $a0, s_argument         # -.  note("argument ");
        jal  note                    # -'
        lw   $a0, -16($fp)           # -.  note_number(count);
        jal  note_number             # -'
        jal  done                    # done();
call_pop:
        lw   $t0, -16($fp)           # -.  index = count - 2;
        addiu $t0, $t0, -2           #  |
        sw   $t0, -20($fp)           # -'
call_pop_next:
        lw   $t0, -20($fp)           # -.  while (index >= 0)
        bltz $t0, call_result        # -'
        la   $a0, s_lw_a             # -.  op("lw $a");
        jal  op                      # -'
        lw   $a0, -20($fp)           # -.  op_number(index);
        jal  op_number               # -'
        la   $a0, s_0_sp             # -.  op_text(", 0($sp)");
        jal  op_text                 # -'
        la   $a0, s_argument         # -.  note("argument ");
        jal  note                    # -'
        lw   $t0, -20($fp)           # -.  note_number(index + 1);
        addiu $a0, $t0, 1            #  |
        jal  note_number             # -'
        jal  done                    # done();
        la   $a0, s_addiu_sp_sp_4_2  # -.  op("addiu $sp, $sp, 4");
        jal  op                      # -'
        la   $a0, s_pop              # -.  note("pop");
        jal  note                    # -'
        jal  done                    # done();
        lw   $t0, -20($fp)           # -.  index--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -20($fp)           # -'
        j    call_pop_next           # (back to the loop's top)
call_result:
        li   $t0, BASE_INT32         # -.  type_base = BASE_INT32;
        sw   $t0, type_base          # -'
        sw   $zero, type_depth       # type_depth = 0;
        sw   $zero, type_is_array    # type_is_array = 0;
        sw   $zero, place            # place = PLACE_VALUE;
        addiu $a0, $fp, -88          # -.  if (strcmp(callee, "print_string")
        la   $a1, s_print_string     #  |      == 0)
        jal  strcmp                  #  |
        bnez $v0, call_print_int     # -'
        la   $a0, s_li_v0_4          # -.  op("li $v0, 4");
        jal  op                      # -'
        # note("syscall 4 = print_string");
        la   $a0, s_syscall_4_print_string # -.  (as above)
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_syscall          # -.  emit("syscall");
        jal  emit                    # -'
        sw   $zero, type_base        # type_base = BASE_VOID;
        j    call_return                       # return;
call_print_int:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee, "print_int")
        la   $a1, s_print_int        #  |      == 0)
        jal  strcmp                  #  |
        bnez $v0, call_print_char    # -'
        la   $a0, s_li_v0_1          # -.  op("li $v0, 1");
        jal  op                      # -'
        la   $a0, s_syscall_1_print_int # -.  note("syscall 1 = print_int");
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_syscall          # -.  emit("syscall");
        jal  emit                    # -'
        sw   $zero, type_base        # type_base = BASE_VOID;
        j    call_return                       # return;
call_print_char:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee,
        la   $a1, s_print_char       #  |      "print_char") == 0)
        jal  strcmp                  #  |
        bnez $v0, call_read_char     # -'
        la   $a0, s_li_v0_11         # -.  op("li $v0, 11");
        jal  op                      # -'
        la   $a0, s_syscall_11_print_char # -.  note("syscall 11 = print_char");
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_syscall          # -.  emit("syscall");
        jal  emit                    # -'
        sw   $zero, type_base        # type_base = BASE_VOID;
        j    call_return                       # return;
call_read_char:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee, "read_char")
        la   $a1, s_read_char        #  |      == 0)
        jal  strcmp                  #  |
        bnez $v0, call_os_exit       # -'
        la   $a0, s_li_v0_12         # -.  op("li $v0, 12");
        jal  op                      # -'
        # note("syscall 12 = read_char (-1 at EOF)");
        la   $a0, s_syscall_12_read_char_1_at # -.  (as above)
        jal  note                    # -'
        jal  done                    # done();
        j    call_syscall            # (skip the else)
call_os_exit:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee, "os_exit")
        la   $a1, s_os_exit          #  |      == 0)
        jal  strcmp                  #  |
        bnez $v0, call_os_read       # -'
        la   $a0, s_li_v0_17         # -.  op("li $v0, 17");
        jal  op                      # -'
        # note("syscall 17 = exit2 (status in $a0)");
        la   $a0, s_syscall_17_exit2_status_in # -.  (as above)
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_syscall          # -.  emit("syscall");
        jal  emit                    # -'
        sw   $zero, type_base        # type_base = BASE_VOID;
        j    call_return                       # return;
call_os_read:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee, "os_read")
        la   $a1, s_os_read          #  |      == 0)
        jal  strcmp                  #  |
        bnez $v0, call_os_write      # -'
        la   $a0, s_li_v0_14         # -.  emit("li $v0, 14");
        jal  emit                    # -'
        j    call_syscall            # (skip the else)
call_os_write:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee, "os_write")
        la   $a1, s_os_write         #  |      == 0)
        jal  strcmp                  #  |
        bnez $v0, call_os_open       # -'
        la   $a0, s_li_v0_15         # -.  emit("li $v0, 15");
        jal  emit                    # -'
        j    call_syscall            # (skip the else)
call_os_open:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee, "os_open")
        la   $a1, s_os_open          #  |      == 0)
        jal  strcmp                  #  |
        bnez $v0, call_os_close      # -'
        la   $a0, s_li_v0_13         # -.  emit("li $v0, 13");
        jal  emit                    # -'
        j    call_syscall            # (skip the else)
call_os_close:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee, "os_close")
        la   $a1, s_os_close         #  |      == 0)
        jal  strcmp                  #  |
        bnez $v0, call_os_brk        # -'
        la   $a0, s_li_v0_16         # -.  emit("li $v0, 16");
        jal  emit                    # -'
        j    call_syscall            # (skip the else)
call_os_brk:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee, "os_brk") ==
        la   $a1, s_os_brk           #  |      0)
        jal  strcmp                  #  |
        bnez $v0, call_read_int      # -'
        jal  os_brk_call             # os_brk_call();
        j    call_return                       # return;
call_read_int:
        addiu $a0, $fp, -88          # -.  else if (strcmp(callee,
        la   $a1, s_read_int_from_stdin #  |      "read_int_from_stdin") == 0)
        jal  strcmp                  #  |
        bnez $v0, call_routine       # -'
        la   $a0, s_li_v0_5          # -.  op("li $v0, 5");
        jal  op                      # -'
        la   $a0, s_syscall_5_read_int # -.  note("syscall 5 = read_int");
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_syscall          # -.  emit("syscall");
        jal  emit                    # -'
        la   $a0, s_sw_v0_0_a0       # -.  op("sw $v0, 0($a0)");
        jal  op                      # -'
        # note("the number, through the pointer");
        la   $a0, s_the_number_through_the # -.  (as above)
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_move_t0_a3       # -.  op("move $t0, $a3");
        jal  op                      # -'
        la   $a0, s_0_or_not_0_at_EOF # -.  note("0, or not 0 at EOF");
        jal  note                    # -'
        jal  done                    # done();
        j    call_return                       # return;
call_routine:
        la   $a0, s_jal              # -.  op("jal ");
        jal  op                      # -'
        addiu $a0, $fp, -88          # -.  op_text(callee);
        jal  op_text                 # -'
        jal  done                    # done();
        la   $a0, s_move_t0_v0       # -.  emit("move $t0, $v0");
        jal  emit                    # -'
        addiu $a0, $fp, -88          # -.  function = find_symbol(callee);
        jal  find_symbol             #  |
        sw   $v0, -24($fp)           # -'
        lw   $t0, -24($fp)           # -.  if (function >= 0)
        bltz $t0, call_routine_end   # -'
        lw   $t0, -24($fp)           # -.  type_base = symbol_base[function];
        sll  $t0, $t0, 2             #  |
        lw   $t1, symbol_base($t0)   #  |
        sw   $t1, type_base          # -'
        lw   $t0, -24($fp)           # -.  type_depth = symbol_depth[function];
        sll  $t0, $t0, 2             #  |
        lw   $t1, symbol_depth($t0)  #  |
        sw   $t1, type_depth         # -'
call_routine_end:
        j    call_return                       # return;
call_syscall:
        la   $a0, s_syscall          # -.  emit("syscall");
        jal  emit                    # -'
        la   $a0, s_move_t0_v0       # -.  emit("move $t0, $v0");
        jal  emit                    # -'
call_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 88           #  |  pop the frame
        jr   $ra                     # -'


# void macro_use(int32_t macro)
#
#  A use of `#define NAME EXPRESSION`: go back to the expression in the
#  source, compile it here, and come back.
#
#  SYMBOL TABLE (routine: macro_use)
#
#  C variable     | memory addr | register | C type    | bytes | role / notes
#  ---------------+-------------+----------+-----------+-------+----------------------------
#  macro          | -12($fp)    | —        | int32_t   |    4  | parameter: the #define's symbol
#  saved_position | -16($fp)    | —        | int32_t   |    4  | where the use is
#  saved_line     | -20($fp)    | —        | int32_t   |    4  | its line
#  saved_length   | -24($fp)    | —        | int32_t   |    4  | the source's length
#  (saved $ra)    | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)    | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
macro_use:
        addiu $sp, $sp, -24          # -.  prologue: build the frame
        sw   $ra, 20($sp)            #  |  -> -4($fp)
        sw   $fp, 16($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 24           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  macro

        lw   $t0, token_start        # -.  saved_position = token_start;
        sw   $t0, -16($fp)           # -'
        lw   $t0, token_line         # -.  saved_line = token_line;
        sw   $t0, -20($fp)           # -'
        lw   $t0, source_length      # -.  saved_length = source_length;
        sw   $t0, -24($fp)           # -'
        lw   $t0, -12($fp)           # -.  position = symbol_value[macro];
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_value($t0)  #  |
        sw   $t0, position           # -'
        lw   $t0, position           # -.  source_length = position;
        sw   $t0, source_length      # -'  the expression ends with its line
macro_use_line_end:
        lw   $t0, source_length      # -.  while (source_length < saved_length
        lw   $t1, -24($fp)           #  |      && source[source_length] != '\n')
        bge  $t0, $t1, macro_use_line_found #  |
        lw   $t0, source_length      #  |
        lb   $t0, source($t0)        #  |
        beq  $t0, '\n', macro_use_line_found # -'
        lw   $t0, source_length      # -.  source_length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, source_length      # -'
        j    macro_use_line_end      # (back to the loop's top)
macro_use_line_found:
        jal  next                    # next();
        jal  expression              # expression();
        jal  load                    # load();
        lw   $t0, token              # -.  if (token != TOKEN_END)
        beqz $t0, macro_use_whole    # -'
        # fail("a #define must be one expression");
        la   $a0, s_a_define_must_be_one # -.  (as above)
        jal  fail                    # -'
macro_use_whole:
        lw   $t0, -24($fp)           # -.  source_length = saved_length;
        sw   $t0, source_length      # -'
        lw   $a0, -16($fp)           # -.  rewind_to(saved_position,
        lw   $a1, -20($fp)           #  |      saved_line);
        jal  rewind_to               # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


# void name_reference(void)
#
#  A name: a constant's value, a call, a function's address, or a variable
#  (left unloaded).
#
#  SYMBOL TABLE (routine: name_reference)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  limit       | -12($fp)    | —        | const char * |    4  | a <limits.h> constant's value, as text
#  name[]      | -76($fp)    | —        | char[64]     |   64  | the name
#  message[]   | -172($fp)   | —        | char[96]     |   96  | "undeclared name ", then the name
#  index       | -176($fp)   | —        | int32_t      |    4  | its symbol, or -1
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
name_reference:
        addiu $sp, $sp, -176         # -.  prologue: build the frame
        sw   $ra, 172($sp)           #  |  -> -4($fp)
        sw   $fp, 168($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 176          # -'  $fp = top of our frame

        addiu $a0, $fp, -76          # -.  strcpy(name, token_text);
        la   $a1, token_text         #  |
        jal  strcpy                  # -'
        jal  next                    # next();
        la   $a0, s_open             # -.  if (is("("))
        jal  is                      #  |
        beqz $v0, name_reference_limits # -'
        addiu $a0, $fp, -76          # -.  call(name);
        jal  call                    # -'
        j    name_reference_return                       # return;
name_reference_limits:
        la   $t0, s_empty            # -.  limit = "";
        sw   $t0, -12($fp)           # -'
        addiu $a0, $fp, -76          # -.  if (strcmp(name, "CHAR_MIN") == 0)
        la   $a1, s_CHAR_MIN         #  |
        jal  strcmp                  #  |
        bnez $v0, name_reference_char_max # -'
        la   $t0, s_128              # -.  limit = "-128";
        sw   $t0, -12($fp)           # -'
name_reference_char_max:
        addiu $a0, $fp, -76          # -.  if (strcmp(name, "CHAR_MAX") == 0)
        la   $a1, s_CHAR_MAX         #  |
        jal  strcmp                  #  |
        bnez $v0, name_reference_int_min # -'
        la   $t0, s_127              # -.  limit = "127";
        sw   $t0, -12($fp)           # -'
name_reference_int_min:
        addiu $a0, $fp, -76          # -.  if (strcmp(name, "INT_MIN") == 0 ||
        la   $a1, s_INT_MIN          #  |      strcmp(name, "INT32_MIN") == 0)
        jal  strcmp                  #  |
        beqz $v0, name_reference_int_min_seen #  |
        addiu $a0, $fp, -76          #  |
        la   $a1, s_INT32_MIN        #  |
        jal  strcmp                  #  |
        bnez $v0, name_reference_int_max # -'
name_reference_int_min_seen:
        la   $t0, s_2147483648       # -.  limit = "-2147483648";
        sw   $t0, -12($fp)           # -'
name_reference_int_max:
        addiu $a0, $fp, -76          # -.  if (strcmp(name, "INT_MAX") == 0 ||
        la   $a1, s_INT_MAX          #  |      strcmp(name, "INT32_MAX") == 0)
        jal  strcmp                  #  |
        beqz $v0, name_reference_int_max_seen #  |
        addiu $a0, $fp, -76          #  |
        la   $a1, s_INT32_MAX        #  |
        jal  strcmp                  #  |
        bnez $v0, name_reference_limit # -'
name_reference_int_max_seen:
        la   $t0, s_2147483647       # -.  limit = "2147483647";
        sw   $t0, -12($fp)           # -'
name_reference_limit:
        lw   $t0, -12($fp)           # -.  if (limit[0] != 0)
        lb   $t0, 0($t0)             #  |
        beqz $t0, name_reference_find # -'
        la   $a0, s_li_t0            # -.  op("li $t0, ");
        jal  op                      # -'
        lw   $a0, -12($fp)           # -.  op_text(limit);
        jal  op_text                 # -'
        addiu $a0, $fp, -76          # -.  note(name);
        jal  note                    # -'
        jal  done                    # done();
        sw   $zero, place            # place = PLACE_VALUE;
        li   $t0, BASE_INT32         # -.  type_base = BASE_INT32;
        sw   $t0, type_base          # -'
        sw   $zero, type_depth       # type_depth = 0;
        sw   $zero, type_is_array    # type_is_array = 0;
        j    name_reference_return                       # return;
name_reference_find:
        addiu $a0, $fp, -76          # -.  index = find_symbol(name);
        jal  find_symbol             #  |
        sw   $v0, -176($fp)          # -'
        lw   $t0, -176($fp)          # -.  if (index < 0)
        bgez $t0, name_reference_macro # -'
        addiu $a0, $fp, -172         # -.  strcpy(message, "undeclared name ");
        la   $a1, s_undeclared_name  #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -172         # -.  strcpy(&message[strlen(message)],
        jal  strlen                  #  |      name);
        addiu $t0, $fp, -172         #  |
        addu $a0, $t0, $v0           #  |  &message[strlen(message)]
        addiu $a1, $fp, -76          #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -172         # -.  fail(message);
        jal  fail                    # -'
name_reference_macro:
        lw   $t0, -176($fp)          # -.  if (symbol_kind[index] ==
        sll  $t0, $t0, 2             #  |      SYMBOL_MACRO)
        lw   $t0, symbol_kind($t0)   #  |
        bne  $t0, SYMBOL_MACRO, name_reference_function # -'
        lw   $a0, -176($fp)          # -.  macro_use(index);
        jal  macro_use               # -'
        j    name_reference_return                       # return;
name_reference_function:
        lw   $t0, -176($fp)          # -.  if (symbol_kind[index] ==
        sll  $t0, $t0, 2             #  |      SYMBOL_FUNCTION)
        lw   $t0, symbol_kind($t0)   #  |
        bne  $t0, SYMBOL_FUNCTION, name_reference_constant # -'
        la   $a0, s_la_t0            # -.  op("la $t0, ");
        jal  op                      # -'
        addiu $a0, $fp, -76          # -.  op_text(name);
        jal  op_text                 # -'
        la   $a0, s_the_function_s_address # -.  note("the function's address");
        jal  note                    # -'
        jal  done                    # done();
        sw   $zero, place            # place = PLACE_VALUE;
        sw   $zero, type_base        # type_base = BASE_VOID;
        li   $t0, 1                  # -.  type_depth = 1;
        sw   $t0, type_depth         # -'
        sw   $zero, type_is_array    # type_is_array = 0;
        j    name_reference_return                       # return;
name_reference_constant:
        lw   $t0, -176($fp)          # -.  if (symbol_kind[index] ==
        sll  $t0, $t0, 2             #  |      SYMBOL_CONSTANT)
        lw   $t0, symbol_kind($t0)   #  |
        bne  $t0, SYMBOL_CONSTANT, name_reference_variable # -'
        la   $a0, s_li_t0            # -.  op("li $t0, ");
        jal  op                      # -'
        lw   $t0, -176($fp)          # -.  op_number(symbol_value[index]);
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_value($t0)  #  |
        jal  op_number               # -'
        addiu $a0, $fp, -76          # -.  note(name);
        jal  note                    # -'
        jal  done                    # done();
        sw   $zero, place            # place = PLACE_VALUE;
        li   $t0, BASE_INT32         # -.  type_base = BASE_INT32;
        sw   $t0, type_base          # -'
        sw   $zero, type_depth       # type_depth = 0;
        sw   $zero, type_is_array    # type_is_array = 0;
        j    name_reference_return                       # return;
name_reference_variable:
        li   $t0, PLACE_GLOBAL       # -.  place = PLACE_GLOBAL;
        sw   $t0, place              # -'
        lw   $t0, -176($fp)          # -.  if (symbol_kind[index] ==
        sll  $t0, $t0, 2             #  |      SYMBOL_LOCAL)
        lw   $t0, symbol_kind($t0)   #  |
        bne  $t0, SYMBOL_LOCAL, name_reference_type # -'
        li   $t0, PLACE_LOCAL        # -.  place = PLACE_LOCAL;
        sw   $t0, place              # -'
name_reference_type:
        lw   $t0, -176($fp)          # -.  place_symbol = index;
        sw   $t0, place_symbol       # -'
        lw   $t0, -176($fp)          # -.  type_base = symbol_base[index];
        sll  $t0, $t0, 2             #  |
        lw   $t1, symbol_base($t0)   #  |
        sw   $t1, type_base          # -'
        lw   $t0, -176($fp)          # -.  type_depth = symbol_depth[index];
        sll  $t0, $t0, 2             #  |
        lw   $t1, symbol_depth($t0)  #  |
        sw   $t1, type_depth         # -'
        # type_is_array = symbol_count_of[index] > 0;
        lw   $t0, -176($fp)          # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $t1, symbol_count_of($t0) #  |
        sgt  $t1, $t1, $zero         #  |
        sw   $t1, type_is_array      # -'
name_reference_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 176          #  |  pop the frame
        jr   $ra                     # -'


# void primary(void)
#
#  primary: a literal, a name, or ( expression ).
#
#  SYMBOL TABLE (routine: primary)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
primary:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        lw   $t0, token              # -.  if (token == TOKEN_NUMBER || token
        beq  $t0, TOKEN_NUMBER, primary_number #  |      == TOKEN_CHARACTER)
        lw   $t0, token              #  |
        bne  $t0, TOKEN_CHARACTER, primary_string # -'
primary_number:
        la   $a0, s_li_t0            # -.  op("li $t0, ");
        jal  op                      # -'
        lw   $a0, token_value        # -.  op_number(token_value);
        jal  op_number               # -'
        jal  done                    # done();
        jal  next                    # next();
        sw   $zero, place            # place = PLACE_VALUE;
        li   $t0, BASE_INT32         # -.  type_base = BASE_INT32;
        sw   $t0, type_base          # -'
        sw   $zero, type_depth       # type_depth = 0;
        sw   $zero, type_is_array    # type_is_array = 0;
        j    primary_end             # (skip the else)
primary_string:
        lw   $t0, token              # -.  else if (token == TOKEN_STRING)
        bne  $t0, TOKEN_STRING, primary_word # -'
        jal  string_literal          # string_literal();
        jal  next                    # next();
        j    primary_end             # (skip the else)
primary_word:
        lw   $t0, token              # -.  else if (token == TOKEN_WORD)
        bne  $t0, TOKEN_WORD, primary_parenthesis # -'
        jal  name_reference          # name_reference();
        j    primary_end             # (skip the else)
primary_parenthesis:
        la   $a0, s_open             # -.  else if (is("("))
        jal  is                      #  |
        beqz $v0, primary_none       # -'
        jal  next                    # next();
        jal  expression              # expression();
        la   $a0, s_close            # -.  expect(")");
        jal  expect                  # -'
        j    primary_end             # (skip the else)
primary_none:
        la   $a0, s_expected_an_expression # -.  fail("expected an expression");
        jal  fail                    # -'
primary_end:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# int32_t element_shift(int32_t base, int32_t depth)
#
#  How far to shift left to multiply by the size of the element that a pointer
#  of this type points at: 0 for 1 byte, 1 for 2, 2 for 4.
#
#  SYMBOL TABLE (routine: element_shift)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  base        | -12($fp)    | —        | int32_t   |    4  | parameter: the pointer's base type
#  depth       | -16($fp)    | —        | int32_t   |    4  | parameter: the pointer's depth
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
element_shift:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  base
        sw   $a1, -16($fp)           # -'  depth

        lw   $a0, -12($fp)           # -.  return element_size(base, depth) / 2;
        lw   $a1, -16($fp)           #  |
        jal  element_size            #  |
        sra  $v0, $v0, 1             # -'  1, 2 or 4, so a shift halves it
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# void scale_index(const char* index_register, int32_t base, int32_t depth)
#
#  Multiply the index in a register by the size of that element.
#
#  SYMBOL TABLE (routine: scale_index)
#
#  C variable     | memory addr | register | C type       | bytes | role / notes
#  ---------------+-------------+----------+--------------+-------+----------------------------
#  index_register | -12($fp)    | —        | const char * |    4  | parameter: "$t0" or "$t1"
#  base           | -16($fp)    | —        | int32_t      |    4  | parameter: the pointer's base type
#  depth          | -20($fp)    | —        | int32_t      |    4  | parameter: the pointer's depth
#  (saved $ra)    | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp)    | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
scale_index:
        addiu $sp, $sp, -20          # -.  prologue: build the frame
        sw   $ra, 16($sp)            #  |  -> -4($fp)
        sw   $fp, 12($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 20           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  index_register
        sw   $a1, -16($fp)           #  |  base
        sw   $a2, -20($fp)           # -'  depth

        lw   $a0, -16($fp)           # -.  if (element_shift(base, depth) == 0)
        lw   $a1, -20($fp)           #  |
        jal  element_shift           #  |
        bnez $v0, scale_index_scale  # -'
        j    scale_index_return                       # return;
scale_index_scale:
        la   $a0, s_sll              # -.  op("sll ");
        jal  op                      # -'
        lw   $a0, -12($fp)           # -.  op_text(index_register);
        jal  op_text                 # -'
        la   $a0, s_comma            # -.  op_text(", ");
        jal  op_text                 # -'
        lw   $a0, -12($fp)           # -.  op_text(index_register);
        jal  op_text                 # -'
        la   $a0, s_comma            # -.  op_text(", ");
        jal  op_text                 # -'
        lw   $a0, -16($fp)           # -.  op_number(element_shift(base,
        lw   $a1, -20($fp)           #  |      depth));
        jal  element_shift           #  |
        move $a0, $v0                #  |
        jal  op_number               # -'
        la   $a0, s_index            # -.  note("index * ");
        jal  note                    # -'
        lw   $a0, -16($fp)           # -.  note_number(element_size(base,
        lw   $a1, -20($fp)           #  |      depth));
        jal  element_size            #  |
        move $a0, $v0                #  |
        jal  note_number             # -'
        jal  done                    # done();
scale_index_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 20           #  |  pop the frame
        jr   $ra                     # -'


# void postfix(void)
#
#  postfix: primary, then any number of [index].
#
#  SYMBOL TABLE (routine: postfix)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  base        | -12($fp)    | —        | int32_t   |    4  | the element's base type
#  depth       | -16($fp)    | —        | int32_t   |    4  | the pointer's depth
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
postfix:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           # -'  $fp = top of our frame

        jal  primary                 # primary();
postfix_index:
        la   $a0, s_open_bracket     # -.  while (is("["))
        jal  is                      #  |
        beqz $v0, postfix_end        # -'
        jal  next                    # next();
        # the array's address, or the pointer's value
        jal  load                    # load();
        lw   $t0, type_base          # -.  base = type_base;
        sw   $t0, -12($fp)           # -'
        lw   $t0, type_depth         # -.  depth = type_depth;
        sw   $t0, -16($fp)           # -'
        jal  push_t0                 # push_t0();
        jal  expression              # expression();
        jal  load                    # load();
        lw   $t0, -16($fp)           # -.  if (depth > 0)
        blez $t0, postfix_swapped    # -'
        la   $a0, s_t0_3             # -.  scale_index("$t0", base, depth);
        lw   $a1, -12($fp)           #  |
        lw   $a2, -16($fp)           #  |
        jal  scale_index             # -'
        jal  pop_t1                  # pop_t1();
        j    postfix_add             # (skip the else)
postfix_swapped:
        lw   $t0, type_base          # -.  base = type_base;
        sw   $t0, -12($fp)           # -'  2[a] is a[2]
        lw   $t0, type_depth         # -.  depth = type_depth;
        sw   $t0, -16($fp)           # -'
        lw   $t0, -16($fp)           # -.  if (depth == 0)
        bnez $t0, postfix_pointer    # -'
        # fail("* and [] need a pointer or an array");
        la   $a0, s_and_need_a_pointer_or_an # -.  (as above)
        jal  fail                    # -'
postfix_pointer:
        jal  pop_t1                  # pop_t1();
        la   $a0, s_t1               # -.  scale_index("$t1", base, depth);
        lw   $a1, -12($fp)           #  |
        lw   $a2, -16($fp)           #  |
        jal  scale_index             # -'
postfix_add:
        la   $a0, s_addu_t0_t1_t0    # -.  op("addu $t0, $t1, $t0");
        jal  op                      # -'
        la   $a0, s_address_of_the_element # -.  note("address of the element");
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_close_bracket    # -.  expect("]");
        jal  expect                  # -'
        li   $t0, PLACE_ADDRESS      # -.  place = PLACE_ADDRESS;
        sw   $t0, place              # -'
        lw   $t0, -12($fp)           # -.  type_base = base;
        sw   $t0, type_base          # -'
        lw   $t0, -16($fp)           # -.  type_depth = depth - 1;
        addiu $t0, $t0, -1           #  |
        sw   $t0, type_depth         # -'
        sw   $zero, type_is_array    # type_is_array = 0;
        j    postfix_index           # (back to the loop's top)
postfix_end:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# void narrow(int32_t base, int32_t depth)
#
#  Make the value in $t0 one that the type holds: keep its low byte or two,
#  and extend them.
#
#  SYMBOL TABLE (routine: narrow)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  base        | -12($fp)    | —        | int32_t   |    4  | parameter: the type to fit
#  depth       | -16($fp)    | —        | int32_t   |    4  | parameter: its pointer depth
#  bits        | -20($fp)    | —        | int32_t   |    4  | bits to shift away
#  type[]      | -52($fp)    | —        | char[32]  |   32  | the type's name
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
narrow:
        addiu $sp, $sp, -52          # -.  prologue: build the frame
        sw   $ra, 48($sp)            #  |  -> -4($fp)
        sw   $fp, 44($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 52           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  base
        sw   $a1, -16($fp)           # -'  depth

        lw   $t0, -16($fp)           # -.  if (depth > 0 || base == BASE_VOID
        bgtz $t0, narrow_fits        #  |      || base_size(base) == 4)
        lw   $t0, -12($fp)           #  |
        beqz $t0, narrow_fits        #  |
        lw   $a0, -12($fp)           #  |
        jal  base_size               #  |
        bne  $v0, 4, narrow_narrow   # -'
narrow_fits:
        j    narrow_return                       # return;
narrow_narrow:
        lw   $a0, -12($fp)           # -.  type_name(base, 0, 0, type);
        li   $a1, 0                  #  |
        li   $a2, 0                  #  |
        addiu $a3, $fp, -52          #  |
        jal  type_name               # -'
        lw   $a0, -12($fp)           # -.  bits = 32 - 8 * base_size(base);
        jal  base_size               #  |
        sll  $t0, $v0, 3             #  |
        li   $t1, 32                 #  |
        subu $t0, $t1, $t0           #  |
        sw   $t0, -20($fp)           # -'
        lw   $t0, -12($fp)           # -.  if (base == BASE_UINT8)
        bne  $t0, BASE_UINT8, narrow_half # -'
        la   $a0, s_andi_t0_t0_255   # -.  op("andi $t0, $t0, 255");
        jal  op                      # -'
        la   $a0, s_keep_the_low_byte # -.  note("keep the low byte: ");
        jal  note                    # -'
        j    narrow_end              # (skip the else)
narrow_half:
        lw   $t0, -12($fp)           # -.  else if (base == BASE_UINT16)
        bne  $t0, BASE_UINT16, narrow_signed # -'
        la   $a0, s_andi_t0_t0_65535 # -.  op("andi $t0, $t0, 65535");
        jal  op                      # -'
        # note("keep the low two bytes: ");
        la   $a0, s_keep_the_low_two_bytes # -.  (as above)
        jal  note                    # -'
        j    narrow_end              # (skip the else)
narrow_signed:
        la   $a0, s_sll_t0_t0        # -.  op("sll $t0, $t0, ");
        jal  op                      # -'
        lw   $a0, -20($fp)           # -.  op_number(bits);
        jal  op_number               # -'
        jal  done                    # done();
        la   $a0, s_sra_t0_t0        # -.  op("sra $t0, $t0, ");
        jal  op                      # -'
        lw   $a0, -20($fp)           # -.  op_number(bits);
        jal  op_number               # -'
        # note("keep the low bytes, with their sign: ");
        la   $a0, s_keep_the_low_bytes_with # -.  (as above)
        jal  note                    # -'
narrow_end:
        addiu $a0, $fp, -52          # -.  note(type);
        jal  note                    # -'
        jal  done                    # done();
narrow_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 52           #  |  pop the frame
        jr   $ra                     # -'


# void unary(void)
#
#  unary: - ! ~ * & (type) sizeof, then postfix.
#
#  SYMBOL TABLE (routine: unary)
#
#  C variable     | memory addr | register | C type    | bytes | role / notes
#  ---------------+-------------+----------+-----------+-------+----------------------------
#  saved_position | -12($fp)    | —        | int32_t   |    4  | where the ( is
#  saved_line     | -16($fp)    | —        | int32_t   |    4  | its line
#  index          | -20($fp)    | —        | int32_t   |    4  | a symbol, or sizeof's answer
#  cast_base      | -24($fp)    | —        | int32_t   |    4  | a cast's base type
#  cast_depth     | -28($fp)    | —        | int32_t   |    4  | a cast's pointer depth
#  (saved $ra)    | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)    | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
unary:
        addiu $sp, $sp, -28          # -.  prologue: build the frame
        sw   $ra, 24($sp)            #  |  -> -4($fp)
        sw   $fp, 20($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 28           # -'  $fp = top of our frame

        la   $a0, s_minus            # -.  if (is("-") || is("!") ||
        jal  is                      #  |      is("~")), then which one
        beqz $v0, unary_not          # -'
        jal  next                    # next();
        jal  unary                   # unary();
        jal  load                    # load();
        la   $a0, s_negu_t0_t0       # -.  emit("negu $t0, $t0");
        jal  emit                    # -'
        j    unary_return                       # return;
unary_not:
        la   $a0, s_not              # -.  else if (is("!"))
        jal  is                      #  |
        beqz $v0, unary_complement   # -'
        jal  next                    # next();
        jal  unary                   # unary();
        jal  load                    # load();
        la   $a0, s_seq_t0_t0_zero   # -.  emit("seq $t0, $t0, $zero");
        jal  emit                    # -'
        li   $t0, BASE_INT32         # -.  type_base = BASE_INT32;
        sw   $t0, type_base          # -'
        sw   $zero, type_depth       # type_depth = 0;
        j    unary_return                       # return;
unary_complement:
        la   $a0, s_tilde            # -.  else if (is("~"))
        jal  is                      #  |
        beqz $v0, unary_dereference  # -'
        jal  next                    # next();
        jal  unary                   # unary();
        jal  load                    # load();
        la   $a0, s_not_t0_t0        # -.  emit("not $t0, $t0");
        jal  emit                    # -'
        j    unary_return                       # return;
unary_dereference:
        la   $a0, s_star             # -.  if (is("*"))
        jal  is                      #  |
        beqz $v0, unary_address_of   # -'
        jal  next                    # next();
        jal  unary                   # unary();
        jal  load                    # load();
        lw   $t0, type_depth         # -.  if (type_depth == 0)
        bnez $t0, unary_pointer      # -'
        # fail("* and [] need a pointer or an array");
        la   $a0, s_and_need_a_pointer_or_an # -.  (as above)
        jal  fail                    # -'
unary_pointer:
        li   $t0, PLACE_ADDRESS      # -.  place = PLACE_ADDRESS;
        sw   $t0, place              # -'
        lw   $t0, type_depth         # -.  type_depth--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, type_depth         # -'
        j    unary_return                       # return;
unary_address_of:
        la   $a0, s_and              # -.  if (is("&"))
        jal  is                      #  |
        beqz $v0, unary_sizeof       # -'
        jal  next                    # next();
        jal  unary                   # unary();
        lw   $t0, place              # -.  if (place == PLACE_LOCAL)
        bne  $t0, PLACE_LOCAL, unary_address_global # -'
        la   $a0, s_addiu_t0_fp      # -.  op("addiu $t0, $fp, ");
        jal  op                      # -'
        # op_number(symbol_value[place_symbol]);
        lw   $t0, place_symbol       # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_value($t0)  #  |
        jal  op_number               # -'
        la   $a0, s_and              # -.  note("&");
        jal  note                    # -'
        # note(&names[symbol_name[place_symbol]]);
        lw   $t0, place_symbol       # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a0, $t0                #  |
        jal  note                    # -'
        jal  done                    # done();
        j    unary_address_done      # (skip the else)
unary_address_global:
        lw   $t0, place              # -.  else if (place == PLACE_GLOBAL)
        bne  $t0, PLACE_GLOBAL, unary_address_other # -'
        la   $a0, s_la_t0            # -.  op("la $t0, ");
        jal  op                      # -'
        # op_text(&names[symbol_name[place_symbol]]);
        lw   $t0, place_symbol       # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a0, $t0                #  |
        jal  op_text                 # -'
        jal  done                    # done();
        j    unary_address_done      # (skip the else)
unary_address_other:
        lw   $t0, place              # -.  else if (place != PLACE_ADDRESS)
        beq  $t0, PLACE_ADDRESS, unary_address_done # -'
        la   $a0, s_needs_a_variable # -.  fail("& needs a variable");
        jal  fail                    # -'
unary_address_done:
        sw   $zero, place            # place = PLACE_VALUE;
        lw   $t0, type_is_array      # -.  if (type_is_array)
        beqz $t0, unary_address_type # -'
        sw   $zero, type_is_array    # type_is_array = 0;
unary_address_type:
        lw   $t0, type_depth         # -.  type_depth++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, type_depth         # -'
        j    unary_return                       # return;
unary_sizeof:
        la   $a0, s_sizeof           # -.  if (is("sizeof"))
        jal  is                      #  |
        beqz $v0, unary_cast         # -'
        jal  next                    # next();
        lw   $t0, token_start        # -.  saved_position = token_start;
        sw   $t0, -12($fp)           # -'
        la   $a0, s_open             # -.  if (is("("))
        jal  is                      #  |
        beqz $v0, unary_sizeof_what  # -'
        jal  next                    # next();
unary_sizeof_what:
        jal  is_type_word            # -.  if (is_type_word())
        beqz $v0, unary_sizeof_name  # -'
        jal  read_type               # read_type();
        lw   $a0, type_base          # -.  index = element_size(type_base,
        lw   $a1, type_depth         #  |      type_depth + 1);
        addiu $a1, $a1, 1            #  |
        jal  element_size            #  |
        sw   $v0, -20($fp)           # -'
        j    unary_sizeof_close      # (skip the else)
unary_sizeof_name:
        la   $a0, token_text         # -.  index = find_symbol(token_text);
        jal  find_symbol             #  |
        sw   $v0, -20($fp)           # -'
        lw   $t0, -20($fp)           # -.  if (index < 0)
        bgez $t0, unary_sizeof_found # -'
        # fail("sizeof needs a declared name or a type");
        la   $a0, s_sizeof_needs_a_declared # -.  (as above)
        jal  fail                    # -'
unary_sizeof_found:
        jal  next                    # next();
        la   $a0, s_open_bracket     # -.  if (is("["))
        jal  is                      #  |
        beqz $v0, unary_sizeof_whole # -'
        # one element: its index is not evaluated
        jal  next                    # next();
        lw   $t0, token              # -.  if (token != TOKEN_NUMBER)
        beq  $t0, TOKEN_NUMBER, unary_sizeof_number # -'
        # fail("sizeof name[N] needs a number for N");
        la   $a0, s_sizeof_name_N_needs_a # -.  (as above)
        jal  fail                    # -'
unary_sizeof_number:
        jal  next                    # next();
        la   $a0, s_close_bracket    # -.  expect("]");
        jal  expect                  # -'
        # index = element_size(symbol_base[index], symbol_depth[index] + 1);
        lw   $t0, -20($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_base($t0)   #  |
        lw   $a1, symbol_depth($t0)  #  |
        addiu $a1, $a1, 1            #  |
        jal  element_size            #  |
        sw   $v0, -20($fp)           # -'
        j    unary_sizeof_close      # (skip the else)
unary_sizeof_whole:
        lw   $a0, -20($fp)           # -.  index = symbol_bytes(index);
        jal  symbol_bytes            #  |
        sw   $v0, -20($fp)           # -'
unary_sizeof_close:
        lw   $t0, -12($fp)           # -.  if (source[saved_position] == '(')
        lb   $t0, source($t0)        #  |
        bne  $t0, '(', unary_sizeof_value # -'
        la   $a0, s_close            # -.  expect(")");
        jal  expect                  # -'
unary_sizeof_value:
        la   $a0, s_li_t0            # -.  op("li $t0, ");
        jal  op                      # -'
        lw   $a0, -20($fp)           # -.  op_number(index);
        jal  op_number               # -'
        la   $a0, s_sizeof           # -.  note("sizeof");
        jal  note                    # -'
        jal  done                    # done();
        sw   $zero, place            # place = PLACE_VALUE;
        li   $t0, BASE_UINT32        # -.  type_base = BASE_UINT32;
        sw   $t0, type_base          # -'
        sw   $zero, type_depth       # type_depth = 0;
        sw   $zero, type_is_array    # type_is_array = 0;
        j    unary_return                       # return;
unary_cast:
        la   $a0, s_open             # -.  if (is("("))
        jal  is                      #  |
        beqz $v0, unary_postfix      # -'
        lw   $t0, token_start        # -.  saved_position = token_start;
        sw   $t0, -12($fp)           # -'
        lw   $t0, token_line         # -.  saved_line = token_line;
        sw   $t0, -16($fp)           # -'
        jal  next                    # next();
        jal  is_type_word            # -.  if (is_type_word())
        beqz $v0, unary_not_a_cast   # -'
        jal  read_type               # read_type();
        lw   $t0, type_base          # -.  cast_base = type_base;
        sw   $t0, -24($fp)           # -'
        lw   $t0, type_depth         # -.  cast_depth = type_depth;
        sw   $t0, -28($fp)           # -'
        la   $a0, s_close            # -.  expect(")");
        jal  expect                  # -'
        jal  unary                   # unary();
        lw   $t0, -24($fp)           # -.  if (cast_base == BASE_VOID &&
        bnez $t0, unary_cast_value   #  |      cast_depth == 0)
        lw   $t0, -28($fp)           #  |
        bnez $t0, unary_cast_value   # -'
        # (void)name: nothing to evaluate
        sw   $zero, place            # place = PLACE_VALUE;
        sw   $zero, type_base        # type_base = BASE_VOID;
        j    unary_return                       # return;
unary_cast_value:
        jal  load                    # load();
        lw   $a0, -24($fp)           # -.  narrow(cast_base, cast_depth);
        lw   $a1, -28($fp)           #  |
        jal  narrow                  # -'
        lw   $t0, -24($fp)           # -.  type_base = cast_base;
        sw   $t0, type_base          # -'
        lw   $t0, -28($fp)           # -.  type_depth = cast_depth;
        sw   $t0, type_depth         # -'
        j    unary_return                       # return;
unary_not_a_cast:
        lw   $a0, -12($fp)           # -.  rewind_to(saved_position,
        lw   $a1, -16($fp)           #  |      saved_line);
        jal  rewind_to               # -'
unary_postfix:
        jal  postfix                 # postfix();
unary_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 28           #  |  pop the frame
        jr   $ra                     # -'


# int32_t is_unsigned_type(void)
#
#  Is the parsed value unsigned (for /, %, >>, and the comparisons)?
#
#  SYMBOL TABLE (routine: is_unsigned_type)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $fp) | -4($fp)     | —        | frame ptr |    4  | caller's frame pointer
is_unsigned_type:
        addiu $sp, $sp, -4           # -.  prologue: build the frame
        sw   $fp, 0($sp)             #  |  -> -4($fp)
        addiu $fp, $sp, 4            # -'  $fp = top of our frame

        # return type_depth > 0 || type_base == BASE_UINT32;
        lw   $t0, type_depth         # -.  (as above)
        sgt  $t0, $t0, $zero         #  |
        lw   $t1, type_base          #  |
        seq  $t1, $t1, BASE_UINT32   #  |
        or   $v0, $t0, $t1           # -'
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 4            #  |  pop the frame
        jr   $ra                     # -'


# void binary_op(const char* symbol, int32_t both_unsigned)
#
#  Emit "OP $t0, $t1, $t0" for a binary operator, $t1 the left operand.
#
#  SYMBOL TABLE (routine: binary_op)
#
#  C variable    | memory addr | register | C type       | bytes | role / notes
#  --------------+-------------+----------+--------------+-------+----------------------------
#  symbol        | -12($fp)    | —        | const char * |    4  | parameter: the C operator
#  both_unsigned | -16($fp)    | —        | int32_t      |    4  | parameter: use the unsigned instructions
#  mnemonic      | -20($fp)    | —        | const char * |    4  | the instruction's name
#  (saved $ra)   | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp)   | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
binary_op:
        addiu $sp, $sp, -20          # -.  prologue: build the frame
        sw   $ra, 16($sp)            #  |  -> -4($fp)
        sw   $fp, 12($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 20           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  symbol
        sw   $a1, -16($fp)           # -'  both_unsigned

        la   $t0, s_empty            # -.  mnemonic = "";
        sw   $t0, -20($fp)           # -'
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "+") == 0)
        la   $a1, s_plus             #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_minus    # -'
        la   $t0, s_addu             # -.  mnemonic = "addu";
        sw   $t0, -20($fp)           # -'
binary_op_minus:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "-") == 0)
        la   $a1, s_minus            #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_star     # -'
        la   $t0, s_subu             # -.  mnemonic = "subu";
        sw   $t0, -20($fp)           # -'
binary_op_star:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "*") == 0)
        la   $a1, s_star             #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_slash    # -'
        la   $t0, s_mul              # -.  mnemonic = "mul";
        sw   $t0, -20($fp)           # -'
binary_op_slash:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "/") == 0)
        la   $a1, s_slash            #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_percent  # -'
        la   $t0, s_div              # -.  mnemonic = "div";
        sw   $t0, -20($fp)           # -'
binary_op_percent:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "%") == 0)
        la   $a1, s_percent          #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_and      # -'
        la   $t0, s_rem              # -.  mnemonic = "rem";
        sw   $t0, -20($fp)           # -'
binary_op_and:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "&") == 0)
        la   $a1, s_and              #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_or       # -'
        la   $t0, s_and_2            # -.  mnemonic = "and";
        sw   $t0, -20($fp)           # -'
binary_op_or:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "|") == 0)
        la   $a1, s_bar              #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_xor      # -'
        la   $t0, s_or               # -.  mnemonic = "or";
        sw   $t0, -20($fp)           # -'
binary_op_xor:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "^") == 0)
        la   $a1, s_caret            #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_shift_left # -'
        la   $t0, s_xor              # -.  mnemonic = "xor";
        sw   $t0, -20($fp)           # -'
binary_op_shift_left:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "<<") == 0)
        la   $a1, s_less_less        #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_shift_right # -'
        la   $t0, s_sllv             # -.  mnemonic = "sllv";
        sw   $t0, -20($fp)           # -'
binary_op_shift_right:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, ">>") == 0)
        la   $a1, s_greater_greater  #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_equal    # -'
        la   $t0, s_srav             # -.  mnemonic = "srav";
        sw   $t0, -20($fp)           # -'
binary_op_equal:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "==") == 0)
        la   $a1, s_equal_equal      #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_not_equal # -'
        la   $t0, s_seq              # -.  mnemonic = "seq";
        sw   $t0, -20($fp)           # -'
binary_op_not_equal:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "!=") == 0)
        la   $a1, s_not_equal        #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_less     # -'
        la   $t0, s_sne              # -.  mnemonic = "sne";
        sw   $t0, -20($fp)           # -'
binary_op_less:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "<") == 0)
        la   $a1, s_less             #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_less_equal # -'
        la   $t0, s_slt              # -.  mnemonic = "slt";
        sw   $t0, -20($fp)           # -'
binary_op_less_equal:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "<=") == 0)
        la   $a1, s_less_equal       #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_greater  # -'
        la   $t0, s_sle              # -.  mnemonic = "sle";
        sw   $t0, -20($fp)           # -'
binary_op_greater:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, ">") == 0)
        la   $a1, s_greater          #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_greater_equal # -'
        la   $t0, s_sgt              # -.  mnemonic = "sgt";
        sw   $t0, -20($fp)           # -'
binary_op_greater_equal:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, ">=") == 0)
        la   $a1, s_greater_equal    #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_unsigned # -'
        la   $t0, s_sge              # -.  mnemonic = "sge";
        sw   $t0, -20($fp)           # -'
binary_op_unsigned:
        lw   $t0, -16($fp)           # -.  if (both_unsigned)
        beqz $t0, binary_op_write    # -'
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "/") == 0)
        la   $a1, s_slash            #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_u_percent # -'
        la   $t0, s_divu             # -.  mnemonic = "divu";
        sw   $t0, -20($fp)           # -'
binary_op_u_percent:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "%") == 0)
        la   $a1, s_percent          #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_u_shift_right # -'
        la   $t0, s_remu             # -.  mnemonic = "remu";
        sw   $t0, -20($fp)           # -'
binary_op_u_shift_right:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, ">>") == 0)
        la   $a1, s_greater_greater  #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_u_less   # -'
        la   $t0, s_srlv             # -.  mnemonic = "srlv";
        sw   $t0, -20($fp)           # -'
binary_op_u_less:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "<") == 0)
        la   $a1, s_less             #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_u_less_equal # -'
        la   $t0, s_sltu             # -.  mnemonic = "sltu";
        sw   $t0, -20($fp)           # -'
binary_op_u_less_equal:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, "<=") == 0)
        la   $a1, s_less_equal       #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_u_greater # -'
        la   $t0, s_sleu             # -.  mnemonic = "sleu";
        sw   $t0, -20($fp)           # -'
binary_op_u_greater:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, ">") == 0)
        la   $a1, s_greater          #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_u_greater_equal # -'
        la   $t0, s_sgtu             # -.  mnemonic = "sgtu";
        sw   $t0, -20($fp)           # -'
binary_op_u_greater_equal:
        lw   $a0, -12($fp)           # -.  if (strcmp(symbol, ">=") == 0)
        la   $a1, s_greater_equal    #  |
        jal  strcmp                  #  |
        bnez $v0, binary_op_write    # -'
        la   $t0, s_sgeu             # -.  mnemonic = "sgeu";
        sw   $t0, -20($fp)           # -'
binary_op_write:
        lw   $a0, -20($fp)           # -.  op(mnemonic);
        jal  op                      # -'
        la   $a0, s_t0_t1_t0         # -.  op_text(" $t0, $t1, $t0");
        jal  op_text                 # -'  sllv rd, rt, rs: rt shifted by rs
        la   $a0, s_left             # -.  note("left ");
        jal  note                    # -'
        lw   $a0, -12($fp)           # -.  note(symbol);
        jal  note                    # -'
        la   $a0, s_right            # -.  note(" right");
        jal  note                    # -'
        jal  done                    # done();
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 20           #  |  pop the frame
        jr   $ra                     # -'


# int32_t operator_level(void)
#
#  The binary operator levels, tightest first; level 0 is unary.
#
#  SYMBOL TABLE (routine: operator_level)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
operator_level:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        lw   $t0, token              # -.  if (token != TOKEN_PUNCT)
        beq  $t0, TOKEN_PUNCT, operator_level_level_1 # -'
        li   $v0, 0                  # -.  return 0;
        j    operator_level_return                       # -'
operator_level_level_1:
        la   $a0, s_star             # -.  if (is("*") || is("/") || is("%"))
        jal  is                      #  |
        bnez $v0, operator_level_is_1 #  |
        la   $a0, s_slash            #  |
        jal  is                      #  |
        bnez $v0, operator_level_is_1 #  |
        la   $a0, s_percent          #  |
        jal  is                      #  |
        beqz $v0, operator_level_level_2 # -'
operator_level_is_1:
        li   $v0, 1                  # -.  return 1;
        j    operator_level_return                       # -'
operator_level_level_2:
        la   $a0, s_plus             # -.  if (is("+") || is("-"))
        jal  is                      #  |
        bnez $v0, operator_level_is_2 #  |
        la   $a0, s_minus            #  |
        jal  is                      #  |
        beqz $v0, operator_level_level_3 # -'
operator_level_is_2:
        li   $v0, 2                  # -.  return 2;
        j    operator_level_return                       # -'
operator_level_level_3:
        la   $a0, s_less_less        # -.  if (is("<<") || is(">>"))
        jal  is                      #  |
        bnez $v0, operator_level_is_3 #  |
        la   $a0, s_greater_greater  #  |
        jal  is                      #  |
        beqz $v0, operator_level_level_4 # -'
operator_level_is_3:
        li   $v0, 3                  # -.  return 3;
        j    operator_level_return                       # -'
operator_level_level_4:
        la   $a0, s_less             # -.  if (is("<") || is("<=") || is(">")
        jal  is                      #  |      || is(">="))
        bnez $v0, operator_level_is_4 #  |
        la   $a0, s_less_equal       #  |
        jal  is                      #  |
        bnez $v0, operator_level_is_4 #  |
        la   $a0, s_greater          #  |
        jal  is                      #  |
        bnez $v0, operator_level_is_4 #  |
        la   $a0, s_greater_equal    #  |
        jal  is                      #  |
        beqz $v0, operator_level_level_5 # -'
operator_level_is_4:
        li   $v0, 4                  # -.  return 4;
        j    operator_level_return                       # -'
operator_level_level_5:
        la   $a0, s_equal_equal      # -.  if (is("==") || is("!="))
        jal  is                      #  |
        bnez $v0, operator_level_is_5 #  |
        la   $a0, s_not_equal        #  |
        jal  is                      #  |
        beqz $v0, operator_level_level_6 # -'
operator_level_is_5:
        li   $v0, 5                  # -.  return 5;
        j    operator_level_return                       # -'
operator_level_level_6:
        la   $a0, s_and              # -.  if (is("&"))
        jal  is                      #  |
        beqz $v0, operator_level_level_7 # -'
        li   $v0, 6                  # -.  return 6;
        j    operator_level_return                       # -'
operator_level_level_7:
        la   $a0, s_caret            # -.  if (is("^"))
        jal  is                      #  |
        beqz $v0, operator_level_level_8 # -'
        li   $v0, 7                  # -.  return 7;
        j    operator_level_return                       # -'
operator_level_level_8:
        la   $a0, s_bar              # -.  if (is("|"))
        jal  is                      #  |
        beqz $v0, operator_level_none # -'
        li   $v0, 8                  # -.  return 8;
        j    operator_level_return                       # -'
operator_level_none:
        li   $v0, 0                  # return 0;
operator_level_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void binary(int32_t level)
#
#  Operators at level and tighter: left operand pushed, right in $t0.
#
#  SYMBOL TABLE (routine: binary)
#
#  C variable    | memory addr | register | C type    | bytes | role / notes
#  --------------+-------------+----------+-----------+-------+----------------------------
#  level         | -12($fp)    | —        | int32_t   |    4  | parameter: the loosest operators to read here
#  symbol[]      | -16($fp)    | —        | char[4]   |    4  | the operator
#  left_base     | -20($fp)    | —        | int32_t   |    4  | the left operand's base type
#  left_depth    | -24($fp)    | —        | int32_t   |    4  | its pointer depth
#  left_unsigned | -28($fp)    | —        | int32_t   |    4  | it is unsigned
#  use_unsigned  | -32($fp)    | —        | int32_t   |    4  | the operation is unsigned
#  is_sum        | -36($fp)    | —        | int32_t   |    4  | the operator is + or -
#  (saved $ra)   | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)   | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
binary:
        addiu $sp, $sp, -36          # -.  prologue: build the frame
        sw   $ra, 32($sp)            #  |  -> -4($fp)
        sw   $fp, 28($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 36           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  level

        lw   $t0, -12($fp)           # -.  if (level == 0)
        bnez $t0, binary_left        # -'
        jal  unary                   # unary();
        j    binary_return                       # return;
binary_left:
        lw   $t0, -12($fp)           # -.  binary(level - 1);
        addiu $a0, $t0, -1           #  |
        jal  binary                  # -'
binary_operator:
        jal  operator_level          # -.  while (operator_level() == level)
        lw   $t0, -12($fp)           #  |
        bne  $v0, $t0, binary_end    # -'
        addiu $a0, $fp, -16          # -.  strcpy(symbol, token_text);
        la   $a1, token_text         #  |
        jal  strcpy                  # -'
        jal  next                    # next();
        jal  load                    # load();
        lw   $t0, type_base          # -.  left_base = type_base;
        sw   $t0, -20($fp)           # -'
        lw   $t0, type_depth         # -.  left_depth = type_depth;
        sw   $t0, -24($fp)           # -'
        jal  is_unsigned_type        # -.  left_unsigned = is_unsigned_type();
        sw   $v0, -28($fp)           # -'
        jal  push_t0                 # push_t0();
        lw   $t0, -12($fp)           # -.  binary(level - 1);
        addiu $a0, $t0, -1           #  |
        jal  binary                  # -'
        jal  load                    # load();
        addiu $a0, $fp, -16          # -.  is_sum = strcmp(symbol,
        la   $a1, s_plus             #  |      "+") == 0 || strcmp(symbol,
        jal  strcmp                  #  |      "-") == 0;
        beqz $v0, binary_sum         #  |
        addiu $a0, $fp, -16          #  |
        la   $a1, s_minus            #  |
        jal  strcmp                  #  |
        beqz $v0, binary_sum         #  |
        sw   $zero, -36($fp)         #  |
        j    binary_signedness       # -'
binary_sum:
        li   $t0, 1                  # -.  (one of them is true)
        sw   $t0, -36($fp)           # -'
binary_signedness:
        # use_unsigned = left_unsigned || is_unsigned_type();
        jal  is_unsigned_type        # -.  (as above)
        lw   $t0, -28($fp)           #  |
        or   $t0, $t0, $v0           #  |
        sw   $t0, -32($fp)           # -'
        lw   $t0, -12($fp)           # -.  if (level == 3)
        bne  $t0, 3, binary_scale_right # -'
        lw   $t0, -28($fp)           # -.  use_unsigned = left_unsigned;
        sw   $t0, -32($fp)           # -'  a shift: only the left
binary_scale_right:
        lw   $t0, -36($fp)           # -.  if (is_sum && left_depth > 0 &&
        beqz $t0, binary_pop         #  |      type_depth == 0)
        lw   $t0, -24($fp)           #  |
        blez $t0, binary_pop         #  |
        lw   $t0, type_depth         #  |
        bnez $t0, binary_pop         # -'
        la   $a0, s_t0_3             # -.  scale_index("$t0", left_base,
        lw   $a1, -20($fp)           #  |      left_depth);
        lw   $a2, -24($fp)           #  |
        jal  scale_index             # -'
binary_pop:
        jal  pop_t1                  # pop_t1();
        lw   $t0, -36($fp)           # -.  if (is_sum && left_depth == 0 &&
        beqz $t0, binary_operate     #  |      type_depth > 0)
        lw   $t0, -24($fp)           #  |
        bnez $t0, binary_operate     #  |
        lw   $t0, type_depth         #  |
        blez $t0, binary_operate     # -'
        la   $a0, s_t1               # -.  scale_index("$t1", type_base,
        lw   $a1, type_base          #  |      type_depth);
        lw   $a2, type_depth         #  |
        jal  scale_index             # -'
binary_operate:
        addiu $a0, $fp, -16          # -.  binary_op(symbol, use_unsigned);
        lw   $a1, -32($fp)           #  |
        jal  binary_op               # -'
        lw   $t0, -36($fp)           # -.  if (is_sum && left_depth > 0 &&
        beqz $t0, binary_plain       #  |      type_depth > 0)
        lw   $t0, -24($fp)           #  |
        blez $t0, binary_right_pointer #  |
        lw   $t0, type_depth         #  |
        blez $t0, binary_left_pointer # -'
        lw   $a0, -20($fp)           # -.  if (element_shift(left_base,
        lw   $a1, -24($fp)           #  |      left_depth) > 0)
        jal  element_shift           #  |
        blez $v0, binary_difference  # -'
        la   $a0, s_sra_t0_t0        # -.  op("sra $t0, $t0, ");
        jal  op                      # -'
        lw   $a0, -20($fp)           # -.  op_number(element_shift(left_base,
        lw   $a1, -24($fp)           #  |      left_depth));
        jal  element_shift           #  |
        move $a0, $v0                #  |
        jal  op_number               # -'
        la   $a0, s_bytes_to_elements # -.  note("bytes to elements");
        jal  note                    # -'
        jal  done                    # done();
binary_difference:
        li   $t0, BASE_INT32         # -.  type_base = BASE_INT32;
        sw   $t0, type_base          # -'  pointer - pointer
        sw   $zero, type_depth       # type_depth = 0;
        j    binary_value            # (skip the else)
binary_left_pointer:
        # else if (is_sum && left_depth > 0), pointer + integer: type_base =
        #     left_base;
        lw   $t0, -20($fp)           # -.  (as above)
        sw   $t0, type_base          # -'
        lw   $t0, -24($fp)           # -.  type_depth = left_depth;
        sw   $t0, type_depth         # -'
        j    binary_value            # (skip the else)
binary_right_pointer:
        lw   $t0, type_depth         # -.  else if (type_depth > 0)
        blez $t0, binary_plain       # -'
        # integer + pointer: the right one's type
        sw   $zero, type_is_array    # type_is_array = 0;
        j    binary_value            # (skip the else)
binary_plain:
        li   $t0, BASE_INT32         # -.  type_base = BASE_INT32;
        sw   $t0, type_base          # -'
        lw   $t0, -12($fp)           # -.  if (level < 4 || level > 5)
        blt  $t0, 4, binary_may_be_unsigned #  |
        lw   $t0, -12($fp)           #  |
        ble  $t0, 5, binary_no_pointer # -'
binary_may_be_unsigned:
        lw   $t0, -32($fp)           # -.  if (use_unsigned)
        beqz $t0, binary_no_pointer  # -'
        li   $t0, BASE_UINT32        # -.  type_base = BASE_UINT32;
        sw   $t0, type_base          # -'
binary_no_pointer:
        sw   $zero, type_depth       # type_depth = 0;
binary_value:
        sw   $zero, place            # place = PLACE_VALUE;
        j    binary_operator         # (back to the loop's top)
binary_end:
binary_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 36           #  |  pop the frame
        jr   $ra                     # -'


# void logical(int32_t is_or)
#
#  && and ||: the right operand is evaluated only when it decides.
#
#  SYMBOL TABLE (routine: logical)
#
#  C variable    | memory addr | register | C type    | bytes | role / notes
#  --------------+-------------+----------+-----------+-------+----------------------------
#  is_or         | -12($fp)    | —        | int32_t   |    4  | parameter: 1 to read ||, 0 to read &&
#  false_label[] | -52($fp)    | —        | char[40]  |   40  | where the left operand decides
#  end_label[]   | -92($fp)    | —        | char[40]  |   40  | the end of the operator
#  number        | -96($fp)    | —        | int32_t   |    4  | the labels' number
#  (saved $ra)   | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)   | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
logical:
        addiu $sp, $sp, -96          # -.  prologue: build the frame
        sw   $ra, 92($sp)            #  |  -> -4($fp)
        sw   $fp, 88($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 96           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  is_or

        lw   $t0, -12($fp)           # -.  if (is_or)
        beqz $t0, logical_and_left   # -'
        li   $a0, 0                  # -.  logical(0);
        jal  logical                 # -'
        j    logical_operator        # (skip the else)
logical_and_left:
        li   $a0, 8                  # -.  binary(8);
        jal  binary                  # -'
logical_operator:
        lw   $t0, -12($fp)           # -.  while ((is_or && is("||")) ||
        beqz $t0, logical_is_and     #  |      (!is_or && is("&&")))
        la   $a0, s_bar_bar          #  |
        jal  is                      #  |
        beqz $v0, logical_end        #  |
        j    logical_found           # -'
logical_is_and:
        la   $a0, s_and_and          # -.  (!is_or, so is("&&"))
        jal  is                      #  |
        beqz $v0, logical_end        # -'
logical_found:
        jal  next                    # next();
        jal  load                    # load();
        lw   $t0, label_number       # -.  label_number++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, label_number       # -'
        lw   $t0, label_number       # -.  number = label_number;
        sw   $t0, -96($fp)           # -'
        lw   $t0, -12($fp)           # -.  if (is_or)
        beqz $t0, logical_and_labels # -'
        la   $a0, s_or               # -.  make_label("or", number, "_true",
        lw   $a1, -96($fp)           #  |      false_label);
        la   $a2, s_true             #  |
        addiu $a3, $fp, -52          #  |
        jal  make_label              # -'
        la   $a0, s_or               # -.  make_label("or", number, "_end",
        lw   $a1, -96($fp)           #  |      end_label);
        la   $a2, s_end              #  |
        addiu $a3, $fp, -92          #  |
        jal  make_label              # -'
        la   $a0, s_bnez_t0          # -.  op("bnez $t0, ");
        jal  op                      # -'
        j    logical_branch          # (skip the else)
logical_and_labels:
        la   $a0, s_and_2            # -.  make_label("and", number, "_false",
        lw   $a1, -96($fp)           #  |      false_label);
        la   $a2, s_false            #  |
        addiu $a3, $fp, -52          #  |
        jal  make_label              # -'
        la   $a0, s_and_2            # -.  make_label("and", number, "_end",
        lw   $a1, -96($fp)           #  |      end_label);
        la   $a2, s_end              #  |
        addiu $a3, $fp, -92          #  |
        jal  make_label              # -'
        la   $a0, s_beqz_t0          # -.  op("beqz $t0, ");
        jal  op                      # -'
logical_branch:
        addiu $a0, $fp, -52          # -.  op_text(false_label);
        jal  op_text                 # -'
        jal  done                    # done();
        lw   $t0, -12($fp)           # -.  if (is_or)
        beqz $t0, logical_and_right  # -'
        li   $a0, 0                  # -.  logical(0);
        jal  logical                 # -'
        j    logical_right_read      # (skip the else)
logical_and_right:
        li   $a0, 8                  # -.  binary(8);
        jal  binary                  # -'
logical_right_read:
        jal  load                    # load();
        la   $a0, s_sne_t0_t0_zero   # -.  emit("sne $t0, $t0, $zero");
        jal  emit                    # -'
        la   $a0, s_j                # -.  op("j ");
        jal  op                      # -'
        addiu $a0, $fp, -92          # -.  op_text(end_label);
        jal  op_text                 # -'
        jal  done                    # done();
        addiu $a0, $fp, -52          # -.  emit_label(false_label);
        jal  emit_label              # -'
        lw   $t0, -12($fp)           # -.  if (is_or)
        beqz $t0, logical_and_value  # -'
        la   $a0, s_li_t0_1          # -.  emit("li $t0, 1");
        jal  emit                    # -'
        j    logical_finish          # (skip the else)
logical_and_value:
        la   $a0, s_li_t0_0          # -.  emit("li $t0, 0");
        jal  emit                    # -'
logical_finish:
        addiu $a0, $fp, -92          # -.  emit_label(end_label);
        jal  emit_label              # -'
        li   $t0, BASE_INT32         # -.  type_base = BASE_INT32;
        sw   $t0, type_base          # -'
        sw   $zero, type_depth       # type_depth = 0;
        sw   $zero, place            # place = PLACE_VALUE;
        j    logical_operator        # (back to the loop's top)
logical_end:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 96           #  |  pop the frame
        jr   $ra                     # -'


# void expression(void)
#
#  SYMBOL TABLE (routine: expression)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
expression:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        li   $a0, 1                  # -.  logical(1);
        jal  logical                 # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void expression_statement(const char* terminator)
#
#  An expression statement: an assignment, a compound assignment, ++ or --, or
#  a call (its value dropped), ending at terminator (";", or ")" for a for
#  loop's step).
#
#  SYMBOL TABLE (routine: expression_statement)
#
#  C variable    | memory addr | register | C type       | bytes | role / notes
#  --------------+-------------+----------+--------------+-------+----------------------------
#  terminator    | -12($fp)    | —        | const char * |    4  | parameter: ";", or ")" for a for's step
#  target_place  | -16($fp)    | —        | int32_t      |    4  | where the variable is
#  target_symbol | -20($fp)    | —        | int32_t      |    4  | its symbol
#  target_base   | -24($fp)    | —        | int32_t      |    4  | its base type
#  target_depth  | -28($fp)    | —        | int32_t      |    4  | its pointer depth
#  symbol[]      | -32($fp)    | —        | char[4]      |    4  | ++, --, or the operator of += and the like
#  start         | -36($fp)    | —        | int32_t      |    4  | where the statement starts
#  end           | -40($fp)    | —        | int32_t      |    4  | where its text ends
#  step          | -44($fp)    | —        | int32_t      |    4  | what ++ or -- adds
#  use_unsigned  | -48($fp)    | —        | int32_t      |    4  | the operation is unsigned
#  (saved $ra)   | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp)   | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
expression_statement:
        addiu $sp, $sp, -48          # -.  prologue: build the frame
        sw   $ra, 44($sp)            #  |  -> -4($fp)
        sw   $fp, 40($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 48           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  terminator

        lw   $t0, token_start        # -.  start = token_start;
        sw   $t0, -36($fp)           # -'
        la   $a0, s_plus_plus        # -.  if (is("++") || is("--"))
        jal  is                      #  |
        bnez $v0, expression_statement_prefix #  |
        la   $a0, s_minus_minus      #  |
        jal  is                      #  |
        beqz $v0, expression_statement_variable # -'
expression_statement_prefix:
        addiu $a0, $fp, -32          # -.  strcpy(symbol, token_text);
        la   $a1, token_text         #  |
        jal  strcpy                  # -'
        jal  next                    # next();
        jal  unary                   # unary();
        j    expression_statement_classify # (skip the else)
expression_statement_variable:
        jal  unary                   # unary();
        sb   $zero, -32($fp)         # symbol[0] = 0;
        la   $a0, s_plus_plus        # -.  if (is("++") || is("--"))
        jal  is                      #  |
        bnez $v0, expression_statement_suffix #  |
        la   $a0, s_minus_minus      #  |
        jal  is                      #  |
        beqz $v0, expression_statement_classify # -'
expression_statement_suffix:
        addiu $a0, $fp, -32          # -.  strcpy(symbol, token_text);
        la   $a1, token_text         #  |
        jal  strcpy                  # -'
        jal  next                    # next();
expression_statement_classify:
        lb   $t0, -32($fp)           # -.  if (symbol[0] == 0 && !is("=") &&
        bnez $t0, expression_statement_assignment #  |
        la   $a0, s_equal            #  |
        jal  is                      #  |
        bnez $v0, expression_statement_assignment # -'
        # !(token == TOKEN_PUNCT && token_text[1] == '=' &&
        lw   $t0, token              # -.  (as above)
        bne  $t0, TOKEN_PUNCT, expression_statement_no_operator #  |
        la   $t1, token_text         #  |
        lb   $t0, 1($t1)             #  |
        bne  $t0, '=', expression_statement_shift # -'
        lb   $t0, token_text         # -.  token_text[0] is none of = ! < >) &&
        beq  $t0, '=', expression_statement_shift #  |
        beq  $t0, '!', expression_statement_shift #  |
        beq  $t0, '<', expression_statement_shift #  |
        bne  $t0, '>', expression_statement_assignment # -'
expression_statement_shift:
        la   $a0, s_less_less_equal  # -.  !is("<<=") && !is(">>="))
        jal  is                      #  |
        bnez $v0, expression_statement_assignment #  |
        la   $a0, s_greater_greater_equal #  |
        jal  is                      #  |
        bnez $v0, expression_statement_assignment # -'
expression_statement_no_operator:
        lw   $t0, place              # -.  if (place != PLACE_VALUE &&
        beqz $t0, expression_statement_dropped #  |      type_base != BASE_VOID)
        lw   $t0, type_base          #  |
        beqz $t0, expression_statement_dropped # -'
        # fail("a statement must assign or call");
        la   $a0, s_a_statement_must_assign_or # -.  (as above)
        jal  fail                    # -'
expression_statement_dropped:
        # end = token_start + (int32_t)strlen(terminator);
        lw   $a0, -12($fp)           # -.  (as above)
        jal  strlen                  #  |
        lw   $t0, token_start        #  |
        addu $t0, $t0, $v0           #  |
        sw   $t0, -40($fp)           # -'
        la   $a0, s_close            # -.  if (is(")"))
        jal  is                      #  |
        beqz $v0, expression_statement_dropped_end # -'
        lw   $t0, token_start        # -.  end = token_start;
        sw   $t0, -40($fp)           # -'
expression_statement_dropped_end:
        lw   $a0, -12($fp)           # -.  expect(terminator);
        jal  expect                  # -'
        lw   $a0, -36($fp)           # -.  flush_range(start, end);
        lw   $a1, -40($fp)           #  |
        jal  flush_range             # -'
        j    expression_statement_return                       # return;
expression_statement_assignment:
        lw   $t0, place              # -.  if (place == PLACE_VALUE)
        bnez $t0, expression_statement_target # -'
        # fail("assignment needs a variable");
        la   $a0, s_assignment_needs_a # -.  (as above)
        jal  fail                    # -'
expression_statement_target:
        lw   $t0, place              # -.  target_place = place;
        sw   $t0, -16($fp)           # -'
        lw   $t0, place_symbol       # -.  target_symbol = place_symbol;
        sw   $t0, -20($fp)           # -'
        lw   $t0, type_base          # -.  target_base = type_base;
        sw   $t0, -24($fp)           # -'
        lw   $t0, type_depth         # -.  target_depth = type_depth;
        sw   $t0, -28($fp)           # -'
        lw   $t0, place              # -.  if (place == PLACE_ADDRESS)
        bne  $t0, PLACE_ADDRESS, expression_statement_which # -'
        jal  push_t0                 # push_t0();  the element's address
expression_statement_which:
        lb   $t0, -32($fp)           # -.  if (symbol[0] != 0)
        beqz $t0, expression_statement_assign # -'
        jal  load                    # load();
        la   $a0, s_addiu_t0_t0      # -.  op("addiu $t0, $t0, ");
        jal  op                      # -'
        li   $t0, 1                  # -.  step = 1;
        sw   $t0, -44($fp)           # -'
        lw   $t0, -28($fp)           # -.  if (target_depth > 0)
        blez $t0, expression_statement_step_sign # -'
        lw   $a0, -24($fp)           # -.  step = element_size(target_base,
        lw   $a1, -28($fp)           #  |      target_depth);
        jal  element_size            #  |
        sw   $v0, -44($fp)           # -'
expression_statement_step_sign:
        lb   $t0, -32($fp)           # -.  if (symbol[0] == '-')
        bne  $t0, '-', expression_statement_step_write # -'
        lw   $t0, -44($fp)           # -.  step = -step;
        subu $t0, $zero, $t0         #  |
        sw   $t0, -44($fp)           # -'
expression_statement_step_write:
        lw   $a0, -44($fp)           # -.  op_number(step);
        jal  op_number               # -'
        jal  done                    # done();
        j    expression_statement_store # (skip the else)
expression_statement_assign:
        la   $a0, s_equal            # -.  else if (is("="))
        jal  is                      #  |
        beqz $v0, expression_statement_compound # -'
        jal  next                    # next();
        jal  expression              # expression();
        jal  load                    # load();
        j    expression_statement_store # (skip the else)
expression_statement_compound:
        addiu $a0, $fp, -32          # -.  strcpy(symbol, token_text);
        la   $a1, token_text         #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -32          # -.  symbol[strlen(symbol) - 1] = 0;
        jal  strlen                  #  |
        addiu $t0, $fp, -32          #  |
        addu $t0, $t0, $v0           #  |
        sb   $zero, -1($t0)          # -'  "+=" -> "+"
        jal  next                    # next();
        jal  load                    # load();
        jal  push_t0                 # push_t0();
        jal  expression              # expression();
        jal  load                    # load();
        lw   $t0, -28($fp)           # -.  if (target_depth > 0)
        blez $t0, expression_statement_compound_pop # -'
        la   $a0, s_t0_3             # -.  scale_index("$t0", target_base,
        lw   $a1, -24($fp)           #  |      target_depth);
        lw   $a2, -28($fp)           #  |
        jal  scale_index             # -'
expression_statement_compound_pop:
        jal  pop_t1                  # pop_t1();
        # use_unsigned = target_base == BASE_UINT32;
        lw   $t0, -24($fp)           # -.  (as above)
        seq  $t0, $t0, BASE_UINT32   #  |
        sw   $t0, -48($fp)           # -'
        # if (symbol[0] != '<' && symbol[0] != '>' && is_unsigned_type())
        lb   $t0, -32($fp)           # -.  (as above)
        beq  $t0, '<', expression_statement_compound_op #  |
        beq  $t0, '>', expression_statement_compound_op #  |
        jal  is_unsigned_type        #  |
        beqz $v0, expression_statement_compound_op # -'
        li   $t0, 1                  # -.  use_unsigned = 1;
        sw   $t0, -48($fp)           # -'  a shift looks only at the variable
expression_statement_compound_op:
        addiu $a0, $fp, -32          # -.  binary_op(symbol, use_unsigned);
        lw   $a1, -48($fp)           #  |
        jal  binary_op               # -'
expression_statement_store:
        lw   $t0, -16($fp)           # -.  if (target_place == PLACE_ADDRESS)
        bne  $t0, PLACE_ADDRESS, expression_statement_store_value # -'
        jal  pop_t1                  # pop_t1();
expression_statement_store_value:
        lw   $a0, -16($fp)           # -.  store(target_place, target_symbol,
        lw   $a1, -20($fp)           #  |      target_base, target_depth);
        lw   $a2, -24($fp)           #  |
        lw   $a3, -28($fp)           #  |
        jal  store                   # -'
        # end = token_start + (int32_t)strlen(terminator);
        lw   $a0, -12($fp)           # -.  (as above)
        jal  strlen                  #  |
        lw   $t0, token_start        #  |
        addu $t0, $t0, $v0           #  |
        sw   $t0, -40($fp)           # -'
        la   $a0, s_close            # -.  if (is(")"))
        jal  is                      #  |
        beqz $v0, expression_statement_finish # -'
        lw   $t0, token_start        # -.  end = token_start;
        sw   $t0, -40($fp)           # -'
expression_statement_finish:
        lw   $a0, -12($fp)           # -.  expect(terminator);
        jal  expect                  # -'
        lw   $a0, -36($fp)           # -.  flush_range(start, end);
        lw   $a1, -40($fp)           #  |
        jal  flush_range             # -'
expression_statement_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 48           #  |  pop the frame
        jr   $ra                     # -'


# void branch_if_false(const char* label)
#
#  Branch to label when $t0 is zero (the test failed).
#
#  SYMBOL TABLE (routine: branch_if_false)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  label       | -12($fp)    | —        | const char * |    4  | parameter: where to go when the test is false
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
branch_if_false:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  label

        la   $a0, s_beqz_t0          # -.  op("beqz $t0, ");
        jal  op                      # -'
        lw   $a0, -12($fp)           # -.  op_text(label);
        jal  op_text                 # -'
        jal  done                    # done();
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void jump(const char* label, const char* comment)
#
#  SYMBOL TABLE (routine: jump)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  label       | -12($fp)    | —        | const char * |    4  | parameter: where to go
#  comment     | -16($fp)    | —        | const char * |    4  | parameter: what the jump's comment says
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
jump:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  label
        sw   $a1, -16($fp)           # -'  comment

        la   $a0, s_j                # -.  op("j ");
        jal  op                      # -'
        lw   $a0, -12($fp)           # -.  op_text(label);
        jal  op_text                 # -'
        jal  done                    # done();
        lw   $a0, -16($fp)           # -.  flush(comment);
        jal  flush                   # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# void if_statement(void)
#
#  SYMBOL TABLE (routine: if_statement)
#
#  C variable   | memory addr | register | C type    | bytes | role / notes
#  -------------+-------------+----------+-----------+-------+----------------------------
#  else_label[] | -48($fp)    | —        | char[40]  |   40  | the else part, or the end
#  end_label[]  | -88($fp)    | —        | char[40]  |   40  | the end of the statement
#  start        | -92($fp)    | —        | int32_t   |    4  | where the if is
#  number       | -96($fp)    | —        | int32_t   |    4  | the labels' number
#  (saved $ra)  | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)  | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
if_statement:
        addiu $sp, $sp, -96          # -.  prologue: build the frame
        sw   $ra, 92($sp)            #  |  -> -4($fp)
        sw   $fp, 88($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 96           # -'  $fp = top of our frame

        lw   $t0, label_number       # -.  label_number++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, label_number       # -'
        lw   $t0, label_number       # -.  number = label_number;
        sw   $t0, -96($fp)           # -'
        la   $a0, s_if               # -.  make_label("if", number, "_else",
        lw   $a1, -96($fp)           #  |      else_label);
        la   $a2, s_else             #  |
        addiu $a3, $fp, -48          #  |
        jal  make_label              # -'
        la   $a0, s_if               # -.  make_label("if", number, "_end",
        lw   $a1, -96($fp)           #  |      end_label);
        la   $a2, s_end              #  |
        addiu $a3, $fp, -88          #  |
        jal  make_label              # -'
        lw   $t0, token_start        # -.  start = token_start;
        sw   $t0, -92($fp)           # -'
        jal  next                    # next();
        la   $a0, s_open             # -.  expect("(");
        jal  expect                  # -'
        jal  expression              # expression();
        jal  load                    # load();
        la   $a0, s_close            # -.  if (!is(")"))
        jal  is                      #  |
        bnez $v0, if_statement_closed # -'
        la   $a0, s_expected_2       # -.  fail("expected )");
        jal  fail                    # -'
if_statement_closed:
        addiu $a0, $fp, -48          # -.  branch_if_false(else_label);
        jal  branch_if_false         # -'
        jal  next                    # next();
        lw   $a0, -92($fp)           # -.  flush_source(start);
        jal  flush_source            # -'
        jal  statement_or_block      # statement_or_block();
        la   $a0, s_else_2           # -.  if (is("else"))
        jal  is                      #  |
        beqz $v0, if_statement_no_else # -'
        addiu $a0, $fp, -88          # -.  jump(end_label, "(skip the else)");
        la   $a1, s_skip_the_else    #  |
        jal  jump                    # -'
        addiu $a0, $fp, -48          # -.  emit_label(else_label);
        jal  emit_label              # -'
        la   $a0, s_empty            # -.  flush("");
        jal  flush                   # -'
        jal  next                    # next();
        jal  statement_or_block      # statement_or_block();
        j    if_statement_end        # (skip the else)
if_statement_no_else:
        addiu $a0, $fp, -48          # -.  emit_label(else_label);
        jal  emit_label              # -'
        la   $a0, s_empty            # -.  flush("");
        jal  flush                   # -'
        j    if_statement_return                       # return;
if_statement_end:
        addiu $a0, $fp, -88          # -.  emit_label(end_label);
        jal  emit_label              # -'
        la   $a0, s_empty            # -.  flush("");
        jal  flush                   # -'
if_statement_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 96           #  |  pop the frame
        jr   $ra                     # -'


# void push_loop(const char* break_label, const char* continue_label)
#
#  SYMBOL TABLE (routine: push_loop)
#
#  C variable     | memory addr | register | C type       | bytes | role / notes
#  ---------------+-------------+----------+--------------+-------+----------------------------
#  break_label    | -12($fp)    | —        | const char * |    4  | parameter: where break goes
#  continue_label | -16($fp)    | —        | const char * |    4  | parameter: where continue goes
#  (saved $ra)    | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp)    | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
push_loop:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  break_label
        sw   $a1, -16($fp)           # -'  continue_label

        lw   $t0, loop_depth         # -.  if (loop_depth >= LOOPS_MAX)
        blt  $t0, LOOPS_MAX, push_loop_room # -'
        # fail("loops nested too deeply");
        la   $a0, s_loops_nested_too_deeply # -.  (as above)
        jal  fail                    # -'
push_loop_room:
        lw   $t0, loop_depth         # -.  strcpy(&break_labels[loop_depth *
        mul  $t0, $t0, LABEL_MAX     #  |      LABEL_MAX], break_label);
        la   $t1, break_labels       #  |
        addu $a0, $t1, $t0           #  |
        lw   $a1, -12($fp)           #  |
        jal  strcpy                  # -'
        lw   $t0, loop_depth         # -.  strcpy(&continue_labels[loop_depth *
        mul  $t0, $t0, LABEL_MAX     #  |      LABEL_MAX], continue_label);
        la   $t1, continue_labels    #  |
        addu $a0, $t1, $t0           #  |
        lw   $a1, -16($fp)           #  |
        jal  strcpy                  # -'
        lw   $t0, loop_depth         # -.  loop_depth++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, loop_depth         # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# void while_statement(void)
#
#  SYMBOL TABLE (routine: while_statement)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  top_label[] | -48($fp)    | —        | char[40]  |   40  | the test
#  end_label[] | -88($fp)    | —        | char[40]  |   40  | the end of the loop
#  start       | -92($fp)    | —        | int32_t   |    4  | where the while is
#  number      | -96($fp)    | —        | int32_t   |    4  | the labels' number
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
while_statement:
        addiu $sp, $sp, -96          # -.  prologue: build the frame
        sw   $ra, 92($sp)            #  |  -> -4($fp)
        sw   $fp, 88($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 96           # -'  $fp = top of our frame

        lw   $t0, label_number       # -.  label_number++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, label_number       # -'
        lw   $t0, label_number       # -.  number = label_number;
        sw   $t0, -96($fp)           # -'
        la   $a0, s_while            # -.  make_label("while", number, "_top",
        lw   $a1, -96($fp)           #  |      top_label);
        la   $a2, s_top              #  |
        addiu $a3, $fp, -48          #  |
        jal  make_label              # -'
        la   $a0, s_while            # -.  make_label("while", number, "_end",
        lw   $a1, -96($fp)           #  |      end_label);
        la   $a2, s_end              #  |
        addiu $a3, $fp, -88          #  |
        jal  make_label              # -'
        lw   $t0, token_start        # -.  start = token_start;
        sw   $t0, -92($fp)           # -'
        addiu $a0, $fp, -48          # -.  emit_label(top_label);
        jal  emit_label              # -'
        jal  next                    # next();
        la   $a0, s_open             # -.  expect("(");
        jal  expect                  # -'
        jal  expression              # expression();
        jal  load                    # load();
        la   $a0, s_close            # -.  if (!is(")"))
        jal  is                      #  |
        bnez $v0, while_statement_closed # -'
        la   $a0, s_expected_2       # -.  fail("expected )");
        jal  fail                    # -'
while_statement_closed:
        addiu $a0, $fp, -88          # -.  branch_if_false(end_label);
        jal  branch_if_false         # -'
        jal  next                    # next();
        lw   $a0, -92($fp)           # -.  flush_source(start);
        jal  flush_source            # -'
        addiu $a0, $fp, -88          # -.  push_loop(end_label, top_label);
        addiu $a1, $fp, -48          #  |
        jal  push_loop               # -'
        jal  statement_or_block      # statement_or_block();
        lw   $t0, loop_depth         # -.  loop_depth--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, loop_depth         # -'
        addiu $a0, $fp, -48          # -.  jump(top_label,
        la   $a1, s_back_to_the_test #  |      "(back to the test)");
        jal  jump                    # -'
        addiu $a0, $fp, -88          # -.  emit_label(end_label);
        jal  emit_label              # -'
        la   $a0, s_empty            # -.  flush("");
        jal  flush                   # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 96           #  |  pop the frame
        jr   $ra                     # -'


# void do_statement(void)
#
#  SYMBOL TABLE (routine: do_statement)
#
#  C variable   | memory addr | register | C type    | bytes | role / notes
#  -------------+-------------+----------+-----------+-------+----------------------------
#  top_label[]  | -48($fp)    | —        | char[40]  |   40  | the body
#  test_label[] | -88($fp)    | —        | char[40]  |   40  | the test
#  end_label[]  | -128($fp)   | —        | char[40]  |   40  | the end of the loop
#  start        | -132($fp)   | —        | int32_t   |    4  | where the final while is
#  number       | -136($fp)   | —        | int32_t   |    4  | the labels' number
#  (saved $ra)  | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)  | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
do_statement:
        addiu $sp, $sp, -136         # -.  prologue: build the frame
        sw   $ra, 132($sp)           #  |  -> -4($fp)
        sw   $fp, 128($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 136          # -'  $fp = top of our frame

        lw   $t0, label_number       # -.  label_number++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, label_number       # -'
        lw   $t0, label_number       # -.  number = label_number;
        sw   $t0, -136($fp)          # -'
        la   $a0, s_do               # -.  make_label("do", number, "_top",
        lw   $a1, -136($fp)          #  |      top_label);
        la   $a2, s_top              #  |
        addiu $a3, $fp, -48          #  |
        jal  make_label              # -'
        la   $a0, s_do               # -.  make_label("do", number, "_test",
        lw   $a1, -136($fp)          #  |      test_label);
        la   $a2, s_test             #  |
        addiu $a3, $fp, -88          #  |
        jal  make_label              # -'
        la   $a0, s_do               # -.  make_label("do", number, "_end",
        lw   $a1, -136($fp)          #  |      end_label);
        la   $a2, s_end              #  |
        addiu $a3, $fp, -128         #  |
        jal  make_label              # -'
        addiu $a0, $fp, -48          # -.  emit_label(top_label);
        jal  emit_label              # -'
        la   $a0, s_empty            # -.  flush("");
        jal  flush                   # -'
        jal  next                    # next();
        addiu $a0, $fp, -128         # -.  push_loop(end_label, test_label);
        addiu $a1, $fp, -88          #  |
        jal  push_loop               # -'
        jal  statement_or_block      # statement_or_block();
        lw   $t0, loop_depth         # -.  loop_depth--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, loop_depth         # -'
        lw   $t0, token_start        # -.  start = token_start;
        sw   $t0, -132($fp)          # -'
        addiu $a0, $fp, -88          # -.  emit_label(test_label);
        jal  emit_label              # -'
        la   $a0, s_while            # -.  expect("while");
        jal  expect                  # -'
        la   $a0, s_open             # -.  expect("(");
        jal  expect                  # -'
        jal  expression              # expression();
        jal  load                    # load();
        la   $a0, s_close            # -.  if (!is(")"))
        jal  is                      #  |
        bnez $v0, do_statement_closed # -'
        la   $a0, s_expected_2       # -.  fail("expected )");
        jal  fail                    # -'
do_statement_closed:
        la   $a0, s_bnez_t0          # -.  op("bnez $t0, ");
        jal  op                      # -'
        addiu $a0, $fp, -48          # -.  op_text(top_label);
        jal  op_text                 # -'
        jal  done                    # done();
        jal  next                    # next();
        la   $a0, s_semicolon        # -.  expect(";");
        jal  expect                  # -'
        addiu $a0, $fp, -128         # -.  emit_label(end_label);
        jal  emit_label              # -'
        lw   $a0, -132($fp)          # -.  flush_source(start);
        jal  flush_source            # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 136          #  |  pop the frame
        jr   $ra                     # -'


# void for_statement(void)
#
#  for (init; test; step) body: the step is compiled after the body by going
#  back to it in the source.
#
#  SYMBOL TABLE (routine: for_statement)
#
#  C variable     | memory addr | register | C type    | bytes | role / notes
#  ---------------+-------------+----------+-----------+-------+----------------------------
#  test_label[]   | -48($fp)    | —        | char[40]  |   40  | the test
#  step_label[]   | -88($fp)    | —        | char[40]  |   40  | the step
#  end_label[]    | -128($fp)   | —        | char[40]  |   40  | the end of the loop
#  start          | -132($fp)   | —        | int32_t   |    4  | where the test is
#  number         | -136($fp)   | —        | int32_t   |    4  | the labels' number
#  step_position  | -140($fp)   | —        | int32_t   |    4  | where the step is
#  step_line      | -144($fp)   | —        | int32_t   |    4  | its line
#  depth          | -148($fp)   | —        | int32_t   |    4  | parentheses open in the step
#  after_position | -152($fp)   | —        | int32_t   |    4  | where the body ends
#  after_line     | -156($fp)   | —        | int32_t   |    4  | its line
#  (saved $ra)    | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp)    | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
for_statement:
        addiu $sp, $sp, -156         # -.  prologue: build the frame
        sw   $ra, 152($sp)           #  |  -> -4($fp)
        sw   $fp, 148($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 156          # -'  $fp = top of our frame

        lw   $t0, label_number       # -.  label_number++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, label_number       # -'
        lw   $t0, label_number       # -.  number = label_number;
        sw   $t0, -136($fp)          # -'
        la   $a0, s_for              # -.  make_label("for", number, "_test",
        lw   $a1, -136($fp)          #  |      test_label);
        la   $a2, s_test             #  |
        addiu $a3, $fp, -48          #  |
        jal  make_label              # -'
        la   $a0, s_for              # -.  make_label("for", number, "_step",
        lw   $a1, -136($fp)          #  |      step_label);
        la   $a2, s_step             #  |
        addiu $a3, $fp, -88          #  |
        jal  make_label              # -'
        la   $a0, s_for              # -.  make_label("for", number, "_end",
        lw   $a1, -136($fp)          #  |      end_label);
        la   $a2, s_end              #  |
        addiu $a3, $fp, -128         #  |
        jal  make_label              # -'
        jal  next                    # next();
        la   $a0, s_open             # -.  expect("(");
        jal  expect                  # -'
        la   $a0, s_semicolon        # -.  if (!is(";"))
        jal  is                      #  |
        bnez $v0, for_statement_no_init # -'
        la   $a0, s_semicolon        # -.  expression_statement(";");
        jal  expression_statement    # -'  reads the ; and writes the init
        j    for_statement_test      # (skip the else)
for_statement_no_init:
        jal  next                    # next();
for_statement_test:
        lw   $t0, token_start        # -.  start = token_start;
        sw   $t0, -132($fp)          # -'
        addiu $a0, $fp, -48          # -.  emit_label(test_label);
        jal  emit_label              # -'
        la   $a0, s_semicolon        # -.  if (!is(";"))
        jal  is                      #  |
        bnez $v0, for_statement_no_test # -'
        jal  expression              # expression();
        jal  load                    # load();
        addiu $a0, $fp, -128         # -.  branch_if_false(end_label);
        jal  branch_if_false         # -'
for_statement_no_test:
        la   $a0, s_semicolon        # -.  expect(";");
        jal  expect                  # -'
        lw   $a0, -132($fp)          # -.  flush_source(start);
        jal  flush_source            # -'
        # Skip the step: find the ) that closes the for.
        lw   $t0, token_start        # -.  step_position = token_start;
        sw   $t0, -140($fp)          # -'
        lw   $t0, token_line         # -.  step_line = token_line;
        sw   $t0, -144($fp)          # -'
        sw   $zero, -148($fp)        # depth = 0;
for_statement_skip:
        lw   $t0, -148($fp)          # -.  while (!(depth == 0 && is(")")))
        bnez $t0, for_statement_inside #  |
        la   $a0, s_close            #  |
        jal  is                      #  |
        bnez $v0, for_statement_body # -'
for_statement_inside:
        lw   $t0, token              # -.  if (token == TOKEN_END)
        bnez $t0, for_statement_open # -'
        la   $a0, s_unfinished_for   # -.  fail("unfinished for");
        jal  fail                    # -'
for_statement_open:
        la   $a0, s_open             # -.  if (is("("))
        jal  is                      #  |
        beqz $v0, for_statement_close # -'
        lw   $t0, -148($fp)          # -.  depth++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -148($fp)          # -'
for_statement_close:
        la   $a0, s_close            # -.  if (is(")"))
        jal  is                      #  |
        beqz $v0, for_statement_skip_next # -'
        lw   $t0, -148($fp)          # -.  depth--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, -148($fp)          # -'
for_statement_skip_next:
        jal  next                    # next();
        j    for_statement_skip      # (back to the loop's top)
for_statement_body:
        jal  next                    # next();
        addiu $a0, $fp, -128         # -.  push_loop(end_label, step_label);
        addiu $a1, $fp, -88          #  |
        jal  push_loop               # -'
        jal  statement_or_block      # statement_or_block();
        lw   $t0, loop_depth         # -.  loop_depth--;
        addiu $t0, $t0, -1           #  |
        sw   $t0, loop_depth         # -'
        lw   $t0, token_start        # -.  after_position = token_start;
        sw   $t0, -152($fp)          # -'
        lw   $t0, token_line         # -.  after_line = token_line;
        sw   $t0, -156($fp)          # -'
        addiu $a0, $fp, -88          # -.  emit_label(step_label);
        jal  emit_label              # -'
        la   $a0, s_empty            # -.  flush("");
        jal  flush                   # -'
        lw   $a0, -140($fp)          # -.  rewind_to(step_position, step_line);
        lw   $a1, -144($fp)          #  |
        jal  rewind_to               # -'
        la   $a0, s_close            # -.  if (!is(")"))
        jal  is                      #  |
        bnez $v0, for_statement_no_step # -'
        la   $a0, s_close            # -.  expression_statement(")");
        jal  expression_statement    # -'
for_statement_no_step:
        addiu $a0, $fp, -48          # -.  jump(test_label,
        la   $a1, s_back_to_the_test #  |      "(back to the test)");
        jal  jump                    # -'
        addiu $a0, $fp, -128         # -.  emit_label(end_label);
        jal  emit_label              # -'
        la   $a0, s_empty            # -.  flush("");
        jal  flush                   # -'
        lw   $a0, -152($fp)          # -.  rewind_to(after_position,
        lw   $a1, -156($fp)          #  |      after_line);
        jal  rewind_to               # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 156          #  |  pop the frame
        jr   $ra                     # -'


# void return_statement(void)
#
#  SYMBOL TABLE (routine: return_statement)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  start       | -12($fp)    | —        | int32_t   |    4  | where the return is
#  label[]     | -52($fp)    | —        | char[40]  |   40  | the routine's last label
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
return_statement:
        addiu $sp, $sp, -52          # -.  prologue: build the frame
        sw   $ra, 48($sp)            #  |  -> -4($fp)
        sw   $fp, 44($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 52           # -'  $fp = top of our frame

        lw   $t0, token_start        # -.  start = token_start;
        sw   $t0, -12($fp)           # -'
        jal  next                    # next();
        la   $a0, s_semicolon        # -.  if (!is(";"))
        jal  is                      #  |
        bnez $v0, return_statement_jump # -'
        jal  expression              # expression();
        jal  load                    # load();
        lw   $t0, type_base          # -.  if (type_base != function_base ||
        lw   $t1, function_base      #  |      type_depth != function_depth)
        bne  $t0, $t1, return_statement_convert #  |
        lw   $t0, type_depth         #  |
        lw   $t1, function_depth     #  |
        beq  $t0, $t1, return_statement_converted # -'
return_statement_convert:
        lw   $a0, function_base      # -.  narrow(function_base,
        lw   $a1, function_depth     #  |      function_depth);
        jal  narrow                  # -'
return_statement_converted:
        la   $a0, s_move_v0_t0       # -.  emit("move $v0, $t0");
        jal  emit                    # -'
return_statement_jump:
        addiu $a0, $fp, -52          # -.  strcpy(label, function_name);
        la   $a1, function_name      #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -52          # -.  strcpy(&label[strlen(label)],
        jal  strlen                  #  |      "_return");
        addiu $t0, $fp, -52          #  |
        addu $a0, $t0, $v0           #  |  &label[strlen(label)]
        la   $a1, s_return           #  |
        jal  strcpy                  # -'
        la   $a0, s_j                # -.  op("j ");
        jal  op                      # -'
        addiu $a0, $fp, -52          # -.  op_text(label);
        jal  op_text                 # -'
        jal  done                    # done();
        la   $a0, s_semicolon        # -.  expect(";");
        jal  expect                  # -'
        lw   $a0, -12($fp)           # -.  flush_source(start);
        jal  flush_source            # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 52           #  |  pop the frame
        jr   $ra                     # -'


# void statement_or_block(void)
#
#  SYMBOL TABLE (routine: statement_or_block)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  start       | -12($fp)    | —        | int32_t   |    4  | where the statement starts
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
statement_or_block:
        addiu $sp, $sp, -12          # -.  prologue: build the frame
        sw   $ra, 8($sp)             #  |  -> -4($fp)
        sw   $fp, 4($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 12           # -'  $fp = top of our frame

        la   $a0, s_open_brace       # -.  if (is("{"))
        jal  is                      #  |
        beqz $v0, statement_or_block_declaration # -'
        jal  next                    # next();
statement_or_block_block:
        la   $a0, s_close_brace      # -.  while (!is("}"))
        jal  is                      #  |
        bnez $v0, statement_or_block_block_end # -'
        lw   $t0, token              # -.  if (token == TOKEN_END)
        bnez $t0, statement_or_block_inner # -'
        la   $a0, s_missing          # -.  fail("missing }");
        jal  fail                    # -'
statement_or_block_inner:
        jal  statement_or_block      # statement_or_block();
        j    statement_or_block_block # (back to the loop's top)
statement_or_block_block_end:
        jal  next                    # next();
        j    statement_or_block_return                       # return;
statement_or_block_declaration:
        jal  is_type_word            # -.  if (is_type_word() || is("static"))
        bnez $v0, statement_or_block_late #  |
        la   $a0, s_static           #  |
        jal  is                      #  |
        beqz $v0, statement_or_block_if # -'
statement_or_block_late:
        # fail("declarations go at the top of the function, before any
        #     statement");
        la   $a0, s_declarations_go_at_the_top # -.  (as above)
        jal  fail                    # -'
statement_or_block_if:
        la   $a0, s_if               # -.  if (is("if"))
        jal  is                      #  |
        beqz $v0, statement_or_block_while # -'
        jal  if_statement            # if_statement();
        j    statement_or_block_return                       # return;
statement_or_block_while:
        la   $a0, s_while            # -.  else if (is("while"))
        jal  is                      #  |
        beqz $v0, statement_or_block_do # -'
        jal  while_statement         # while_statement();
        j    statement_or_block_return                       # return;
statement_or_block_do:
        la   $a0, s_do               # -.  else if (is("do"))
        jal  is                      #  |
        beqz $v0, statement_or_block_for # -'
        jal  do_statement            # do_statement();
        j    statement_or_block_return                       # return;
statement_or_block_for:
        la   $a0, s_for              # -.  else if (is("for"))
        jal  is                      #  |
        beqz $v0, statement_or_block_return_word # -'
        jal  for_statement           # for_statement();
        j    statement_or_block_return                       # return;
statement_or_block_return_word:
        la   $a0, s_return_2         # -.  else if (is("return"))
        jal  is                      #  |
        beqz $v0, statement_or_block_leave_loop # -'
        jal  return_statement        # return_statement();
        j    statement_or_block_return                       # return;
statement_or_block_leave_loop:
        la   $a0, s_break            # -.  else if (is("break") ||
        jal  is                      #  |      is("continue"))
        bnez $v0, statement_or_block_leave #  |
        la   $a0, s_continue         #  |
        jal  is                      #  |
        beqz $v0, statement_or_block_empty # -'
statement_or_block_leave:
        lw   $t0, loop_depth         # -.  if (loop_depth == 0)
        bnez $t0, statement_or_block_in_loop # -'
        # fail("break or continue outside a loop");
        la   $a0, s_break_or_continue_outside # -.  (as above)
        jal  fail                    # -'
statement_or_block_in_loop:
        lw   $t0, token_start        # -.  start = token_start;
        sw   $t0, -12($fp)           # -'
        la   $a0, s_j                # -.  op("j ");
        jal  op                      # -'
        la   $a0, s_break            # -.  if (is("break"))
        jal  is                      #  |
        beqz $v0, statement_or_block_continue # -'
        lw   $t0, loop_depth         # -.  op_text(&break_labels[(loop_depth -
        addiu $t0, $t0, -1           #  |      1) * LABEL_MAX]);
        mul  $t0, $t0, LABEL_MAX     #  |
        la   $t1, break_labels       #  |
        addu $a0, $t1, $t0           #  |
        jal  op_text                 # -'
        j    statement_or_block_leave_end # (skip the else)
statement_or_block_continue:
        lw   $t0, loop_depth         # -.  op_text(&continue_labels[(loop_depth
        addiu $t0, $t0, -1           #  |      - 1) * LABEL_MAX]);
        mul  $t0, $t0, LABEL_MAX     #  |
        la   $t1, continue_labels    #  |
        addu $a0, $t1, $t0           #  |
        jal  op_text                 # -'
statement_or_block_leave_end:
        jal  done                    # done();
        jal  next                    # next();
        la   $a0, s_semicolon        # -.  expect(";");
        jal  expect                  # -'
        lw   $a0, -12($fp)           # -.  flush_source(start);
        jal  flush_source            # -'
        j    statement_or_block_return                       # return;
statement_or_block_empty:
        la   $a0, s_semicolon        # -.  else if (is(";"))
        jal  is                      #  |
        beqz $v0, statement_or_block_refused # -'
        jal  next                    # next();
        j    statement_or_block_return                       # return;
statement_or_block_refused:
        la   $a0, s_switch           # -.  else if (is("switch") || is("goto")
        jal  is                      #  |      || is("struct") ||
        bnez $v0, statement_or_block_refuse #  |
        la   $a0, s_goto             #  |
        jal  is                      #  |
        bnez $v0, statement_or_block_refuse #  |
        la   $a0, s_struct           #  |
        jal  is                      #  |
        bnez $v0, statement_or_block_refuse # -'
        # is("enum") || is("typedef") || is("union") || is("float") ||
        la   $a0, s_enum             # -.  (as above)
        jal  is                      #  |
        bnez $v0, statement_or_block_refuse #  |
        la   $a0, s_typedef          #  |
        jal  is                      #  |
        bnez $v0, statement_or_block_refuse #  |
        la   $a0, s_union            #  |
        jal  is                      #  |
        bnez $v0, statement_or_block_refuse #  |
        la   $a0, s_float            #  |
        jal  is                      #  |
        bnez $v0, statement_or_block_refuse # -'
        la   $a0, s_double           # -.  is("double"))
        jal  is                      #  |
        beqz $v0, statement_or_block_expression # -'
statement_or_block_refuse:
        # fail("not in SpimC (tasks/reference/spimc-subset.md)");
        la   $a0, s_not_in_SpimC_tasks # -.  (as above)
        jal  fail                    # -'
statement_or_block_expression:
        la   $a0, s_semicolon        # -.  expression_statement(";");
        jal  expression_statement    # -'
statement_or_block_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 12           #  |  pop the frame
        jr   $ra                     # -'


# void declarator(int32_t kind)
#
#  After a type: a name, and [N] for an array; the symbol is added. At file
#  scope the array may be [], which takes its length from its initializer.
#
#  SYMBOL TABLE (routine: declarator)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  kind        | -12($fp)    | —        | int32_t   |    4  | parameter: SYMBOL_*
#  name[]      | -76($fp)    | —        | char[64]  |   64  | its name
#  count       | -80($fp)    | —        | int32_t   |    4  | the array's length
#  constant    | -84($fp)    | —        | int32_t   |    4  | the #define that gives it
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
declarator:
        addiu $sp, $sp, -84          # -.  prologue: build the frame
        sw   $ra, 80($sp)            #  |  -> -4($fp)
        sw   $fp, 76($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 84           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  kind

        lw   $t0, token              # -.  if (token != TOKEN_WORD)
        beq  $t0, TOKEN_WORD, declarator_name # -'
        la   $a0, s_expected_a_name  # -.  fail("expected a name");
        jal  fail                    # -'
declarator_name:
        addiu $a0, $fp, -76          # -.  strcpy(name, token_text);
        la   $a1, token_text         #  |
        jal  strcpy                  # -'
        jal  next                    # next();
        addiu $a0, $fp, -76          # -.  add_symbol(name, kind, type_base,
        lw   $a1, -12($fp)           #  |      type_depth);
        lw   $a2, type_base          #  |
        lw   $a3, type_depth         #  |
        jal  add_symbol              # -'
        la   $a0, s_open_bracket     # -.  if (is("["))
        jal  is                      #  |
        beqz $v0, declarator_end     # -'
        jal  next                    # next();
        lw   $t0, token_value        # -.  count = token_value;
        sw   $t0, -80($fp)           # -'
        la   $a0, s_close_bracket    # -.  if (is("]") && kind == SYMBOL_GLOBAL)
        jal  is                      #  |
        beqz $v0, declarator_named   #  |
        lw   $t0, -12($fp)           #  |
        bne  $t0, SYMBOL_GLOBAL, declarator_named # -'
        li   $t0, UNSIZED            # -.  count = UNSIZED;
        sw   $t0, -80($fp)           # -'
        j    declarator_length       # (skip the else)
declarator_named:
        lw   $t0, token              # -.  else if (token == TOKEN_WORD)
        bne  $t0, TOKEN_WORD, declarator_number # -'
        la   $a0, token_text         # -.  constant = find_symbol(token_text);
        jal  find_symbol             #  |
        sw   $v0, -84($fp)           # -'
        lw   $t0, -84($fp)           # -.  if (constant < 0 ||
        bltz $t0, declarator_not_a_number #  |      symbol_kind[constant] !=
        lw   $t0, -84($fp)           #  |      SYMBOL_CONSTANT)
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_kind($t0)   #  |
        beq  $t0, SYMBOL_CONSTANT, declarator_is_a_number # -'
declarator_not_a_number:
        # fail("an array length must be a number or a #define");
        la   $a0, s_an_array_length_must_be_a # -.  (as above)
        jal  fail                    # -'
declarator_is_a_number:
        lw   $t0, -84($fp)           # -.  count = symbol_value[constant];
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_value($t0)  #  |
        sw   $t0, -80($fp)           # -'
        j    declarator_length       # (skip the else)
declarator_number:
        lw   $t0, token              # -.  else if (token != TOKEN_NUMBER)
        beq  $t0, TOKEN_NUMBER, declarator_length # -'
        # fail("an array length must be a number or a #define");
        la   $a0, s_an_array_length_must_be_a # -.  (as above)
        jal  fail                    # -'
declarator_length:
        lw   $t0, -80($fp)           # -.  if (count != UNSIZED)
        beq  $t0, UNSIZED, declarator_close # -'
        jal  next                    # next();
declarator_close:
        la   $a0, s_close_bracket    # -.  expect("]");
        jal  expect                  # -'
        la   $a0, s_open_bracket     # -.  if (is("["))
        jal  is                      #  |
        beqz $v0, declarator_record  # -'
        # fail("arrays have one dimension in SpimC");
        la   $a0, s_arrays_have_one_dimension # -.  (as above)
        jal  fail                    # -'
declarator_record:
        # symbol_count_of[symbol_count - 1] = count;
        lw   $t0, symbol_count       # -.  (as above)
        addiu $t0, $t0, -1           #  |
        sll  $t0, $t0, 2             #  |
        lw   $t1, -80($fp)           #  |
        sw   $t1, symbol_count_of($t0) # -'
declarator_end:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 84           #  |  pop the frame
        jr   $ra                     # -'


# int32_t word_round(int32_t bytes)
#
#  Round up to a multiple of 4.
#
#  SYMBOL TABLE (routine: word_round)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  bytes       | -8($fp)     | —        | int32_t   |    4  | parameter: the size to round
#  (saved $fp) | -4($fp)     | —        | frame ptr |    4  | caller's frame pointer
word_round:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $fp, 4($sp)             #  |  -> -4($fp)
        addiu $fp, $sp, 8            #  |  $fp = top of our frame
        sw   $a0, -8($fp)            # -'  bytes

        lw   $t0, -8($fp)            # -.  return (bytes + 3) / 4 * 4;
        addiu $t0, $t0, 3            #  |
        div  $t0, $t0, 4             #  |
        sll  $v0, $t0, 2             # -'  * 4
        lw   $fp, -4($fp)            # -.  epilogue: return to the caller
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void describe(int32_t row, int32_t symbol, const char* role)
#
#  The type and role cells of a routine's or the global table's row.
#
#  SYMBOL TABLE (routine: describe)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  row         | -12($fp)    | —        | int32_t      |    4  | parameter: the row
#  symbol      | -16($fp)    | —        | int32_t      |    4  | parameter: the symbol it describes
#  role        | -20($fp)    | —        | const char * |    4  | parameter: the last cell
#  text[]      | -116($fp)   | —        | char[96]     |   96  | the type
#  number[]    | -132($fp)   | —        | char[16]     |   16  | the size in digits
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
describe:
        addiu $sp, $sp, -132         # -.  prologue: build the frame
        sw   $ra, 128($sp)           #  |  -> -4($fp)
        sw   $fp, 124($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 132          #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  row
        sw   $a1, -16($fp)           #  |  symbol
        sw   $a2, -20($fp)           # -'  role

        lw   $t0, -16($fp)           # -.  type_name(symbol_base[symbol],
        sll  $t0, $t0, 2             #  |      symbol_depth[symbol],
        lw   $a0, symbol_base($t0)   #  |      symbol_count_of[symbol], text);
        lw   $a1, symbol_depth($t0)  #  |
        lw   $a2, symbol_count_of($t0) #  |
        addiu $a3, $fp, -116         #  |
        jal  type_name               # -'
        lw   $a0, -12($fp)           # -.  set_cell(row, 3, text);
        li   $a1, 3                  #  |
        addiu $a2, $fp, -116         #  |
        jal  set_cell                # -'
        lw   $a0, -16($fp)           # -.  decimal(symbol_bytes(symbol),
        jal  symbol_bytes            #  |      number);
        move $a0, $v0                #  |
        addiu $a1, $fp, -132         #  |
        jal  decimal                 # -'
        lw   $a0, -12($fp)           # -.  set_cell(row, 4, number);
        li   $a1, 4                  #  |
        addiu $a2, $fp, -132         #  |
        jal  set_cell                # -'
        lw   $a0, -12($fp)           # -.  set_cell(row, 5, role);
        li   $a1, 5                  #  |
        lw   $a2, -20($fp)           #  |
        jal  set_cell                # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 132          #  |  pop the frame
        jr   $ra                     # -'


# void place_local(int32_t symbol, int32_t* used, const char* role)
#
#  A local's frame slot and its row in the routine's table.
#
#  SYMBOL TABLE (routine: place_local)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  symbol      | -12($fp)    | —        | int32_t      |    4  | parameter: the local
#  used        | -16($fp)    | —        | int32_t *    |    4  | parameter: where the frame's size so far is
#  role        | -20($fp)    | —        | const char * |    4  | parameter: "local" or "parameter"
#  where[]     | -52($fp)    | —        | char[32]     |   32  | its slot, "-N($fp)"
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
place_local:
        addiu $sp, $sp, -52          # -.  prologue: build the frame
        sw   $ra, 48($sp)            #  |  -> -4($fp)
        sw   $fp, 44($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 52           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  symbol
        sw   $a1, -16($fp)           #  |  used
        sw   $a2, -20($fp)           # -'  role

        # *used = *used + word_round(symbol_bytes(symbol));
        lw   $a0, -12($fp)           # -.  (as above)
        jal  symbol_bytes            #  |
        move $a0, $v0                #  |
        jal  word_round              #  |
        lw   $t0, -16($fp)           #  |
        lw   $t1, 0($t0)             #  |
        addu $t1, $t1, $v0           #  |
        sw   $t1, 0($t0)             # -'
        lw   $t0, -16($fp)           # -.  symbol_value[symbol] = -*used;
        lw   $t1, 0($t0)             #  |
        subu $t1, $zero, $t1         #  |
        lw   $t0, -12($fp)           #  |
        sll  $t0, $t0, 2             #  |
        sw   $t1, symbol_value($t0)  # -'
        lw   $t0, -16($fp)           # -.  decimal(-*used, where);
        lw   $t1, 0($t0)             #  |
        subu $t1, $zero, $t1         #  |
        move $a0, $t1                #  |
        addiu $a1, $fp, -52          #  |
        jal  decimal                 # -'
        addiu $a0, $fp, -52          # -.  strcpy(&where[strlen(where)],
        jal  strlen                  #  |      "($fp)");
        addiu $t0, $fp, -52          #  |
        addu $a0, $t0, $v0           #  |  &where[strlen(where)]
        la   $a1, s_fp               #  |
        jal  strcpy                  # -'
        # set_cell(ROUTINE_ROW_FIRST + routine_rows, 0,
        #     &names[symbol_name[symbol]]);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a2, $t0                #  |
        lw   $t0, routine_rows       #  |
        addiu $a0, $t0, ROUTINE_ROW_FIRST #  |
        li   $a1, 0                  #  |
        jal  set_cell                # -'
        lw   $t0, routine_rows       # -.  set_cell(ROUTINE_ROW_FIRST +
        addiu $t0, $t0, ROUTINE_ROW_FIRST #  |      routine_rows, 1, where);
        move $a0, $t0                #  |
        li   $a1, 1                  #  |
        addiu $a2, $fp, -52          #  |
        jal  set_cell                # -'
        lw   $t0, routine_rows       # -.  set_cell(ROUTINE_ROW_FIRST +
        addiu $t0, $t0, ROUTINE_ROW_FIRST #  |      routine_rows, 2, "—");
        move $a0, $t0                #  |
        li   $a1, 2                  #  |
        la   $a2, s_dash             #  |
        jal  set_cell                # -'
        lw   $t0, routine_rows       # -.  describe(ROUTINE_ROW_FIRST +
        addiu $t0, $t0, ROUTINE_ROW_FIRST #  |      routine_rows, symbol, role);
        move $a0, $t0                #  |
        lw   $a1, -12($fp)           #  |
        lw   $a2, -20($fp)           #  |
        jal  describe                # -'
        lw   $t0, routine_rows       # -.  routine_rows++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, routine_rows       # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 52           #  |  pop the frame
        jr   $ra                     # -'


# void bookkeeping_row(const char* name, const char* where, const char* type, const char* role)
#
#  SYMBOL TABLE (routine: bookkeeping_row)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  name        | -12($fp)    | —        | const char * |    4  | parameter: the first cell
#  where       | -16($fp)    | —        | const char * |    4  | parameter: the memory addr cell
#  type        | -20($fp)    | —        | const char * |    4  | parameter: the C type cell
#  role        | -24($fp)    | —        | const char * |    4  | parameter: the last cell
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
bookkeeping_row:
        addiu $sp, $sp, -24          # -.  prologue: build the frame
        sw   $ra, 20($sp)            #  |  -> -4($fp)
        sw   $fp, 16($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 24           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  name
        sw   $a1, -16($fp)           #  |  where
        sw   $a2, -20($fp)           #  |  type
        sw   $a3, -24($fp)           # -'  role

        # add_row(ROUTINE_ROW_FIRST + routine_rows, name, where, type);
        lw   $t0, routine_rows       # -.  (as above)
        addiu $t0, $t0, ROUTINE_ROW_FIRST #  |
        move $a0, $t0                #  |
        lw   $a1, -12($fp)           #  |
        lw   $a2, -16($fp)           #  |
        lw   $a3, -20($fp)           #  |
        jal  add_row                 # -'
        lw   $t0, routine_rows       # -.  set_cell(ROUTINE_ROW_FIRST +
        addiu $t0, $t0, ROUTINE_ROW_FIRST #  |      routine_rows, 4, "4");
        move $a0, $t0                #  |
        li   $a1, 4                  #  |
        la   $a2, s_4                #  |
        jal  set_cell                # -'
        lw   $t0, routine_rows       # -.  set_cell(ROUTINE_ROW_FIRST +
        addiu $t0, $t0, ROUTINE_ROW_FIRST #  |      routine_rows, 5, role);
        move $a0, $t0                #  |
        li   $a1, 5                  #  |
        lw   $a2, -24($fp)           #  |
        jal  set_cell                # -'
        lw   $t0, routine_rows       # -.  routine_rows++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, routine_rows       # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 24           #  |  pop the frame
        jr   $ra                     # -'


# void function_definition(const char* name, int32_t return_base, int32_t return_depth)
#
#  A function definition, its name and return type already read.
#
#  SYMBOL TABLE (routine: function_definition)
#
#  C variable            | memory addr | register | C type       | bytes | role / notes
#  ----------------------+-------------+----------+--------------+-------+----------------------------
#  name                  | -12($fp)    | —        | const char * |    4  | parameter: the function's name
#  return_base           | -16($fp)    | —        | int32_t      |    4  | parameter: what it returns
#  return_depth          | -20($fp)    | —        | int32_t      |    4  | parameter: its pointer depth
#  parameters            | -24($fp)    | —        | int32_t      |    4  | how many
#  used                  | -28($fp)    | —        | int32_t      |    4  | bytes of frame so far
#  index                 | -32($fp)    | —        | int32_t      |    4  | a parameter or an initializer
#  first_local           | -36($fp)    | —        | int32_t      |    4  | the first parameter's symbol
#  initializer_count     | -40($fp)    | —        | int32_t      |    4  | locals with an initializer
#  initializer_starts[]  | -296($fp)   | —        | int32_t[64]  |  256  | where each declaration starts
#  initializer_lines[]   | -552($fp)   | —        | int32_t[64]  |  256  | its line
#  initializer_symbols[] | -808($fp)   | —        | int32_t[64]  |  256  | its symbol
#  start                 | -812($fp)   | —        | int32_t      |    4  | where a declaration starts
#  saved_position        | -816($fp)   | —        | int32_t      |    4  | where the body is
#  saved_line            | -820($fp)   | —        | int32_t      |    4  | its line
#  title[]               | -916($fp)   | —        | char[96]     |   96  | the table's title, then the last label
#  (saved $ra)           | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp)           | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
function_definition:
        addiu $sp, $sp, -916         # -.  prologue: build the frame
        sw   $ra, 912($sp)           #  |  -> -4($fp)
        sw   $fp, 908($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 916          #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  name
        sw   $a1, -16($fp)           #  |  return_base
        sw   $a2, -20($fp)           # -'  return_depth

        lw   $a0, -12($fp)           # -.  add_symbol(name, SYMBOL_FUNCTION,
        li   $a1, SYMBOL_FUNCTION    #  |      return_base, return_depth);
        lw   $a2, -16($fp)           #  |
        lw   $a3, -20($fp)           #  |
        jal  add_symbol              # -'
        lw   $t0, symbol_count       # -.  global_symbol_count = symbol_count;
        sw   $t0, global_symbol_count # -'
        la   $a0, function_name      # -.  strcpy(function_name, name);
        lw   $a1, -12($fp)           #  |
        jal  strcpy                  # -'
        lw   $t0, -16($fp)           # -.  function_base = return_base;
        sw   $t0, function_base      # -'
        lw   $t0, -20($fp)           # -.  function_depth = return_depth;
        sw   $t0, function_depth     # -'
        lw   $a0, -12($fp)           # -.  if (strcmp(name, "_start") == 0 ||
        la   $a1, s_start            #  |      strcmp(name, "my_main") == 0)
        jal  strcmp                  #  |
        beqz $v0, function_definition_is_main #  |
        lw   $a0, -12($fp)           #  |
        la   $a1, s_my_main          #  |
        jal  strcmp                  #  |
        bnez $v0, function_definition_begin # -'
function_definition_is_main:
        la   $a0, function_name      # -.  strcpy(function_name, "main");
        la   $a1, s_main             #  |
        jal  strcpy                  # -'
function_definition_begin:
        sw   $zero, routine_rows     # routine_rows = 0;
        sw   $zero, loop_depth       # loop_depth = 0;
        la   $a0, s_saved_ra         # -.  bookkeeping_row("(saved $ra)",
        la   $a1, s_4_fp             #  |      "-4($fp)", "code addr",
        la   $a2, s_code_addr        #  |      "return address");
        la   $a3, s_return_address   #  |
        jal  bookkeeping_row         # -'
        la   $a0, s_saved_fp         # -.  bookkeeping_row("(saved $fp)",
        la   $a1, s_8_fp             #  |      "-8($fp)", "frame ptr",
        la   $a2, s_frame_ptr        #  |      "caller's frame pointer");
        la   $a3, s_caller_s_frame_pointer #  |
        jal  bookkeeping_row         # -'
        li   $t0, 8                  # -.  used = 8;
        sw   $t0, -28($fp)           # -'
        sw   $zero, -24($fp)         # parameters = 0;
        lw   $t0, symbol_count       # -.  first_local = symbol_count;
        sw   $t0, -36($fp)           # -'
        jal  next                    # next();  the (
        la   $a0, s_void             # -.  if (is("void"))
        jal  is                      #  |
        beqz $v0, function_definition_parameter # -'
        jal  next                    # next();
function_definition_parameter:
        la   $a0, s_close            # -.  while (!is(")"))
        jal  is                      #  |
        bnez $v0, function_definition_parameters_read # -'
        jal  read_type               # read_type();
        li   $a0, SYMBOL_LOCAL       # -.  declarator(SYMBOL_LOCAL);
        jal  declarator              # -'
        lw   $t0, symbol_count       # -.  if (symbol_count_of[symbol_count -
        addiu $t0, $t0, -1           #  |      1] > 0)
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_count_of($t0) #  |
        blez $t0, function_definition_not_array # -'
        # fail("a parameter cannot be an array: write a pointer");
        la   $a0, s_a_parameter_cannot_be_an # -.  (as above)
        jal  fail                    # -'
function_definition_not_array:
        lw   $t0, symbol_count       # -.  place_local(symbol_count - 1, &used,
        addiu $t0, $t0, -1           #  |      "parameter");
        move $a0, $t0                #  |
        addiu $a1, $fp, -28          #  |
        la   $a2, s_parameter        #  |
        jal  place_local             # -'
        lw   $t0, -24($fp)           # -.  parameters++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -24($fp)           # -'
        la   $a0, s_comma_2          # -.  if (is(","))
        jal  is                      #  |
        beqz $v0, function_definition_parameter # -'
        jal  next                    # next();
        j    function_definition_parameter # (back to the loop's top)
function_definition_parameters_read:
        jal  next                    # next();
        lw   $t0, -24($fp)           # -.  if (parameters > 4)
        ble  $t0, 4, function_definition_prototype # -'
        # fail("more than four parameters");
        la   $a0, s_more_than_four_parameters # -.  (as above)
        jal  fail                    # -'
function_definition_prototype:
        # a declaration: the name is known from here on
        la   $a0, s_semicolon        # -.  if (is(";"))
        jal  is                      #  |
        beqz $v0, function_definition_body # -'
        lw   $t0, global_symbol_count # -.  symbol_count = global_symbol_count;
        sw   $t0, symbol_count       # -'
        jal  next                    # next();
        j    function_definition_return                       # return;
function_definition_body:
        la   $a0, s_open_brace       # -.  expect("{");
        jal  expect                  # -'
        # The declarations at the top of the body lay out the frame.
        sw   $zero, -40($fp)         # initializer_count = 0;
function_definition_declaration:
        jal  is_type_word            # -.  while (is_type_word() ||
        bnez $v0, function_definition_declared #  |      is("static"))
        la   $a0, s_static           #  |
        jal  is                      #  |
        beqz $v0, function_definition_frame # -'
function_definition_declared:
        la   $a0, s_static           # -.  if (is("static"))
        jal  is                      #  |
        beqz $v0, function_definition_local # -'
        # fail("SpimC has no static local: declare it at file scope");
        la   $a0, s_SpimC_has_no_static_local # -.  (as above)
        jal  fail                    # -'
function_definition_local:
        lw   $t0, token_start        # -.  start = token_start;
        sw   $t0, -812($fp)          # -'
        jal  read_type               # read_type();
        li   $a0, SYMBOL_LOCAL       # -.  declarator(SYMBOL_LOCAL);
        jal  declarator              # -'
        lw   $t0, symbol_count       # -.  place_local(symbol_count - 1, &used,
        addiu $t0, $t0, -1           #  |      "local");
        move $a0, $t0                #  |
        addiu $a1, $fp, -28          #  |
        la   $a2, s_local            #  |
        jal  place_local             # -'
        la   $a0, s_comma_2          # -.  if (is(","))
        jal  is                      #  |
        beqz $v0, function_definition_initializer # -'
        # fail("one name per declaration in SpimC");
        la   $a0, s_one_name_per_declaration # -.  (as above)
        jal  fail                    # -'
function_definition_initializer:
        la   $a0, s_equal            # -.  if (is("="))
        jal  is                      #  |
        beqz $v0, function_definition_declaration_end # -'
        # initializer_starts[initializer_count] = start;
        lw   $t0, -40($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -296         #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, -812($fp)          #  |
        sw   $t2, 0($t1)             # -'
        # initializer_lines[initializer_count] = token_line;
        lw   $t0, -40($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -552         #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, token_line         #  |
        sw   $t2, 0($t1)             # -'
        # initializer_symbols[initializer_count] = symbol_count - 1;
        lw   $t0, -40($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -808         #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, symbol_count       #  |
        addiu $t2, $t2, -1           #  |
        sw   $t2, 0($t1)             # -'
        lw   $t0, -40($fp)           # -.  initializer_count++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -40($fp)           # -'
function_definition_skip_initializer:
        la   $a0, s_semicolon        # -.  while (!is(";"))
        jal  is                      #  |
        bnez $v0, function_definition_declaration_end # -'
        jal  next                    # next();
        j    function_definition_skip_initializer # (back to the loop's top)
function_definition_declaration_end:
        la   $a0, s_semicolon        # -.  expect(";");
        jal  expect                  # -'
        j    function_definition_declaration # (back to the loop's top)
function_definition_frame:
        lw   $a0, -28($fp)           # -.  frame_size = word_round(used);
        jal  word_round              #  |
        sw   $v0, frame_size         # -'
        lw   $t0, frame_size         # -.  if (frame_size % 8 != 0)
        rem  $t0, $t0, 8             #  |
        beqz $t0, function_definition_header # -'
        lw   $t0, frame_size         # -.  frame_size = frame_size + 4;
        addiu $t0, $t0, 4            #  |
        sw   $t0, frame_size         # -'
function_definition_header:
        # The routine's header: its SYMBOL TABLE, then the prologue.
        lw   $t0, text_started       # -.  if (!text_started)
        bnez $t0, function_definition_globl # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "\n        .text\n");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_text             #  |
        jal  append                  # -'
        li   $t0, 1                  # -.  text_started = 1;
        sw   $t0, text_started       # -'
function_definition_globl:
        la   $a0, function_name      # -.  if (strcmp(function_name, "main") ==
        la   $a1, s_main             #  |      0)
        jal  strcmp                  #  |
        bnez $v0, function_definition_table # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "        .globl main\n");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_globl_main       #  |
        jal  append                  # -'
function_definition_table:
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      "\n");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
        addiu $a0, $fp, -916         # -.  strcpy(title,
        la   $a1, s_SYMBOL_TABLE_routine #  |      "SYMBOL TABLE (routine: ");
        jal  strcpy                  # -'
        addiu $a0, $fp, -916         # -.  strcpy(&title[strlen(title)],
        jal  strlen                  #  |      function_name);
        addiu $t0, $fp, -916         #  |
        addu $a0, $t0, $v0           #  |  &title[strlen(title)]
        la   $a1, function_name      #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -916         # -.  strcpy(&title[strlen(title)], ")");
        jal  strlen                  #  |
        addiu $t0, $fp, -916         #  |
        addu $a0, $t0, $v0           #  |  &title[strlen(title)]
        la   $a1, s_close            #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -916         # -.  write_table(title,
        li   $a1, ROUTINE_ROW_FIRST  #  |      ROUTINE_ROW_FIRST, routine_rows);
        lw   $a2, routine_rows       #  |
        jal  write_table             # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      function_name);
        li   $a2, CODE_MAX           #  |
        la   $a3, function_name      #  |
        jal  append                  # -'
        la   $a0, code               # -.  append(code, &code_length, CODE_MAX,
        la   $a1, code_length        #  |      ":\n");
        li   $a2, CODE_MAX           #  |
        la   $a3, s_colon_newline    #  |
        jal  append                  # -'
        la   $a0, s_addiu_sp_sp      # -.  op("addiu $sp, $sp, -");
        jal  op                      # -'
        lw   $a0, frame_size         # -.  op_number(frame_size);
        jal  op_number               # -'
        jal  done                    # done();
        la   $a0, s_sw_ra            # -.  op("sw $ra, ");
        jal  op                      # -'
        lw   $t0, frame_size         # -.  op_number(frame_size - 4);
        addiu $a0, $t0, -4           #  |
        jal  op_number               # -'
        la   $a0, s_sp               # -.  op_text("($sp)");
        jal  op_text                 # -'
        la   $a0, s_save_ra_4_fp     # -.  note("save $ra -> -4($fp)");
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_sw_fp            # -.  op("sw $fp, ");
        jal  op                      # -'
        lw   $t0, frame_size         # -.  op_number(frame_size - 8);
        addiu $a0, $t0, -8           #  |
        jal  op_number               # -'
        la   $a0, s_sp               # -.  op_text("($sp)");
        jal  op_text                 # -'
        # note("save the caller's $fp -> -8($fp)");
        la   $a0, s_save_the_caller_s_fp_8_fp # -.  (as above)
        jal  note                    # -'
        jal  done                    # done();
        la   $a0, s_addiu_fp_sp      # -.  op("addiu $fp, $sp, ");
        jal  op                      # -'
        lw   $a0, frame_size         # -.  op_number(frame_size);
        jal  op_number               # -'
        la   $a0, s_fp_top_of_our_frame # -.  note("$fp = top of our frame");
        jal  note                    # -'
        jal  done                    # done();
        sw   $zero, -32($fp)         # index = 0;
function_definition_save:
        lw   $t0, -32($fp)           # -.  while (index < parameters)
        lw   $t1, -24($fp)           #  |
        bge  $t0, $t1, function_definition_prologue_end # -'
        la   $a0, s_sw_a             # -.  op("sw $a");
        jal  op                      # -'
        lw   $a0, -32($fp)           # -.  op_number(index);
        jal  op_number               # -'
        la   $a0, s_comma            # -.  op_text(", ");
        jal  op_text                 # -'
        lw   $t0, -36($fp)           # -.  op_number(symbol_value[first_local +
        lw   $t1, -32($fp)           #  |      index]);
        addu $t0, $t0, $t1           #  |
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_value($t0)  #  |
        jal  op_number               # -'
        la   $a0, s_fp               # -.  op_text("($fp)");
        jal  op_text                 # -'
        lw   $t0, -36($fp)           # -.  note(&names[symbol_name[first_local
        lw   $t1, -32($fp)           #  |      + index]]);
        addu $t0, $t0, $t1           #  |
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $a0, $t1, $t0           #  |
        jal  note                    # -'
        jal  done                    # done();
        lw   $t0, -32($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -32($fp)           # -'
        j    function_definition_save # (back to the loop's top)
function_definition_prologue_end:
        # flush("prologue: build the frame");
        la   $a0, s_prologue_build_the_frame # -.  (as above)
        jal  flush                   # -'
        # The initializers run first, in order, as assignments.
        sw   $zero, -32($fp)         # index = 0;
function_definition_initialize:
        lw   $t0, -32($fp)           # -.  while (index < initializer_count)
        lw   $t1, -40($fp)           #  |
        bge  $t0, $t1, function_definition_statement # -'
        lw   $t0, token_start        # -.  saved_position = token_start;
        sw   $t0, -816($fp)          # -'
        lw   $t0, token_line         # -.  saved_line = token_line;
        sw   $t0, -820($fp)          # -'
        lw   $t0, -32($fp)           # -.  rewind_to(initializer_starts[index],
        sll  $t0, $t0, 2             #  |      initializer_lines[index]);
        addiu $t1, $fp, -296         #  |
        addu $t1, $t1, $t0           #  |
        lw   $a0, 0($t1)             #  |
        addiu $t1, $fp, -552         #  |
        addu $t1, $t1, $t0           #  |
        lw   $a1, 0($t1)             #  |
        jal  rewind_to               # -'
        jal  read_type               # read_type();
        jal  next                    # next();  the name
        la   $a0, s_equal            # -.  expect("=");
        jal  expect                  # -'
        jal  expression              # expression();
        jal  load                    # load();
        # place_symbol = initializer_symbols[index];
        lw   $t0, -32($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -808         #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, 0($t1)             #  |
        sw   $t2, place_symbol       # -'
        li   $a0, PLACE_LOCAL        # -.  store(PLACE_LOCAL, place_symbol,
        lw   $a1, place_symbol       #  |      symbol_base[place_symbol],
        sll  $t0, $a1, 2             #  |      symbol_depth[place_symbol]);
        lw   $a2, symbol_base($t0)   #  |
        lw   $a3, symbol_depth($t0)  #  |
        jal  store                   # -'
        lw   $t0, -32($fp)           # -.  start = initializer_starts[index];
        sll  $t0, $t0, 2             #  |
        addiu $t1, $fp, -296         #  |
        addu $t1, $t1, $t0           #  |
        lw   $t2, 0($t1)             #  |
        sw   $t2, -812($fp)          # -'
        lw   $a0, -812($fp)          # -.  flush_range(start, token_start + 1);
        lw   $a1, token_start        #  |
        addiu $a1, $a1, 1            #  |
        jal  flush_range             # -'
        lw   $a0, -816($fp)          # -.  rewind_to(saved_position,
        lw   $a1, -820($fp)          #  |      saved_line);
        jal  rewind_to               # -'
        lw   $t0, -32($fp)           # -.  index++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -32($fp)           # -'
        j    function_definition_initialize # (back to the loop's top)
function_definition_statement:
        la   $a0, s_close_brace      # -.  while (!is("}"))
        jal  is                      #  |
        bnez $v0, function_definition_close # -'
        lw   $t0, token              # -.  if (token == TOKEN_END)
        bnez $t0, function_definition_inside # -'
        la   $a0, s_missing          # -.  fail("missing }");
        jal  fail                    # -'
function_definition_inside:
        jal  statement_or_block      # statement_or_block();
        j    function_definition_statement # (back to the loop's top)
function_definition_close:
        lw   $t0, global_symbol_count # -.  symbol_count = global_symbol_count;
        sw   $t0, symbol_count       # -'  before next() reads a #define
        jal  next                    # next();
        addiu $a0, $fp, -916         # -.  strcpy(title, function_name);
        la   $a1, function_name      #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -916         # -.  strcpy(&title[strlen(title)],
        jal  strlen                  #  |      "_return");
        addiu $t0, $fp, -916         #  |
        addu $a0, $t0, $v0           #  |  &title[strlen(title)]
        la   $a1, s_return           #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -916         # -.  emit_label(title);
        jal  emit_label              # -'
        la   $a0, s_lw_ra_4_fp       # -.  emit("lw $ra, -4($fp)");
        jal  emit                    # -'
        la   $a0, s_move_sp_fp       # -.  emit("move $sp, $fp");
        jal  emit                    # -'
        la   $a0, s_lw_fp_8_sp       # -.  emit("lw $fp, -8($sp)");
        jal  emit                    # -'
        la   $a0, s_jr_ra            # -.  emit("jr $ra");
        jal  emit                    # -'
        # flush("epilogue: pop the frame and return");
        la   $a0, s_epilogue_pop_the_frame_and # -.  (as above)
        jal  flush                   # -'
function_definition_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 916          #  |  pop the frame
        jr   $ra                     # -'


# void global_variable(int32_t symbol)
#
#  A file-scope variable, its type and name read: its .data entry.
#
#  SYMBOL TABLE (routine: global_variable)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  symbol      | -12($fp)    | —        | int32_t   |    4  | parameter: the variable
#  number[]    | -28($fp)    | —        | char[16]  |   16  | a number in digits
#  count       | -32($fp)    | —        | int32_t   |    4  | values written
#  element     | -36($fp)    | —        | int32_t   |    4  | an element's size, then a value's symbol
#  negative    | -40($fp)    | —        | int32_t   |    4  | a minus sign was read
#  label[]     | -80($fp)    | —        | char[40]  |   40  | a string's label
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
global_variable:
        addiu $sp, $sp, -80          # -.  prologue: build the frame
        sw   $ra, 76($sp)            #  |  -> -4($fp)
        sw   $fp, 72($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 80           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  symbol

        # Every file-scope variable starts on a word boundary, so an int32_t
        #     after
        # a string or a char array is aligned for lw and sw.
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "        .align 2\n");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_align_2          #  |
        jal  append                  # -'
        la   $a0, s_equal            # -.  if (is("="))
        jal  is                      #  |
        beqz $v0, global_variable_no_initializer # -'
        jal  next                    # next();
        # if (token == TOKEN_STRING && symbol_count_of[symbol] > 0)
        lw   $t0, token              # -.  (as above)
        bne  $t0, TOKEN_STRING, global_variable_values #  |
        lw   $t0, -12($fp)           #  |
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_count_of($t0) #  |
        blez $t0, global_variable_string_pointer # -'
        # string_data(&names[symbol_name[symbol]]);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a0, $t0                #  |
        jal  string_data             # -'  char name[] = "..."
        # set_cell(global_rows - 1, 0, &names[symbol_name[symbol]]);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a2, $t0                #  |
        lw   $t0, global_rows        #  |
        addiu $a0, $t0, -1           #  |
        li   $a1, 0                  #  |
        jal  set_cell                # -'
        lw   $t0, -12($fp)           # -.  if (symbol_count_of[symbol] ==
        sll  $t0, $t0, 2             #  |      UNSIZED)
        lw   $t0, symbol_count_of($t0) #  |
        bne  $t0, UNSIZED, global_variable_string_row # -'
        # symbol_count_of[symbol] = string_length + 1;
        lw   $t1, string_length      # -.  (as above)
        addiu $t1, $t1, 1            #  |
        lw   $t0, -12($fp)           #  |
        sll  $t0, $t0, 2             #  |
        sw   $t1, symbol_count_of($t0) # -'
global_variable_string_row:
        lw   $t0, global_rows        # -.  describe(global_rows - 1, symbol,
        addiu $t0, $t0, -1           #  |      "string literal");
        move $a0, $t0                #  |
        lw   $a1, -12($fp)           #  |
        la   $a2, s_string_literal   #  |
        jal  describe                # -'
        lw   $t0, -12($fp)           # -.  if (symbol_count_of[symbol] >
        sll  $t0, $t0, 2             #  |      string_length + 1)
        lw   $t0, symbol_count_of($t0) #  |
        lw   $t1, string_length      #  |
        addiu $t1, $t1, 1            #  |
        ble  $t0, $t1, global_variable_string_done # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "        .space ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_space            #  |
        jal  append                  # -'
        lw   $t0, -12($fp)           # -.  decimal(symbol_count_of[symbol] -
        sll  $t0, $t0, 2             #  |      string_length - 1, number);
        lw   $t0, symbol_count_of($t0) #  |
        lw   $t1, string_length      #  |
        subu $t0, $t0, $t1           #  |
        addiu $t0, $t0, -1           #  |
        move $a0, $t0                #  |
        addiu $a1, $fp, -28          #  |
        jal  decimal                 # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      number);
        li   $a2, DATA_MAX           #  |
        addiu $a3, $fp, -28          #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "\n");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
global_variable_string_done:
        jal  next                    # next();
        j    global_variable_return                       # return;
global_variable_string_pointer:
        # if (token == TOKEN_STRING), a const char *name = "..."
        lw   $t0, token              # -.  (as above)
        bne  $t0, TOKEN_STRING, global_variable_values # -'
        la   $a0, s_string           # -.  make_label("string", string_count,
        lw   $a1, string_count       #  |      "", label);
        la   $a2, s_empty            #  |
        addiu $a3, $fp, -80          #  |
        jal  make_label              # -'
        lw   $t0, string_count       # -.  string_count++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, string_count       # -'
        addiu $a0, $fp, -80          # -.  string_data(label);
        jal  string_data             # -'
        # append(data, &data_length, DATA_MAX, &names[symbol_name[symbol]]);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $t3, $t0                #  |
        la   $a0, data               #  |
        la   $a1, data_length        #  |
        li   $a2, DATA_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      ": .word ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_word             #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      label);
        li   $a2, DATA_MAX           #  |
        addiu $a3, $fp, -80          #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "\n");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
        jal  next                    # next();
        lw   $a0, -12($fp)           # -.  global_row(symbol);
        jal  global_row              # -'
        j    global_variable_return                       # return;
global_variable_values:
        # append(data, &data_length, DATA_MAX, &names[symbol_name[symbol]]);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $t3, $t0                #  |
        la   $a0, data               #  |
        la   $a1, data_length        #  |
        li   $a2, DATA_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      ":");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_colon_2          #  |
        jal  append                  # -'
        # element = element_size(symbol_base[symbol], symbol_depth[symbol] + 1);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_base($t0)   #  |
        lw   $a1, symbol_depth($t0)  #  |
        addiu $a1, $a1, 1            #  |
        jal  element_size            #  |
        sw   $v0, -36($fp)           # -'
        lw   $t0, -36($fp)           # -.  if (element == 1)
        bne  $t0, 1, global_variable_halves # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      " .byte ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_byte             #  |
        jal  append                  # -'
        j    global_variable_list    # (skip the else)
global_variable_halves:
        lw   $t0, -36($fp)           # -.  else if (element == 2)
        bne  $t0, 2, global_variable_words # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      " .half ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_half             #  |
        jal  append                  # -'
        j    global_variable_list    # (skip the else)
global_variable_words:
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      " .word ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_word_2           #  |
        jal  append                  # -'
global_variable_list:
        sw   $zero, -32($fp)         # count = 0;
        la   $a0, s_open_brace       # -.  if (is("{"))
        jal  is                      #  |
        beqz $v0, global_variable_value # -'
        jal  next                    # next();
global_variable_value:
        la   $a0, s_semicolon        # -.  while (!is(";") && !is("}"))
        jal  is                      #  |
        bnez $v0, global_variable_list_end #  |
        la   $a0, s_close_brace      #  |
        jal  is                      #  |
        bnez $v0, global_variable_list_end # -'
        la   $a0, s_open             # -.  if (is("("))
        jal  is                      #  |
        beqz $v0, global_variable_sign # -'
        # a cast: the table's own type decides
        jal  next                    # next();
global_variable_cast:
        jal  is_type_word            # -.  while (is_type_word() || is("*"))
        bnez $v0, global_variable_cast_word #  |
        la   $a0, s_star             #  |
        jal  is                      #  |
        beqz $v0, global_variable_cast_end # -'
global_variable_cast_word:
        jal  next                    # next();
        j    global_variable_cast    # (back to the loop's top)
global_variable_cast_end:
        la   $a0, s_close            # -.  expect(")");
        jal  expect                  # -'
global_variable_sign:
        la   $a0, s_minus            # -.  negative = is("-");
        jal  is                      #  |
        sw   $v0, -40($fp)           # -'
        lw   $t0, -40($fp)           # -.  if (negative)
        beqz $t0, global_variable_kind # -'
        jal  next                    # next();
global_variable_kind:
        lw   $t0, token              # -.  if (token == TOKEN_WORD)
        bne  $t0, TOKEN_WORD, global_variable_literal # -'
        la   $a0, token_text         # -.  element = find_symbol(token_text);
        jal  find_symbol             #  |
        sw   $v0, -36($fp)           # -'
        lw   $t0, -36($fp)           # -.  if (element < 0 ||
        bltz $t0, global_variable_not_constant #  |      symbol_kind[element] ==
        lw   $t0, -36($fp)           #  |      SYMBOL_MACRO ||
        sll  $t0, $t0, 2             #  |
        lw   $t1, symbol_kind($t0)   #  |
        beq  $t1, SYMBOL_MACRO, global_variable_not_constant # -'
        # (symbol_kind[element] == SYMBOL_GLOBAL && symbol_count_of[element] ==
        #     0))  $t1 is still its kind
        bne  $t1, SYMBOL_GLOBAL, global_variable_name_value # -.  (as above)
        lw   $t1, symbol_count_of($t0) #  |
        bnez $t1, global_variable_name_value # -'
global_variable_not_constant:
        # fail("an initializer must be a constant or an array's name");
        la   $a0, s_an_initializer_must_be_a # -.  (as above)
        jal  fail                    # -'
global_variable_name_value:
        lw   $t0, -36($fp)           # -.  token_value = symbol_value[element];
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_value($t0)  #  |
        sw   $t0, token_value        # -'
        j    global_variable_negate  # (skip the else)
global_variable_literal:
        # else if (token != TOKEN_NUMBER && token != TOKEN_CHARACTER)
        lw   $t0, token              # -.  (as above)
        beq  $t0, TOKEN_NUMBER, global_variable_negate #  |
        lw   $t0, token              #  |
        beq  $t0, TOKEN_CHARACTER, global_variable_negate # -'
        # fail("an initializer must be a constant or an array's name");
        la   $a0, s_an_initializer_must_be_a # -.  (as above)
        jal  fail                    # -'
global_variable_negate:
        lw   $t0, -40($fp)           # -.  if (negative)
        beqz $t0, global_variable_comma # -'
        lw   $t0, token_value        # -.  token_value = -token_value;
        subu $t0, $zero, $t0         #  |
        sw   $t0, token_value        # -'
global_variable_comma:
        lw   $t0, -32($fp)           # -.  if (count > 0)
        blez $t0, global_variable_write # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      ", ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_comma            #  |
        jal  append                  # -'
global_variable_write:
        # if (token == TOKEN_WORD && symbol_kind[element] != SYMBOL_CONSTANT)
        lw   $t0, token              # -.  (as above)
        bne  $t0, TOKEN_WORD, global_variable_write_number #  |
        lw   $t0, -36($fp)           #  |
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_kind($t0)   #  |
        beq  $t0, SYMBOL_CONSTANT, global_variable_write_number # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      token_text);
        li   $a2, DATA_MAX           #  |
        la   $a3, token_text         #  |
        jal  append                  # -'  its address
        j    global_variable_written # (skip the else)
global_variable_write_number:
        lw   $a0, token_value        # -.  decimal(token_value, number);
        addiu $a1, $fp, -28          #  |
        jal  decimal                 # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      number);
        li   $a2, DATA_MAX           #  |
        addiu $a3, $fp, -28          #  |
        jal  append                  # -'
global_variable_written:
        lw   $t0, -32($fp)           # -.  count++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, -32($fp)           # -'
        jal  next                    # next();
        la   $a0, s_comma_2          # -.  if (is(","))
        jal  is                      #  |
        beqz $v0, global_variable_value # -'
        jal  next                    # next();
        j    global_variable_value   # (back to the loop's top)
global_variable_list_end:
        la   $a0, s_close_brace      # -.  if (is("}"))
        jal  is                      #  |
        beqz $v0, global_variable_newline # -'
        jal  next                    # next();
global_variable_newline:
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "\n");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
        lw   $t0, -12($fp)           # -.  if (symbol_count_of[symbol] ==
        sll  $t0, $t0, 2             #  |      UNSIZED)
        lw   $t1, symbol_count_of($t0) #  |
        bne  $t1, UNSIZED, global_variable_rest # -'
        lw   $t0, -12($fp)           # -.  symbol_count_of[symbol] = count;
        sll  $t0, $t0, 2             #  |
        lw   $t1, -32($fp)           #  |
        sw   $t1, symbol_count_of($t0) # -'
global_variable_rest:
        lw   $t0, -12($fp)           # -.  if (symbol_count_of[symbol] > count)
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_count_of($t0) #  |
        lw   $t1, -32($fp)           #  |
        ble  $t0, $t1, global_variable_row # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "        .space ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_space            #  |
        jal  append                  # -'
        # decimal((symbol_count_of[symbol] - count) *
        #     element_size(symbol_base[symbol], symbol_depth[symbol] + 1),
        #     number);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |
        lw   $a0, symbol_base($t0)   #  |
        lw   $a1, symbol_depth($t0)  #  |
        addiu $a1, $a1, 1            #  |
        jal  element_size            #  |
        lw   $t0, -12($fp)           #  |
        sll  $t0, $t0, 2             #  |
        lw   $t0, symbol_count_of($t0) #  |
        lw   $t1, -32($fp)           #  |
        subu $t0, $t0, $t1           #  |
        mul  $t0, $t0, $v0           #  |
        move $a0, $t0                #  |
        addiu $a1, $fp, -28          #  |
        jal  decimal                 # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      number);
        li   $a2, DATA_MAX           #  |
        addiu $a3, $fp, -28          #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "\n");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
        j    global_variable_row     # (skip the else)
global_variable_no_initializer:
        lw   $t0, -12($fp)           # -.  if (symbol_count_of[symbol] ==
        sll  $t0, $t0, 2             #  |      UNSIZED)
        lw   $t0, symbol_count_of($t0) #  |
        bne  $t0, UNSIZED, global_variable_space # -'
        # fail("an array written [] needs an initializer");
        la   $a0, s_an_array_written_needs_an # -.  (as above)
        jal  fail                    # -'
global_variable_space:
        # append(data, &data_length, DATA_MAX, &names[symbol_name[symbol]]);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $t3, $t0                #  |
        la   $a0, data               #  |
        la   $a1, data_length        #  |
        li   $a2, DATA_MAX           #  |
        move $a3, $t3                #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      ": .space ");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_space_2          #  |
        jal  append                  # -'
        # decimal(word_round(symbol_bytes(symbol)), number);
        lw   $a0, -12($fp)           # -.  (as above)
        jal  symbol_bytes            #  |
        move $a0, $v0                #  |
        jal  word_round              #  |
        move $a0, $v0                #  |
        addiu $a1, $fp, -28          #  |
        jal  decimal                 # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      number);
        li   $a2, DATA_MAX           #  |
        addiu $a3, $fp, -28          #  |
        jal  append                  # -'
        la   $a0, data               # -.  append(data, &data_length, DATA_MAX,
        la   $a1, data_length        #  |      "\n");
        li   $a2, DATA_MAX           #  |
        la   $a3, s_newline          #  |
        jal  append                  # -'
global_variable_row:
        lw   $a0, -12($fp)           # -.  global_row(symbol);
        jal  global_row              # -'
global_variable_return:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 80           #  |  pop the frame
        jr   $ra                     # -'


# void global_row(int32_t symbol)
#
#  A file-scope variable's row in the global SYMBOL TABLE.
#
#  SYMBOL TABLE (routine: global_row)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  symbol      | -12($fp)    | —        | int32_t   |    4  | parameter: the variable
#  where[]     | -108($fp)   | —        | char[96]  |   96  | the memory addr cell
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
global_row:
        addiu $sp, $sp, -108         # -.  prologue: build the frame
        sw   $ra, 104($sp)           #  |  -> -4($fp)
        sw   $fp, 100($sp)           #  |  -> -8($fp)
        addiu $fp, $sp, 108          #  |  $fp = top of our frame
        sw   $a0, -12($fp)           # -'  symbol

        # strcpy(where, &names[symbol_name[symbol]]);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        addiu $a0, $fp, -108         #  |
        move $a1, $t0                #  |
        jal  strcpy                  # -'
        addiu $a0, $fp, -108         # -.  strcpy(&where[strlen(where)],
        jal  strlen                  #  |      " (.data)");
        addiu $t0, $fp, -108         #  |
        addu $a0, $t0, $v0           #  |  &where[strlen(where)]
        la   $a1, s_data             #  |
        jal  strcpy                  # -'
        # set_cell(global_rows, 0, &names[symbol_name[symbol]]);
        lw   $t0, -12($fp)           # -.  (as above)
        sll  $t0, $t0, 2             #  |  index * 4
        lw   $t0, symbol_name($t0)   #  |
        la   $t1, names              #  |
        addu $t0, $t1, $t0           #  |
        move $a2, $t0                #  |
        lw   $a0, global_rows        #  |
        li   $a1, 0                  #  |
        jal  set_cell                # -'
        lw   $a0, global_rows        # -.  set_cell(global_rows, 1, where);
        li   $a1, 1                  #  |
        addiu $a2, $fp, -108         #  |
        jal  set_cell                # -'
        lw   $a0, global_rows        # -.  set_cell(global_rows, 2, "—");
        li   $a1, 2                  #  |
        la   $a2, s_dash             #  |
        jal  set_cell                # -'
        lw   $a0, global_rows        # -.  describe(global_rows, symbol,
        lw   $a1, -12($fp)           #  |      "file scope");
        la   $a2, s_file_scope       #  |
        jal  describe                # -'
        lw   $t0, global_rows        # -.  global_rows++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, global_rows        # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 108          #  |  pop the frame
        jr   $ra                     # -'


# void header_constant(const char* name, int32_t value)
#
#  A constant whose #define is in a header, which spimcc does not read.
#
#  SYMBOL TABLE (routine: header_constant)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  name        | -12($fp)    | —        | const char * |    4  | parameter: the constant's name
#  value       | -16($fp)    | —        | int32_t      |    4  | parameter: its value
#  (saved $ra) | -4($fp)     | —        | code addr    |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr    |    4  | caller's frame pointer
header_constant:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           #  |  $fp = top of our frame
        sw   $a0, -12($fp)           #  |  name
        sw   $a1, -16($fp)           # -'  value

        lw   $a0, -12($fp)           # -.  add_symbol(name, SYMBOL_CONSTANT,
        li   $a1, SYMBOL_CONSTANT    #  |      BASE_INT32, 0);
        li   $a2, BASE_INT32         #  |
        li   $a3, 0                  #  |
        jal  add_symbol              # -'
        # symbol_value[symbol_count - 1] = value;
        lw   $t0, symbol_count       # -.  (as above)
        addiu $t0, $t0, -1           #  |
        sll  $t0, $t0, 2             #  |
        lw   $t1, -16($fp)           #  |
        sw   $t1, symbol_value($t0)  # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 16           #  |  pop the frame
        jr   $ra                     # -'


# void header_constants(void)
#
#  SYMBOL TABLE (routine: header_constants)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
header_constants:
        addiu $sp, $sp, -8           # -.  prologue: build the frame
        sw   $ra, 4($sp)             #  |  -> -4($fp)
        sw   $fp, 0($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 8            # -'  $fp = top of our frame

        la   $a0, s_true_2           # -.  header_constant("true", 1);
        li   $a1, 1                  #  |
        jal  header_constant         # -'
        la   $a0, s_false_2          # -.  header_constant("false", 0);
        li   $a1, 0                  #  |
        jal  header_constant         # -'
        la   $a0, s_NULL             # -.  header_constant("NULL", 0);
        li   $a1, 0                  #  |
        jal  header_constant         # -'
        la   $a0, s_STDIN            # -.  header_constant("STDIN", 0);
        li   $a1, 0                  #  |
        jal  header_constant         # -'
        la   $a0, s_STDOUT           # -.  header_constant("STDOUT", 1);
        li   $a1, 1                  #  |
        jal  header_constant         # -'
        la   $a0, s_STDERR           # -.  header_constant("STDERR", 2);
        li   $a1, 2                  #  |
        jal  header_constant         # -'
        # spim hands the open flags to Linux, so they are Linux's.
        la   $a0, s_OS_O_RDONLY      # -.  header_constant("OS_O_RDONLY", 0);
        li   $a1, 0                  #  |
        jal  header_constant         # -'
        la   $a0, s_OS_O_WRONLY      # -.  header_constant("OS_O_WRONLY", 1);
        li   $a1, 1                  #  |
        jal  header_constant         # -'
        la   $a0, s_OS_O_CREAT       # -.  header_constant("OS_O_CREAT", 64);
        li   $a1, 64                 #  |
        jal  header_constant         # -'
        la   $a0, s_OS_O_TRUNC       # -.  header_constant("OS_O_TRUNC", 512);
        li   $a1, 512                #  |
        jal  header_constant         # -'
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 8            #  |  pop the frame
        jr   $ra                     # -'


# void translation_unit(void)
#
#  The file: declarations of variables and functions.
#
#  SYMBOL TABLE (routine: translation_unit)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  name[]      | -72($fp)    | —        | char[64]  |   64  | the name declared
#  base        | -76($fp)    | —        | int32_t   |    4  | its base type
#  depth       | -80($fp)    | —        | int32_t   |    4  | its pointer depth
#  start       | -84($fp)    | —        | int32_t   |    4  | where the name is
#  start_line  | -88($fp)    | —        | int32_t   |    4  | its line
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
translation_unit:
        addiu $sp, $sp, -88          # -.  prologue: build the frame
        sw   $ra, 84($sp)            #  |  -> -4($fp)
        sw   $fp, 80($sp)            #  |  -> -8($fp)
        addiu $fp, $sp, 88           # -'  $fp = top of our frame

        jal  next                    # next();
translation_unit_declaration:
        lw   $t0, token              # -.  while (token != TOKEN_END)
        beqz $t0, translation_unit_end # -'
        la   $a0, s_attribute        # -.  if (is("__attribute__"))
        jal  is                      #  |
        beqz $v0, translation_unit_static # -'
        jal  next                    # next();
        la   $a0, s_open             # -.  expect("(");
        jal  expect                  # -'
        la   $a0, s_open             # -.  expect("(");
        jal  expect                  # -'
        jal  next                    # next();
        la   $a0, s_close            # -.  expect(")");
        jal  expect                  # -'
        la   $a0, s_close            # -.  expect(")");
        jal  expect                  # -'
translation_unit_static:
        la   $a0, s_static           # -.  if (is("static"))
        jal  is                      #  |
        beqz $v0, translation_unit_type # -'
        jal  next                    # next();
translation_unit_type:
        jal  is_type_word            # -.  if (!is_type_word())
        bnez $v0, translation_unit_read # -'
        la   $a0, s_expected_a_declaration # -.  fail("expected a declaration");
        jal  fail                    # -'
translation_unit_read:
        jal  read_type               # read_type();
        lw   $t0, type_base          # -.  base = type_base;
        sw   $t0, -76($fp)           # -'
        lw   $t0, type_depth         # -.  depth = type_depth;
        sw   $t0, -80($fp)           # -'
        lw   $t0, token              # -.  if (token != TOKEN_WORD)
        beq  $t0, TOKEN_WORD, translation_unit_name # -'
        la   $a0, s_expected_a_name  # -.  fail("expected a name");
        jal  fail                    # -'
translation_unit_name:
        addiu $a0, $fp, -72          # -.  strcpy(name, token_text);
        la   $a1, token_text         #  |
        jal  strcpy                  # -'
        lw   $t0, token_start        # -.  start = token_start;
        sw   $t0, -84($fp)           # -'
        lw   $t0, token_line         # -.  start_line = token_line;
        sw   $t0, -88($fp)           # -'
        jal  next                    # next();
        la   $a0, s_open             # -.  if (is("("))
        jal  is                      #  |
        beqz $v0, translation_unit_variable # -'
        addiu $a0, $fp, -72          # -.  function_definition(name, base,
        lw   $a1, -76($fp)           #  |      depth);
        lw   $a2, -80($fp)           #  |
        jal  function_definition     # -'
        j    translation_unit_declaration # (back to the loop's top)
translation_unit_variable:
        lw   $a0, -84($fp)           # -.  rewind_to(start, start_line);
        lw   $a1, -88($fp)           #  |
        jal  rewind_to               # -'
        lw   $t0, -76($fp)           # -.  type_base = base;
        sw   $t0, type_base          # -'
        lw   $t0, -80($fp)           # -.  type_depth = depth;
        sw   $t0, type_depth         # -'
        li   $a0, SYMBOL_GLOBAL      # -.  declarator(SYMBOL_GLOBAL);
        jal  declarator              # -'
        lw   $t0, symbol_count       # -.  global_variable(symbol_count - 1);
        addiu $a0, $t0, -1           #  |
        jal  global_variable         # -'
        la   $a0, s_comma_2          # -.  if (is(","))
        jal  is                      #  |
        beqz $v0, translation_unit_semicolon # -'
        # fail("one name per declaration in SpimC");
        la   $a0, s_one_name_per_declaration # -.  (as above)
        jal  fail                    # -'
translation_unit_semicolon:
        la   $a0, s_semicolon        # -.  expect(";");
        jal  expect                  # -'
        lw   $t0, symbol_count       # -.  global_symbol_count = symbol_count;
        sw   $t0, global_symbol_count # -'
        j    translation_unit_declaration # (back to the loop's top)
translation_unit_end:
        lw   $ra, -4($fp)            # -.  epilogue: return to the caller
        lw   $fp, -8($fp)            #  |  restore caller's $fp
        addiu $sp, $sp, 88           #  |  pop the frame
        jr   $ra                     # -'


# __attribute__((noreturn)) void _start(void)
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  c           | -12($fp)    | —        | int32_t   |    4  | the byte just read
#  text_end    | -16($fp)    | —        | int32_t   |    4  | code's length without the global table
#  (saved $ra) | -4($fp)     | —        | code addr |    4  | return address
#  (saved $fp) | -8($fp)     | —        | frame ptr |    4  | caller's frame pointer
main:
        addiu $sp, $sp, -16          # -.  prologue: build the frame
        sw   $ra, 12($sp)            #  |  -> -4($fp)
        sw   $fp, 8($sp)             #  |  -> -8($fp)
        addiu $fp, $sp, 16           # -'  $fp = top of our frame

        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |  -1 at EOF
        sw   $v0, -12($fp)           # -'
main_read:
        lw   $t0, -12($fp)           # -.  while (c != -1)
        beq  $t0, -1, main_compile   # -'
        lw   $t0, source_length      # -.  if (source_length >= SOURCE_MAX - 1)
        blt  $t0, SOURCE_LAST, main_keep # -'
        la   $a0, s_source_too_large # -.  fail("source too large");
        jal  fail                    # -'
main_keep:
        lw   $t0, -12($fp)           # -.  source[source_length] = (char)c;
        lw   $t1, source_length      #  |
        sb   $t0, source($t1)        # -'
        lw   $t0, source_length      # -.  source_length++;
        addiu $t0, $t0, 1            #  |
        sw   $t0, source_length      # -'
        li   $v0, 12                 # -.  c = read_char();
        syscall                      #  |
        sw   $v0, -12($fp)           # -'
        j    main_read               # (back to the loop's top)
main_compile:
        li   $t0, 1                  # -.  line = 1;
        sw   $t0, line               # -'
        jal  header_constants        # header_constants();
        jal  translation_unit        # translation_unit();
        lw   $t0, code_length        # -.  text_end = code_length;
        sw   $t0, -16($fp)           # -'
        lw   $t0, global_rows        # -.  if (global_rows == 0)
        bnez $t0, main_write         # -'
        li   $a0, 0                  # -.  add_row(0, "(none)", "—", "—");
        la   $a1, s_none             #  |
        la   $a2, s_dash             #  |
        la   $a3, s_dash             #  |
        jal  add_row                 # -'
        li   $a0, 0                  # -.  set_cell(0, 4, "—");
        li   $a1, 4                  #  |
        la   $a2, s_dash             #  |
        jal  set_cell                # -'
        li   $a0, 0                  # -.  set_cell(0, 5, "no file-scope data");
        li   $a1, 5                  #  |
        la   $a2, s_no_file_scope_data #  |
        jal  set_cell                # -'
        li   $t0, 1                  # -.  global_rows = 1;
        sw   $t0, global_rows        # -'
main_write:
        # write_table("SYMBOL TABLE (global)", 0, global_rows);
        la   $a0, s_SYMBOL_TABLE_global # -.  (as above)
        li   $a1, 0                  #  |
        lw   $a2, global_rows        #  |
        jal  write_table             # -'
        # print_string("# Compiled by spimcc (examples/src/lang/spimcc) from
        #     SpimC.\n#\n");
        la   $a0, s_Compiled_by_spimcc # -.  (as above)
        li   $v0, 4                  #  |
        syscall                      # -'
        lw   $t0, -16($fp)           # -.  print_string(&code[text_end]);
        la   $t1, code               #  |
        addu $a0, $t1, $t0           #  |
        li   $v0, 4                  #  |
        syscall                      # -'
        la   $a0, s_data_2           # -.  print_string("\n        .data\n");
        li   $v0, 4                  #  |
        syscall                      # -'
        la   $a0, data               # -.  print_string(data);
        li   $v0, 4                  #  |
        syscall                      # -'
        lw   $t0, -16($fp)           # -.  code[text_end] = 0;
        sb   $zero, code($t0)        # -'
        la   $a0, code               # -.  print_string(code);
        li   $v0, 4                  #  |
        syscall                      # -'
        li   $a0, 0                  # -.  os_exit(0);
        li   $v0, 17                 #  |
        syscall                      # -'
