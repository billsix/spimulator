#==============================================================
# bsearch-demo.asm — exercise libstdlib's bsearch on a sorted
# int array.  Byte-identical stdout to bsearch-demo.c.
#
# Load order:
#   spimulator -f libctype.asm -f libstdlib.asm -f bsearch-demo.asm
#
# This demo also teaches the caller side of the 5th-arg ABI:
# setting up `cmp` at 16($sp) before `jal bsearch`.  See the
# header block in libstdlib.asm for the bsearch side.
#==============================================================
#
# STACK-VISIBLE STYLE: main's C locals — the keys cursor k, the end
# pointer, the current key value (its address is passed to bsearch),
# and the result pointer found — live in -N($fp) stack slots; a scratch
# register holds only a working COPY.  main saves $ra for the bsearch
# calls.  The OUTGOING-ARGUMENT area stays at the bottom of the frame
# addressed via $sp, per the O32 calling convention: args 1-4 ride in
# $a0-$a3 and the 5th arg (the cmp pointer) sits at 16($sp), which is
# exactly where bsearch reads it.  int_cmp is a leaf comparator; data/
# keys are file-scope data.  No #CANONICAL: a driver that `jal`s into
# libstdlib can't be assembled standalone by the value-checker;
# golden-tested via run-demo.sh.
# Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable  | memory addr     | register | C type      | bytes | role / notes
#  ------------+-----------------+----------+-------------+-------+----------------------------
#  data[]      | data (.data)    | —        | int32_t[10] |   40  | the sorted array searched
#  N           | N (.data)       | —        | int32_t     |   4   | the C's #define, kept as a word (10)
#  keys[]      | keys (.data)    | —        | int32_t[9]  |   36  | the query keys
#  N_KEYS      | N_KEYS (.data)  | —        | int32_t     |   4   | the C's #define, kept as a word (9)
#  fmt_pre     | fmt_pre (.data) | —        | char[9]     |   9   | string literal
#  fmt_eq      | fmt_eq (.data)  | —        | char[5]     |   5   | string literal
#  fmt_idx     | fmt_idx (.data) | —        | char[5]     |   5   | string literal
#  fmt_nf      | fmt_nf (.data)  | —        | char[10]    |   10  | string literal
#  fmt_nl      | fmt_nl (.data)  | —        | char[2]     |   2   | print_char('\n') as a string
#
#  SYMBOL TABLE (routine: main)
#
#  C variable    | memory addr | register   | C type    | bytes | role / notes
#  --------------+-------------+------------+-----------+-------+----------------------------
#  k             | -12($fp)    | $t0 (copy) | int32_t * |   4   | cursor walking keys[]: the C's i, as &keys[i]
#  end           | -16($fp)    | $t1 (copy) | int32_t * |   4   | &keys[N_KEYS] (loop bound)
#  key           | -20($fp)    | $t2 (copy) | int32_t   |   4   | *k; its ADDRESS ($fp-20) is bsearch arg 1
#  found         | -24($fp)    | $v0 (copy) | int32_t * |   4   | bsearch return (stored when non-NULL)
#  cmp (5th arg) | 16($sp)     | —          | fn ptr    |   4   | int_cmp — O32 outgoing-arg slot bsearch reads
#  (saved $ra)   | -4($fp)     | —          | code addr |   4   | across the jal bsearch calls
#  (saved $fp)   | -8($fp)     | —          | frame ptr |   4   | caller's frame pointer
#
#  SNAPSHOT (loop over keys; querying key = 47, which is data[4])
#
#        main's stack frame               scratch / ABI area
#   +-----------------------------+      +-----------------------------+
#   | -4  saved $ra               |      | $a0 = $fp-20 (&key)
#   | -8  saved $fp               |      | $a1 = &data, $a2 = 10, $a3=4
#   | -12 k    = &keys[1]         |      | 16($sp) = &int_cmp (5th arg)
#   | -16 end  = &keys[9]         |      +-----------------------------+
#   | -20 key  = 47               |
#   | -24 found  = &data[4]       |
#   |  ... 16($sp): cmp ptr ...   |
#   +-----------------------------+
#         $sp = $fp - 48
#
#   bsearch returns &data[4]; found - data = (&data[4]-data)/4 = 4, so the
#   line "bsearch(47) = idx 4" prints.

        .data
        .align  2
data:    .word   5, 12, 23, 34, 47, 56, 67, 78, 89, 100
N:       .word   10

keys:    .word   5, 47, 100, 23, 89, 50, 0, 200, 13
N_KEYS:  .word   9

# Format strings
fmt_pre: .asciiz "bsearch("
fmt_eq:  .asciiz ") = "
fmt_idx: .asciiz "idx "
fmt_nf:  .asciiz "not found"
fmt_nl:  .asciiz "\n"

        .text

