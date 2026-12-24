#==============================================================
# str-demo.asm — exercise every libstr function over a fixed set
# of hardcoded subcases.  One line per subcase:
#
#     strcmp_eq=PASS
#     memmove_bwd_overlap=PASS
#
# Produces output byte-for-byte identical to str-demo.c (which
# generates the golden, str-demo.expected).  Each subcase calls a
# libstr routine, compares the result to its known-correct value,
# and reports PASS/FAIL — since the library is correct, every line
# is PASS.
#
# Load alongside libstr.asm:
#   spimulator -f libstr.asm -f str-demo.asm
# The forward references to libstr's globals (strlen, strcmp, ...)
# resolve at load time because spim's symbol table accumulates
# across -f files.
#==============================================================
#
# STACK-VISIBLE STYLE: this driver has NO C local variables — it is a
# straight-line sequence of libstr calls, each computing a transient
# PASS/FAIL in $a1 and reporting it at once.  main saves $ra on its
# frame for the many `jal`s.  report is a leaf helper; the work buffers
# (buf, mm_*) are file-scope data in .data.  No #CANONICAL: a driver
# that `jal`s into libstr can't be assembled standalone by the value-
# checker; golden-tested via run-demo.sh.
# Style reference: tasks/reference/mips-asm-teaching-style.md
#
#  SYMBOL TABLE (global)
#
#  C variable        | memory addr    | register | C type   | bytes | role / notes
#  ------------------+----------------+----------+----------+-------+----------------------------
#  (subcase labels)  | lbl_* (.data)  | —        | char[]   |       | the name strings passed to report
#  (string literals) | s_* (.data)    | —        | char[]   |       | the test inputs, plus "=PASS\n" / "=FAIL\n"
#  buf[]             | buf (.data)    | —        | char[16] |   16  | file scope: the strcpy/strncpy/memcpy/memset target
#  mm_fwd[]          | mm_fwd (.data) | —        | char[7]  |   7   | file scope: abcdef, memmove forward overlap
#  mm_bwd[]          | mm_bwd (.data) | —        | char[7]  |   7   | file scope: abcdef, memmove backward overlap
#  mm_dst[]          | mm_dst (.data) | —        | char[8]  |   8   | file scope: memmove non-overlapping target
#
#  SYMBOL TABLE (routine: main)
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  (none)      | —           | —        | —         |   —   | no stack locals: the C's buffers are file-scope (global table), its s and m are s_hello
#  (saved $ra) | -4($fp)     | —        | code addr |   4   | across the many jal <libstr fn> / jal report
#  (saved $fp) | -8($fp)     | —        | frame ptr |   4   | caller's frame pointer

        .data
# ---- subcase labels (printed verbatim, then "=PASS"/"=FAIL") ----
lbl_strlen_empty:        .asciiz "strlen_empty"
lbl_strlen_hello:        .asciiz "strlen_hello"
lbl_strcmp_eq:           .asciiz "strcmp_eq"
lbl_strcmp_lt:           .asciiz "strcmp_lt"
lbl_strcmp_gt:           .asciiz "strcmp_gt"
lbl_strcmp_prefix:       .asciiz "strcmp_prefix"
lbl_strncmp_eq:          .asciiz "strncmp_eq"
lbl_strncmp_diff:        .asciiz "strncmp_diff"
lbl_strcpy_basic:        .asciiz "strcpy_basic"
lbl_strncpy_pad:         .asciiz "strncpy_pad"
lbl_strncpy_trunc:       .asciiz "strncpy_trunc"
lbl_strchr_found:        .asciiz "strchr_found"
lbl_strchr_notfound:     .asciiz "strchr_notfound"
lbl_strchr_nul:          .asciiz "strchr_nul"
lbl_memchr_found:        .asciiz "memchr_found"
lbl_memchr_notfound:     .asciiz "memchr_notfound"
lbl_memchr_bounded:      .asciiz "memchr_bounded"
lbl_memcpy_basic:        .asciiz "memcpy_basic"
lbl_memcpy_size0:        .asciiz "memcpy_size0"
lbl_memset_fill:         .asciiz "memset_fill"
lbl_memset_zero:         .asciiz "memset_zero"
lbl_memmove_fwd:         .asciiz "memmove_fwd_overlap"
lbl_memmove_bwd:         .asciiz "memmove_bwd_overlap"
lbl_memmove_nonoverlap:  .asciiz "memmove_nonoverlap"

