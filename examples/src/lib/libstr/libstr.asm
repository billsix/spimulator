#==============================================================
# libstr.asm — MIPS implementations of the libstr functions.
#
# Adapted from musl libc src/string/ (algorithm-by-algorithm).
#   musl:    https://musl.libc.org/
#   License: MIT — see LICENSE-musl in this directory.
#
# Calling-convention contract (every function in this file):
#   $a0..$a3 — inputs, in C-call order
#   $v0      — return value (a pointer or an int)
#   $s*      — preserved (none are touched)
#   $t*      — clobbered freely
#   $ra      — preserved; every function is a leaf (no jal inside)
#
# There is NO .data in this file: every function operates only on
# the buffers its caller passes in.  Loading it alongside a demo:
#   spimulator -f libstr.asm -f str-demo.asm
# The forward references from the demo resolve at load time
# because spim's symbol table accumulates across -f files.
#==============================================================

        .text

#--------------------------------------------------------------
# strlen(string) — count bytes up to the NUL sentinel.
#
# Adapted from musl src/string/strlen.c.
# C: p = s; while (*p) p++; return p - s;
#
# The naive version walks $a0 forward and counts in $v0.  (musl
# walks a word at a time with a has-zero-byte test; the byte
# loop is the teaching shape.)
#--------------------------------------------------------------
        .globl  strlen
strlen:
        li      $v0, 0              # length = 0
strlen_loop:
        lbu     $t0, 0($a0)         # *p
        beqz    $t0, strlen_done    # NUL -> stop
        addiu   $a0, $a0, 1         # p++
        addiu   $v0, $v0, 1         # length++
        j       strlen_loop
strlen_done:
        jr      $ra

#--------------------------------------------------------------
# strcmp(left, right) — three-way compare, returns the byte difference.
#
# Adapted from musl src/string/strcmp.c.
# C: while (*left && *left == *right) { left++; right++; }
#    return (unsigned char)*left - (unsigned char)*right;
#
# lbu makes both bytes unsigned, so the subu difference has the
# same sign as the (unsigned char) subtraction in C.
#--------------------------------------------------------------
        .globl  strcmp
strcmp:
        lbu     $t0, 0($a0)         # *left
        lbu     $t1, 0($a1)         # *right
        bne     $t0, $t1, strcmp_done  # differ -> exit with the diff
        beqz    $t0, strcmp_done    # both NUL -> equal (diff is 0)
        addiu   $a0, $a0, 1         # left++
        addiu   $a1, $a1, 1         # right++
        j       strcmp
strcmp_done:
        subu    $v0, $t0, $t1       # (unsigned char)*left - (unsigned char)*right
        jr      $ra

#--------------------------------------------------------------
# strncmp(left, right, count) — strcmp bounded by a byte count.
#
# Adapted from musl src/string/strncmp.c.
# C: while (count && *left && *left == *right) { left++; right++; count--; }
#    if (count == 0) return 0;
#    return (unsigned char)*left - (unsigned char)*right;
#--------------------------------------------------------------
        .globl  strncmp
strncmp:
        beqz    $a2, strncmp_eq     # count == 0 -> compared prefix is equal
        lbu     $t0, 0($a0)         # *left
        lbu     $t1, 0($a1)         # *right
        bne     $t0, $t1, strncmp_done  # differ -> exit with the diff
        beqz    $t0, strncmp_done   # both NUL -> equal (diff is 0)
        addiu   $a0, $a0, 1         # left++
        addiu   $a1, $a1, 1         # right++
        addiu   $a2, $a2, -1        # count--
        j       strncmp
strncmp_done:
        subu    $v0, $t0, $t1
        jr      $ra
strncmp_eq:
        li      $v0, 0
        jr      $ra

#--------------------------------------------------------------
# strcpy(destination, source) — copy source (with its NUL) into destination; return destination.
#
# Adapted from musl src/string/strcpy.c.
# C: d = destination; while ((*d++ = *source++)) ; return destination;
#
# Copy the byte first, THEN test it, so the terminating NUL is
# written before the loop stops.
#--------------------------------------------------------------
        .globl  strcpy
strcpy:
        move    $v0, $a0            # return value = destination
strcpy_loop:
        lbu     $t0, 0($a1)         # *source
        sb      $t0, 0($a0)         # *destination = *source (NUL included)
        beqz    $t0, strcpy_done    # just wrote the NUL -> done
        addiu   $a0, $a0, 1         # destination++
        addiu   $a1, $a1, 1         # source++
        j       strcpy_loop
strcpy_done:
        jr      $ra

#--------------------------------------------------------------
# strncpy(destination, source, count) — copy up to n bytes, NUL-pad the rest.
#
# Adapted from musl src/string/strncpy.c.
# C: while (count && *source) { *d++ = *source++; count--; }
#    while (count) { *d++ = '\0'; count--; }
#    return destination;
#
# Note the famous gotcha: if source is n or more bytes long, no NUL
# terminator is written into destination.
#--------------------------------------------------------------
        .globl  strncpy
strncpy:
        move    $v0, $a0            # return value = destination
strncpy_copy:
        beqz    $a2, strncpy_done   # budget exhausted
        lbu     $t0, 0($a1)         # *source
        beqz    $t0, strncpy_pad    # source NUL reached -> pad the rest
        sb      $t0, 0($a0)         # *destination = *source
        addiu   $a0, $a0, 1         # destination++
        addiu   $a1, $a1, 1         # source++
        addiu   $a2, $a2, -1        # count--
        j       strncpy_copy