#--------------------------------------------------------------
# int_cmp(a, b) — return *(int32_t*)a - *(int32_t*)b
#
# Leaf comparator for bsearch.  Same calling convention as any
# C function: args in $a0 / $a1, result in $v0, $ra preserved.
# Will be `jalr`d by bsearch (not jal'd).
#
# int int_cmp(const void* a, const void* b)
#
#  SYMBOL TABLE (routine: int_cmp — leaf, register-based)
#
#  C variable | memory addr | register | C type       | bytes | role / notes
#  -----------+-------------+----------+--------------+-------+----------------------------
#  a          | —           | $a0      | const void * |   4   | points at the key
#  b          | —           | $a1      | const void * |   4   | points at the candidate element
#  ia         | —           | $t0      | int32_t      |   4   | *(const int32_t*)a
#  ib         | —           | $t1      | int32_t      |   4   | *(const int32_t*)b
#  (return)   | —           | $v0      | int32_t      |   4   | ia - ib: <0, 0 or >0
#
#  .globl only so this table names a routine the checker and the
#  teaching mode can find.
#--------------------------------------------------------------
        .globl  int_cmp
# doc-region-begin int_cmp
int_cmp:
        lw      $t0, 0($a0)         # int32_t ia = *(const int32_t*)a;
        lw      $t1, 0($a1)         # int32_t ib = *(const int32_t*)b;
        subu    $v0, $t0, $t1       # -.  return ia - ib;
        jr      $ra                 # -'
# doc-region-end int_cmp

#--------------------------------------------------------------
# main — loop over keys[], call bsearch on each, print the
# result (index or "not found").
#--------------------------------------------------------------
        .globl  main
# void _start(void)
main:
        # ---- prologue: 48-byte frame.  Low 0..16($sp) is the O32
        #      outgoing-argument area (shadow + the 5th arg); named
        #      locals live at -N($fp). -------------------------------
        addiu   $sp, $sp, -48
        sw      $ra, 44($sp)        # -> -4($fp)
        sw      $fp, 40($sp)        # -> -8($fp)
        addiu   $fp, $sp, 48

        # Stash the cmp pointer at 16($sp) — bsearch reads its 5th arg
        # from this exact slot.  Set once; doesn't change.
        la      $t0, int_cmp        # -.  (bsearch's 5th arg, int_cmp, set once)
        sw      $t0, 16($sp)        # -'

        # k = keys;  end = &keys[N_KEYS];
        la      $t0, keys           # -.  k = keys;  (the C's i = 0)
        sw      $t0, -12($fp)       # -'
        lw      $t1, N_KEYS         # -.  end = &keys[N_KEYS];
        sll     $t1, $t1, 2         #  |  N_KEYS * 4 bytes
        addu    $t1, $t0, $t1       #  |  &keys[N_KEYS]
        sw      $t1, -16($fp)       # -'

loop:
        lw      $t0, -12($fp)       # -.  for (...; i < N_KEYS; ...)  (k < end)
        lw      $t1, -16($fp)       #  |  end
        bge     $t0, $t1, done      # -'  k >= end -> done

        # key = *k;   (copy out so we can pass its address)
        lw      $t2, 0($t0)         # -.  key = keys[i];  (*k)
        sw      $t2, -20($fp)       # -'

        # print "bsearch("
        la      $a0, fmt_pre        # -.  print_string(fmt_pre);
        li      $v0, 4              #  |
        syscall                     # -'
        # print the key value
        lw      $a0, -20($fp)       # -.  print_int(key);
        li      $v0, 1              #  |
        syscall                     # -'
        # print ") = "
        la      $a0, fmt_eq         # -.  print_string(fmt_eq);
        li      $v0, 4              #  |
        syscall                     # -'

        # found = bsearch(&key, data, N, sizeof(int32_t), int_cmp);
        # 5th arg (int_cmp ptr) already at 16($sp).
        addiu   $a0, $fp, -20       # -.  found = (int32_t*)bsearch(&key, ...);
        la      $a1, data           #  |  data
        lw      $a2, N              #  |  N
        li      $a3, 4              #  |  sizeof(int32_t)
        jal     bsearch             # -'  int_cmp waits at 16($sp)
        beqz    $v0, not_found      # if (found)  (NULL -> not_found)

        # Found — stash the pointer (prints below clobber $t*).
        sw      $v0, -24($fp)       # found  (kept: the prints clobber $v0)
        la      $a0, fmt_idx        # -.  print_string(fmt_idx);
        li      $v0, 4              #  |
        syscall                     # -'
        # index = (found - data) / sizeof(int32_t)
        lw      $t0, -24($fp)       # -.  print_int((int32_t)(found - data));
        la      $t1, data           #  |
        subu    $t0, $t0, $t1       #  |  found - data, in bytes
        srl     $t0, $t0, 2         #  |  / sizeof(int32_t)
        move    $a0, $t0            #  |
        li      $v0, 1              #  |
        syscall                     # -'
        j       after               # } else {

not_found:
        la      $a0, fmt_nf         # -.  print_string(fmt_nf);
        li      $v0, 4              #  |
        syscall                     # -'

after:
        # Newline.
        la      $a0, fmt_nl         # -.  print_char('\n');  (as a string)
        li      $v0, 4              #  |
        syscall                     # -'

        # k++  (next key: advance one int)
        lw      $t0, -12($fp)       # -.  k++  (i++)
        addiu   $t0, $t0, 4         #  |  advance one int
        sw      $t0, -12($fp)       # -'
        j       loop

done:
        # ---- epilogue ----------------------------------------------
        li      $v0, 0
        lw      $ra, -4($fp)
        lw      $fp, -8($fp)
        addiu   $sp, $sp, 48
        jr      $ra