# ---- test strings (read-only inputs) ----
s_empty:    .asciiz ""
s_hello:    .asciiz "hello"
s_abc:      .asciiz "abc"
s_abd:      .asciiz "abd"
s_ab:       .asciiz "ab"
s_abcXX:    .asciiz "abcXX"
s_abcYY:    .asciiz "abcYY"
s_hi:       .asciiz "hi"
s_abcdef:   .asciiz "abcdef"
s_xyz:      .asciiz "xyz"
s_ZZ:       .asciiz "ZZ"

# ---- PASS/FAIL suffixes ----
s_pass:     .asciiz "=PASS\n"
s_fail:     .asciiz "=FAIL\n"

# ---- mutable work buffers ----
        .align  2
buf:        .space  16
mm_fwd:     .asciiz "abcdef"        # mutated in place by memmove
mm_bwd:     .asciiz "abcdef"        # mutated in place by memmove
mm_dst:     .space  8

        .text
        .globl  main
# void _start(void)
main:
        # ---- prologue: save $ra (and $fp) across the many jals -----
        addiu   $sp, $sp, -8
        sw      $ra, 4($sp)         # -> -4($fp)
        sw      $fp, 0($sp)         # -> -8($fp)
        addiu   $fp, $sp, 8

        # ---- strlen_empty: strlen(s_empty) == 0 ----
        la      $a0, s_empty        # -.  report(lbl_strlen_empty, ...);
        jal     strlen              #  |  strlen(...) -> $v0
        sltiu   $a1, $v0, 1         #  |  ok: strlen(s_empty) == 0
        la      $a0, lbl_strlen_empty #  |  "strlen_empty"
        jal     report              # -'

        # ---- strlen_hello: strlen(s_hello) == 5 ----
        la      $a0, s_hello        # -.  report(lbl_strlen_hello, ...);
        jal     strlen              #  |  strlen(...) -> $v0
        li      $t0, 5              #  |
        seq     $a1, $v0, $t0       #  |  ok: strlen(s_hello) == 5
        la      $a0, lbl_strlen_hello #  |  "strlen_hello"
        jal     report              # -'

        # ---- strcmp_eq: strcmp(s_abc,s_abc) == 0 ----
        la      $a0, s_abc          # -.  report(lbl_strcmp_eq, ...);
        la      $a1, s_abc          #  |
        jal     strcmp              #  |  strcmp(...) -> $v0
        seq     $a1, $v0, $zero     #  |  ok: strcmp(s_abc, s_abc) == 0
        la      $a0, lbl_strcmp_eq  #  |  "strcmp_eq"
        jal     report              # -'

        # ---- strcmp_lt: strcmp(s_abc,s_abd) < 0 ----
        la      $a0, s_abc          # -.  report(lbl_strcmp_lt, ...);
        la      $a1, s_abd          #  |
        jal     strcmp              #  |  strcmp(...) -> $v0
        slt     $a1, $v0, $zero     #  |  ok: strcmp(s_abc, s_abd) < 0
        la      $a0, lbl_strcmp_lt  #  |  "strcmp_lt"
        jal     report              # -'

        # ---- strcmp_gt: strcmp(s_abd,s_abc) > 0 ----
        la      $a0, s_abd          # -.  report(lbl_strcmp_gt, ...);
        la      $a1, s_abc          #  |
        jal     strcmp              #  |  strcmp(...) -> $v0
        slt     $a1, $zero, $v0     #  |  ok: strcmp(s_abd, s_abc) > 0
        la      $a0, lbl_strcmp_gt  #  |  "strcmp_gt"
        jal     report              # -'

        # ---- strcmp_prefix: strcmp(s_abc,s_ab) > 0 ----
        la      $a0, s_abc          # -.  report(lbl_strcmp_prefix, ...);
        la      $a1, s_ab           #  |
        jal     strcmp              #  |  strcmp(...) -> $v0
        slt     $a1, $zero, $v0     #  |  ok: strcmp(s_abc, s_ab) > 0
        la      $a0, lbl_strcmp_prefix #  |  "strcmp_prefix"
        jal     report              # -'

        # ---- strncmp_eq: strncmp(s_abcXX,s_abcYY,3) == 0 ----
        la      $a0, s_abcXX        # -.  report(lbl_strncmp_eq, ...);
        la      $a1, s_abcYY        #  |
        li      $a2, 3              #  |
        jal     strncmp             #  |  strncmp(...) -> $v0
        seq     $a1, $v0, $zero     #  |  ok: strncmp(s_abcXX, s_abcYY, 3) == 0
        la      $a0, lbl_strncmp_eq #  |  "strncmp_eq"
        jal     report              # -'

        # ---- strncmp_diff: strncmp(s_abc,s_abd,3) < 0 ----
        la      $a0, s_abc          # -.  report(lbl_strncmp_diff, ...);
        la      $a1, s_abd          #  |
        li      $a2, 3              #  |
        jal     strncmp             #  |  strncmp(...) -> $v0
        slt     $a1, $v0, $zero     #  |  ok: strncmp(s_abc, s_abd, 3) < 0
        la      $a0, lbl_strncmp_diff #  |  "strncmp_diff"
        jal     report              # -'

        # ---- strcpy_basic: strcpy(buf,s_hello); strcmp(buf,s_hello)==0 ----
        la      $a0, buf            # -.  strcpy(buf, s_hello);
        la      $a1, s_hello        #  |
        jal     strcpy              # -'  strcpy(...): result unused
        la      $a0, buf            # -.  report(lbl_strcpy_basic, ...);
        la      $a1, s_hello        #  |
        jal     strcmp              #  |  strcmp(...) -> $v0
        seq     $a1, $v0, $zero     #  |  ok: strcmp(buf, s_hello) == 0
        la      $a0, lbl_strcpy_basic #  |  "strcpy_basic"
        jal     report              # -'

        # ---- strncpy_pad: strncpy(buf,s_hi,5) -> 'h','i',0,0,0 ----
        la      $a0, buf            # -.  strncpy(buf, s_hi, 5);
        la      $a1, s_hi           #  |
        li      $a2, 5              #  |
        jal     strncpy             # -'  strncpy(...): result unused
        la      $t3, buf            # -.  report(lbl_strncpy_pad, ...);
        lbu     $t0, 0($t3)         #  |  buf[0]
        li      $t1, 'h'            #  |
        seq     $a1, $t0, $t1       #  |  == 'h'
        lbu     $t0, 1($t3)         #  |  buf[1]
        li      $t1, 'i'            #  |
        seq     $t2, $t0, $t1       #  |  == 'i'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 2($t3)         #  |  buf[2]
        seq     $t2, $t0, $zero     #  |  == 0
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 3($t3)         #  |  buf[3]
        seq     $t2, $t0, $zero     #  |  == 0
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 4($t3)         #  |  buf[4]
        seq     $t2, $t0, $zero     #  |  == 0
        and     $a1, $a1, $t2       #  |  &&
        la      $a0, lbl_strncpy_pad #  |  "strncpy_pad"
        jal     report              # -'

        # ---- strncpy_trunc: strncpy(buf,s_hello,3) -> 'h','e','l' ----
        la      $a0, buf            # -.  strncpy(buf, s_hello, 3);
        la      $a1, s_hello        #  |
        li      $a2, 3              #  |
        jal     strncpy             # -'  strncpy(...): result unused
        la      $t3, buf            # -.  report(lbl_strncpy_trunc, ...);
        lbu     $t0, 0($t3)         #  |  buf[0]
        li      $t1, 'h'            #  |
        seq     $a1, $t0, $t1       #  |  == 'h'
        lbu     $t0, 1($t3)         #  |  buf[1]
        li      $t1, 'e'            #  |
        seq     $t2, $t0, $t1       #  |  == 'e'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 2($t3)         #  |  buf[2]
        li      $t1, 'l'            #  |
        seq     $t2, $t0, $t1       #  |  == 'l'
        and     $a1, $a1, $t2       #  |  &&
        la      $a0, lbl_strncpy_trunc #  |  "strncpy_trunc"
        jal     report              # -'

        # ---- strchr_found: strchr(s_hello,'l') == &s_hello[2] ----
        la      $a0, s_hello        # -.  report(lbl_strchr_found, ...);
        li      $a1, 'l'            #  |
        jal     strchr              #  |  strchr(...) -> $v0
        la      $t0, s_hello        #  |
        addiu   $t0, $t0, 2         #  |
        seq     $a1, $v0, $t0       #  |  ok: strchr(s, 'l') == s + 2
        la      $a0, lbl_strchr_found #  |  "strchr_found"
        jal     report              # -'

        # ---- strchr_notfound: strchr(s_hello,'z') == NULL ----
        la      $a0, s_hello        # -.  report(lbl_strchr_notfound, ...);
        li      $a1, 'z'            #  |
        jal     strchr              #  |  strchr(...) -> $v0
        seq     $a1, $v0, $zero     #  |  ok: strchr(s, 'z') == NULL
        la      $a0, lbl_strchr_notfound #  |  "strchr_notfound"
        jal     report              # -'

        # ---- strchr_nul: strchr(s_hello,'\0') == &s_hello[5] ----
        la      $a0, s_hello        # -.  report(lbl_strchr_nul, ...);
        li      $a1, 0              #  |
        jal     strchr              #  |  strchr(...) -> $v0
        la      $t0, s_hello        #  |
        addiu   $t0, $t0, 5         #  |
        seq     $a1, $v0, $t0       #  |  ok: strchr(s, '\0') == s + 5
        la      $a0, lbl_strchr_nul #  |  "strchr_nul"
        jal     report              # -'

        # ---- memchr_found: memchr(s_hello,'l',5) == &s_hello[2] ----
        la      $a0, s_hello        # -.  report(lbl_memchr_found, ...);
        li      $a1, 'l'            #  |
        li      $a2, 5              #  |
        jal     memchr              #  |  memchr(...) -> $v0
        la      $t0, s_hello        #  |
        addiu   $t0, $t0, 2         #  |
        seq     $a1, $v0, $t0       #  |  ok: memchr(m, 'l', 5) == m + 2
        la      $a0, lbl_memchr_found #  |  "memchr_found"
        jal     report              # -'

        # ---- memchr_notfound: memchr(s_hello,'z',5) == NULL ----
        la      $a0, s_hello        # -.  report(lbl_memchr_notfound, ...);
        li      $a1, 'z'            #  |
        li      $a2, 5              #  |
        jal     memchr              #  |  memchr(...) -> $v0
        seq     $a1, $v0, $zero     #  |  ok: memchr(m, 'z', 5) == NULL
        la      $a0, lbl_memchr_notfound #  |  "memchr_notfound"
        jal     report              # -'

        # ---- memchr_bounded: memchr(s_hello,'o',3) == NULL ('o' past n) ----
        la      $a0, s_hello        # -.  report(lbl_memchr_bounded, ...);
        li      $a1, 'o'            #  |
        li      $a2, 3              #  |
        jal     memchr              #  |  memchr(...) -> $v0
        seq     $a1, $v0, $zero     #  |  ok: memchr(m, 'o', 3) == NULL
        la      $a0, lbl_memchr_bounded #  |  "memchr_bounded"
        jal     report              # -'

        # ---- memcpy_basic: memcpy(buf,s_abcdef,6) -> 'a'..'f' ----
        la      $a0, buf            # -.  memcpy(buf, s_abcdef, 6);
        la      $a1, s_abcdef       #  |
        li      $a2, 6              #  |
        jal     memcpy              # -'  memcpy(...): result unused
        la      $t3, buf            # -.  report(lbl_memcpy_basic, ...);
        lbu     $t0, 0($t3)         #  |  buf[0]
        li      $t1, 'a'            #  |
        seq     $a1, $t0, $t1       #  |  == 'a'
        lbu     $t0, 3($t3)         #  |  buf[3]
        li      $t1, 'd'            #  |
        seq     $t2, $t0, $t1       #  |  == 'd'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 5($t3)         #  |  buf[5]
        li      $t1, 'f'            #  |
        seq     $t2, $t0, $t1       #  |  == 'f'
        and     $a1, $a1, $t2       #  |  &&
        la      $a0, lbl_memcpy_basic #  |  "memcpy_basic"
        jal     report              # -'

        # ---- memcpy_size0: memcpy(buf,s_ZZ,0) leaves buf[0]=='a' ----
        la      $a0, buf            # -.  memcpy(buf, s_ZZ, 0);
        la      $a1, s_ZZ           #  |
        li      $a2, 0              #  |
        jal     memcpy              # -'  memcpy(...): result unused
        la      $t3, buf            # -.  report(lbl_memcpy_size0, buf[0] == 'a');
        lbu     $t0, 0($t3)         #  |  buf[0]
        li      $t1, 'a'            #  |
        seq     $a1, $t0, $t1       #  |  == 'a'
        la      $a0, lbl_memcpy_size0 #  |  "memcpy_size0"
        jal     report              # -'

        # ---- memset_fill: memset(buf,'x',4) -> 'x','x','x','x' ----
        la      $a0, buf            # -.  memset(buf, 'x', 4);
        li      $a1, 'x'            #  |
        li      $a2, 4              #  |
        jal     memset              # -'  memset(...): result unused
        la      $t3, buf            # -.  report(lbl_memset_fill, ...);
        li      $t1, 'x'            #  |
        lbu     $t0, 0($t3)         #  |  buf[0]
        seq     $a1, $t0, $t1       #  |  == 'x'
        lbu     $t0, 1($t3)         #  |  buf[1]
        seq     $t2, $t0, $t1       #  |  == 'x'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 2($t3)         #  |  buf[2]
        seq     $t2, $t0, $t1       #  |  == 'x'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 3($t3)         #  |  buf[3]
        seq     $t2, $t0, $t1       #  |  == 'x'
        and     $a1, $a1, $t2       #  |  &&
        la      $a0, lbl_memset_fill #  |  "memset_fill"
        jal     report              # -'

        # ---- memset_zero: memset(buf,0,3) -> 0,0,0 ----
        la      $a0, buf            # -.  memset(buf, 0, 3);
        li      $a1, 0              #  |
        li      $a2, 3              #  |
        jal     memset              # -'  memset(...): result unused
        la      $t3, buf            # -.  report(lbl_memset_zero, ...);
        lbu     $t0, 0($t3)         #  |  buf[0]
        seq     $a1, $t0, $zero     #  |  == 0
        lbu     $t0, 1($t3)         #  |  buf[1]
        seq     $t2, $t0, $zero     #  |  == 0
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 2($t3)         #  |  buf[2]
        seq     $t2, $t0, $zero     #  |  == 0
        and     $a1, $a1, $t2       #  |  &&
        la      $a0, lbl_memset_zero #  |  "memset_zero"
        jal     report              # -'

        # ---- memmove_fwd_overlap: memmove(mm_fwd, mm_fwd+1, 4) -> "bcdeef" ----
        la      $a0, mm_fwd         # -.  memmove(mm_fwd, mm_fwd + 1, 4);
        la      $a1, mm_fwd         #  |
        addiu   $a1, $a1, 1         #  |
        li      $a2, 4              #  |
        jal     memmove             # -'  memmove(...): result unused
        la      $t3, mm_fwd         # -.  report(lbl_memmove_fwd, ...);
        lbu     $t0, 0($t3)         #  |  mm_fwd[0]
        li      $t1, 'b'            #  |
        seq     $a1, $t0, $t1       #  |  == 'b'
        lbu     $t0, 1($t3)         #  |  mm_fwd[1]
        li      $t1, 'c'            #  |
        seq     $t2, $t0, $t1       #  |  == 'c'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 2($t3)         #  |  mm_fwd[2]
        li      $t1, 'd'            #  |
        seq     $t2, $t0, $t1       #  |  == 'd'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 3($t3)         #  |  mm_fwd[3]
        li      $t1, 'e'            #  |
        seq     $t2, $t0, $t1       #  |  == 'e'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 4($t3)         #  |  mm_fwd[4]
        li      $t1, 'e'            #  |
        seq     $t2, $t0, $t1       #  |  == 'e'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 5($t3)         #  |  mm_fwd[5]
        li      $t1, 'f'            #  |
        seq     $t2, $t0, $t1       #  |  == 'f'
        and     $a1, $a1, $t2       #  |  &&
        la      $a0, lbl_memmove_fwd #  |  "memmove_fwd_overlap"
        jal     report              # -'

        # ---- memmove_bwd_overlap: memmove(mm_bwd+1, mm_bwd, 4) -> "aabcdf" ----
        la      $a0, mm_bwd         # -.  memmove(mm_bwd + 1, mm_bwd, 4);
        addiu   $a0, $a0, 1         #  |
        la      $a1, mm_bwd         #  |
        li      $a2, 4              #  |
        jal     memmove             # -'  memmove(...): result unused
        la      $t3, mm_bwd         # -.  report(lbl_memmove_bwd, ...);
        lbu     $t0, 0($t3)         #  |  mm_bwd[0]
        li      $t1, 'a'            #  |
        seq     $a1, $t0, $t1       #  |  == 'a'
        lbu     $t0, 1($t3)         #  |  mm_bwd[1]
        li      $t1, 'a'            #  |
        seq     $t2, $t0, $t1       #  |  == 'a'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 2($t3)         #  |  mm_bwd[2]
        li      $t1, 'b'            #  |
        seq     $t2, $t0, $t1       #  |  == 'b'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 3($t3)         #  |  mm_bwd[3]
        li      $t1, 'c'            #  |
        seq     $t2, $t0, $t1       #  |  == 'c'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 4($t3)         #  |  mm_bwd[4]
        li      $t1, 'd'            #  |
        seq     $t2, $t0, $t1       #  |  == 'd'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 5($t3)         #  |  mm_bwd[5]
        li      $t1, 'f'            #  |
        seq     $t2, $t0, $t1       #  |  == 'f'
        and     $a1, $a1, $t2       #  |  &&
        la      $a0, lbl_memmove_bwd #  |  "memmove_bwd_overlap"
        jal     report              # -'

        # ---- memmove_nonoverlap: memmove(mm_dst,s_xyz,4) -> "xyz\0" ----
        la      $a0, mm_dst         # -.  memmove(mm_dst, s_xyz, 4);
        la      $a1, s_xyz          #  |
        li      $a2, 4              #  |
        jal     memmove             # -'  memmove(...): result unused
        la      $t3, mm_dst         # -.  report(lbl_memmove_nonoverlap, ...);
        lbu     $t0, 0($t3)         #  |  mm_dst[0]
        li      $t1, 'x'            #  |
        seq     $a1, $t0, $t1       #  |  == 'x'
        lbu     $t0, 1($t3)         #  |  mm_dst[1]
        li      $t1, 'y'            #  |
        seq     $t2, $t0, $t1       #  |  == 'y'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 2($t3)         #  |  mm_dst[2]
        li      $t1, 'z'            #  |
        seq     $t2, $t0, $t1       #  |  == 'z'
        and     $a1, $a1, $t2       #  |  &&
        lbu     $t0, 3($t3)         #  |  mm_dst[3]
        seq     $t2, $t0, $zero     #  |  == 0
        and     $a1, $a1, $t2       #  |  &&
        la      $a0, lbl_memmove_nonoverlap #  |  "memmove_nonoverlap"
        jal     report              # -'

        # ---- done ----
        li      $v0, 0              # exit status 0 (via runtime __start)
        lw      $ra, -4($fp)
        lw      $fp, -8($fp)
        addiu   $sp, $sp, 8
        jr      $ra