strncpy_pad:
        sb      $zero, 0($a0)       # *destination = '\0'
        addiu   $a0, $a0, 1         # destination++
        addiu   $a2, $a2, -1        # count--
        bnez    $a2, strncpy_pad
strncpy_done:
        jr      $ra

#--------------------------------------------------------------
# strchr(string, character) — first occurrence of c in string, or 0 (NUL matches).
#
# Adapted from musl src/string/strchr.c.
# C: ch = (char)c;
#    while (*string) { if (*string == ch) return s; string++; }
#    if (ch == 0) return s;   /* the terminator */
#    return NULL;
#
# The match test comes BEFORE the end-of-string test, so a search
# for '\0' returns the address of the terminator.
#--------------------------------------------------------------
        .globl  strchr
strchr:
        andi    $t1, $a1, 0xff      # ch = low byte of c
strchr_loop:
        lbu     $t0, 0($a0)         # *string
        beq     $t0, $t1, strchr_found  # match (also matches when ch==0)
        beqz    $t0, strchr_none    # end of string, no match
        addiu   $a0, $a0, 1         # string++
        j       strchr_loop
strchr_found:
        move    $v0, $a0
        jr      $ra
strchr_none:
        li      $v0, 0
        jr      $ra

#--------------------------------------------------------------
# memchr(memory, byte, count) — first byte equal to c in the first n bytes.
#
# Adapted from musl src/string/memchr.c.
# C: ch = (unsigned char)c;
#    while (count) { if (*p == ch) return p; p++; count--; }
#    return NULL;
#--------------------------------------------------------------
        .globl  memchr
memchr:
        andi    $t1, $a1, 0xff      # ch = low byte of c
memchr_loop:
        beqz    $a2, memchr_none    # count exhausted -> not found
        lbu     $t0, 0($a0)         # *p
        beq     $t0, $t1, memchr_found
        addiu   $a0, $a0, 1         # p++
        addiu   $a2, $a2, -1        # count--
        j       memchr_loop
memchr_found:
        move    $v0, $a0
        jr      $ra
memchr_none:
        li      $v0, 0
        jr      $ra

#--------------------------------------------------------------
# memcpy(destination, source, count) — copy n bytes; return destination.
#
# Adapted from musl src/string/memcpy.c.
# C: while (count) { *d++ = *s++; count--; } return destination;
#
# Undefined for overlapping regions — that is memmove's job.
#--------------------------------------------------------------
        .globl  memcpy
memcpy:
        move    $v0, $a0            # return value = destination
memcpy_loop:
        beqz    $a2, memcpy_done
        lbu     $t0, 0($a1)         # *source
        sb      $t0, 0($a0)         # *destination
        addiu   $a0, $a0, 1         # destination++
        addiu   $a1, $a1, 1         # source++
        addiu   $a2, $a2, -1        # count--
        j       memcpy_loop
memcpy_done:
        jr      $ra

#--------------------------------------------------------------
# memset(memory, byte, count) — write byte c into the first n bytes; return s.
#
# Adapted from musl src/string/memset.c.
# C: v = (unsigned char)c; while (count) { *p++ = v; count--; } return s;
#--------------------------------------------------------------
        .globl  memset
memset:
        move    $v0, $a0            # return value = s
        andi    $t1, $a1, 0xff      # v = low byte of c
memset_loop:
        beqz    $a2, memset_done
        sb      $t1, 0($a0)         # *p = v
        addiu   $a0, $a0, 1         # p++
        addiu   $a2, $a2, -1        # count--
        j       memset_loop
memset_done:
        jr      $ra

#--------------------------------------------------------------
# memmove(destination, source, count) — overlap-aware copy; return destination.
#
# Adapted from musl src/string/memmove.c.
# C: if (d < s) { while (count) { *d++ = *s++; count--; } }
#    else        { while (count) { count--; d[count] = s[count]; } }
#    return destination;
#
# The direction check is the whole lesson: destination below source copies
# forward (low->high); destination above source copies backward (high->low)
# so no source byte is clobbered before it is read.  bltu does an
# UNSIGNED pointer compare.
#--------------------------------------------------------------
        .globl  memmove
memmove:
        move    $v0, $a0            # return value = destination
        bltu    $a0, $a1, memmove_fwd  # destination < source -> forward is safe
memmove_bwd:                        # copy high -> low
        beqz    $a2, memmove_done
        addiu   $a2, $a2, -1        # count--
        addu    $t0, $a0, $a2       # &destination[count]
        addu    $t1, $a1, $a2       # &source[count]
        lbu     $t2, 0($t1)         # source[count]
        sb      $t2, 0($t0)         # destination[count] = source[count]
        j       memmove_bwd
memmove_fwd:                        # copy low -> high
        beqz    $a2, memmove_done
        lbu     $t2, 0($a1)         # *source
        sb      $t2, 0($a0)         # *destination
        addiu   $a0, $a0, 1         # destination++
        addiu   $a1, $a1, 1         # source++
        addiu   $a2, $a2, -1        # count--
        j       memmove_fwd
memmove_done:
        jr      $ra