#--------------------------------------------------------------
# report($a0 = label ptr, $a1 = ok) — print "<label>=PASS\n" or
# "<label>=FAIL\n".  Leaf: only syscalls (no jal), so $ra is
# untouched and needs no saving.
#
# void report(const char* name, int32_t ok)
#
#  SYMBOL TABLE (routine: report — leaf, register-based)
#
#  C variable | memory addr | register | C type       | bytes | role / notes
#  -----------+-------------+----------+--------------+-------+----------------------------
#  name       | —           | $a0      | const char * |   4   | the subcase label, printed first
#  ok         | —           | $a1      | int32_t      |   4   | nonzero = PASS
#  (suffix)   | —           | $t0      | const char * |   4   | ok ? "=PASS\n" : "=FAIL\n"
#--------------------------------------------------------------
report:
        la      $t0, s_fail         # -.  ok ? "=PASS\n" : "=FAIL\n"  (-> $t0)
        beqz    $a1, report_do      #  |  ok == 0 -> keep FAIL
        la      $t0, s_pass         # -'  ...unless ok is nonzero
report_do:
        li      $v0, 4              # -.  print_string(name);
        syscall                     # -'  print the label ($a0)
        move    $a0, $t0            # -.  print_string(ok ? ... : ...);
        li      $v0, 4              #  |
        syscall                     # -'  print "=PASS\n" / "=FAIL\n"
        jr      $ra
