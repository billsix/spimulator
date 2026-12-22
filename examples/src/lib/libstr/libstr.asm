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
#
# size_t strlen(const char* string)
#
#  SYMBOL TABLE (routine: strlen — leaf, register-based)
#
#  C variable | memory addr | register | C type        | bytes | role / notes
#  -----------+-------------+----------+---------------+-------+----------------------------
#  string     | —           | $a0      | const char *  |   4   | arrives in $a0; walked forward as p
#  p          | —           | $a0      | const char *  |   4   | the walking pointer (reuses $a0)
#  (*p)       | —           | $t0      | unsigned char |   1   | transient: the byte tested
#  (return)   | —           | $v0      | size_t        |   4   | p - string, counted as p advances
#--------------------------------------------------------------
        .globl  strlen
strlen:
        li      $v0, 0              # $v0 = 0, counts p - string; $a0 walks as p
strlen_loop:
        lbu     $t0, 0($a0)         # -.  while (*p)
        beqz    $t0, strlen_done    # -'  NUL -> stop
        addiu   $a0, $a0, 1         # -.  p++;
        addiu   $v0, $v0, 1         # -'  length++  (keeps p - string in $v0)
        j       strlen_loop
strlen_done:
        jr      $ra                 # return (size_t)(p - string);  (in $v0)

#--------------------------------------------------------------
# strcmp(left, right) — three-way compare, returns the byte difference.
#
# Adapted from musl src/string/strcmp.c.
# C: while (*left && *left == *right) { left++; right++; }
#    return (unsigned char)*left - (unsigned char)*right;
#
# lbu makes both bytes unsigned, so the subu difference has the
# same sign as the (unsigned char) subtraction in C.
#
# int strcmp(const char* left, const char* right)
#
#  SYMBOL TABLE (routine: strcmp — leaf, register-based)
#
#  C variable | memory addr | register | C type        | bytes | role / notes
#  -----------+-------------+----------+---------------+-------+----------------------------
#  left       | —           | $a0      | const char *  |   4   | advances one byte per match
#  right      | —           | $a1      | const char *  |   4   | advances with left
#  (*left)    | —           | $t0      | unsigned char |   1   | transient
#  (*right)   | —           | $t1      | unsigned char |   1   | transient
#  (return)   | —           | $v0      | int           |   4   | *left - *right as unsigned bytes
#--------------------------------------------------------------
        .globl  strcmp
strcmp:
        lbu     $t0, 0($a0)         # -.  while (*left && *left == *right)
        lbu     $t1, 0($a1)         #  |  *right
        bne     $t0, $t1, strcmp_done #  |  differ -> exit with the diff
        beqz    $t0, strcmp_done    # -'  both NUL -> equal (diff is 0)
        addiu   $a0, $a0, 1         # left++;
        addiu   $a1, $a1, 1         # right++;
        j       strcmp
strcmp_done:
        subu    $v0, $t0, $t1       # -.  return (unsigned char)*left - ...;
        jr      $ra                 # -'

#--------------------------------------------------------------
# strncmp(left, right, count) — strcmp bounded by a byte count.
#
# Adapted from musl src/string/strncmp.c.
# C: while (count && *left && *left == *right) { left++; right++; count--; }
#    if (count == 0) return 0;
#    return (unsigned char)*left - (unsigned char)*right;
#
# int strncmp(const char* left, const char* right, size_t count)
#
#  SYMBOL TABLE (routine: strncmp — leaf, register-based)
#
#  C variable | memory addr | register | C type        | bytes | role / notes
#  -----------+-------------+----------+---------------+-------+----------------------------
#  left       | —           | $a0      | const char *  |   4   | advances one byte per match
#  right      | —           | $a1      | const char *  |   4   | advances with left
#  count      | —           | $a2      | size_t        |   4   | bytes still to compare
#  (*left)    | —           | $t0      | unsigned char |   1   | transient
#  (*right)   | —           | $t1      | unsigned char |   1   | transient
#  (return)   | —           | $v0      | int           |   4   | 0, or *left - *right as unsigned bytes
#--------------------------------------------------------------
        .globl  strncmp
strncmp:
        beqz    $a2, strncmp_eq     # -.  while (count && *left && ...)
        lbu     $t0, 0($a0)         #  |  *left
        lbu     $t1, 0($a1)         #  |  *right
        bne     $t0, $t1, strncmp_done #  |  differ -> exit with the diff
        beqz    $t0, strncmp_done   # -'  both NUL -> equal
        addiu   $a0, $a0, 1         # left++;
        addiu   $a1, $a1, 1         # right++;
        addiu   $a2, $a2, -1        # count--;
        j       strncmp
strncmp_done:
        subu    $v0, $t0, $t1       # -.  return (unsigned char)*left - ...;
        jr      $ra                 # -'
strncmp_eq:
        li      $v0, 0              # -.  return 0;  (count == 0)
        jr      $ra                 # -'

#--------------------------------------------------------------
# strcpy(destination, source) — copy source (with its NUL) into destination; return destination.
#
# Adapted from musl src/string/strcpy.c.
# C: d = destination; while ((*d++ = *source++)) ; return destination;
#
# Copy the byte first, THEN test it, so the terminating NUL is
# written before the loop stops.
#
# char* strcpy(char* destination, const char* source)
#
#  SYMBOL TABLE (routine: strcpy — leaf, register-based)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  destination | —           | $a0, $v0 | char *       |   4   | $v0 keeps it for the return
#  d           | —           | $a0      | char *       |   4   | the walking copy (reuses $a0)
#  source      | —           | $a1      | const char * |   4   | advances with d
#  (*source)   | —           | $t0      | char         |   1   | transient: the byte copied
#  (return)    | —           | $v0      | char *       |   4   | destination
#--------------------------------------------------------------
        .globl  strcpy
strcpy:
        move    $v0, $a0            # $v0 = destination; $a0 walks as d
strcpy_loop:
        lbu     $t0, 0($a1)         # -.  while ((*d++ = *source++)) {}
        sb      $t0, 0($a0)         #  |  *d = *source  (NUL included)
        beqz    $t0, strcpy_done    #  |  just wrote the NUL -> done
        addiu   $a0, $a0, 1         #  |  d++
        addiu   $a1, $a1, 1         #  |  source++
        j       strcpy_loop         # -'
strcpy_done:
        jr      $ra                 # return destination;  (in $v0)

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
#
# char* strncpy(char* destination, const char* source, size_t count)
#
#  SYMBOL TABLE (routine: strncpy — leaf, register-based)
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  destination | —           | $a0, $v0 | char *       |   4   | $v0 keeps it for the return
#  d           | —           | $a0      | char *       |   4   | the walking copy (reuses $a0)
#  source      | —           | $a1      | const char * |   4   | advances with d
#  count       | —           | $a2      | size_t       |   4   | bytes still to write
#  (*source)   | —           | $t0      | char         |   1   | transient: the byte copied
#  (return)    | —           | $v0      | char *       |   4   | destination
#--------------------------------------------------------------
        .globl  strncpy
strncpy:
        move    $v0, $a0            # $v0 = destination; $a0 walks as d
strncpy_copy:
        beqz    $a2, strncpy_done   # -.  while (count && *source)
        lbu     $t0, 0($a1)         #  |  *source
        beqz    $t0, strncpy_pad    # -'  source NUL reached -> pad the rest
        sb      $t0, 0($a0)         # -.  *d++ = *source++;
        addiu   $a0, $a0, 1         #  |  d++
        addiu   $a1, $a1, 1         # -'  source++
        addiu   $a2, $a2, -1        # count--;
        j       strncpy_copy
strncpy_pad:
        sb      $zero, 0($a0)       # -.  *d++ = '\0';
        addiu   $a0, $a0, 1         # -'  d++
        addiu   $a2, $a2, -1        # count--;
        bnez    $a2, strncpy_pad    # while (count)
strncpy_done:
        jr      $ra                 # return destination;  (in $v0)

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
#
# char* strchr(const char* string, int character)
#
#  SYMBOL TABLE (routine: strchr — leaf, register-based)
#
#  C variable | memory addr | register | C type       | bytes | role / notes
#  -----------+-------------+----------+--------------+-------+----------------------------
#  string     | —           | $a0      | const char * |   4   | advances to the match
#  character  | —           | $a1      | int          |   4   | the byte to find
#  ch         | —           | $t1      | char         |   1   | (char)character
#  (*string)  | —           | $t0      | char         |   1   | transient: the byte tested
#  (return)   | —           | $v0      | char *       |   4   | string at the match, or NULL
#--------------------------------------------------------------
        .globl  strchr
strchr:
        andi    $t1, $a1, 0xff      # char ch = (char)character;
strchr_loop:
        lbu     $t0, 0($a0)         # -.  while (*string) { if (*string == ch)
        beq     $t0, $t1, strchr_found #  |  match (also matches when ch == 0)
        beqz    $t0, strchr_none    # -'  end of string, no match
        addiu   $a0, $a0, 1         # string++;
        j       strchr_loop
strchr_found:
        move    $v0, $a0            # -.  return (char*)string;
        jr      $ra                 # -'
strchr_none:
        li      $v0, 0              # -.  return NULL;
        jr      $ra                 # -'

#--------------------------------------------------------------
# memchr(memory, byte, count) — first byte equal to c in the first n bytes.
#
# Adapted from musl src/string/memchr.c.
# C: ch = (unsigned char)c;
#    while (count) { if (*p == ch) return p; p++; count--; }
#    return NULL;
#
# void* memchr(const void* memory, int byte, size_t count)
#
#  SYMBOL TABLE (routine: memchr — leaf, register-based)
#
#  C variable | memory addr | register | C type                | bytes | role / notes
#  -----------+-------------+----------+-----------------------+-------+----------------------------
#  memory     | —           | $a0      | const void *          |   4   | arrives in $a0; walked as p
#  p          | —           | $a0      | const unsigned char * |   4   | the walking pointer (reuses $a0)
#  byte       | —           | $a1      | int                   |   4   | the byte to find
#  count      | —           | $a2      | size_t                |   4   | bytes still to search
#  ch         | —           | $t1      | unsigned char         |   1   | (unsigned char)byte
#  (*p)       | —           | $t0      | unsigned char         |   1   | transient: the byte tested
#  (return)   | —           | $v0      | void *                |   4   | p at the match, or NULL
#--------------------------------------------------------------
        .globl  memchr
memchr:
        andi    $t1, $a1, 0xff      # unsigned char ch = (unsigned char)byte;
memchr_loop:
        beqz    $a2, memchr_none    # while (count)  (0 -> not found)
        lbu     $t0, 0($a0)         # -.  if (*p == ch)
        beq     $t0, $t1, memchr_found # -'
        addiu   $a0, $a0, 1         # p++;
        addiu   $a2, $a2, -1        # count--;
        j       memchr_loop
memchr_found:
        move    $v0, $a0            # -.  return (void*)p;
        jr      $ra                 # -'
memchr_none:
        li      $v0, 0              # -.  return NULL;
        jr      $ra                 # -'

#--------------------------------------------------------------
# memcpy(destination, source, count) — copy n bytes; return destination.
#
# Adapted from musl src/string/memcpy.c.
# C: while (count) { *d++ = *s++; count--; } return destination;
#
# Undefined for overlapping regions — that is memmove's job.
#
# void* memcpy(void* destination, const void* source, size_t count)
#
#  SYMBOL TABLE (routine: memcpy — leaf, register-based)
#
#  C variable  | memory addr | register | C type                | bytes | role / notes
#  ------------+-------------+----------+-----------------------+-------+----------------------------
#  destination | —           | $a0, $v0 | void *                |   4   | $v0 keeps it for the return
#  d           | —           | $a0      | unsigned char *       |   4   | the walking copy (reuses $a0)
#  source      | —           | $a1      | const void *          |   4   | walked as s
#  s           | —           | $a1      | const unsigned char * |   4   | the walking copy (reuses $a1)
#  count       | —           | $a2      | size_t                |   4   | bytes still to copy
#  (*s)        | —           | $t0      | unsigned char         |   1   | transient: the byte copied
#  (return)    | —           | $v0      | void *                |   4   | destination
#--------------------------------------------------------------
        .globl  memcpy
memcpy:
        move    $v0, $a0            # $v0 = destination; $a0 walks as d
memcpy_loop:
        beqz    $a2, memcpy_done    # while (count)
        lbu     $t0, 0($a1)         # -.  *d++ = *s++;
        sb      $t0, 0($a0)         #  |  *d = *s
        addiu   $a0, $a0, 1         #  |  d++
        addiu   $a1, $a1, 1         # -'  s++
        addiu   $a2, $a2, -1        # count--;
        j       memcpy_loop
memcpy_done:
        jr      $ra                 # return destination;  (in $v0)

#--------------------------------------------------------------
# memset(memory, byte, count) — write byte c into the first n bytes; return s.
#
# Adapted from musl src/string/memset.c.
# C: v = (unsigned char)c; while (count) { *p++ = v; count--; } return s;
#
# void* memset(void* memory, int byte, size_t count)
#
#  SYMBOL TABLE (routine: memset — leaf, register-based)
#
#  C variable | memory addr | register | C type          | bytes | role / notes
#  -----------+-------------+----------+-----------------+-------+----------------------------
#  memory     | —           | $a0, $v0 | void *          |   4   | $v0 keeps it for the return
#  p          | —           | $a0      | unsigned char * |   4   | the walking pointer (reuses $a0)
#  byte       | —           | $a1      | int             |   4   | the fill value
#  count      | —           | $a2      | size_t          |   4   | bytes still to write
#  v          | —           | $t1      | unsigned char   |   1   | (unsigned char)byte
#  (return)   | —           | $v0      | void *          |   4   | memory
#--------------------------------------------------------------
        .globl  memset
memset:
        move    $v0, $a0            # $v0 = memory; $a0 walks as p
        andi    $t1, $a1, 0xff      # unsigned char v = (unsigned char)byte;
memset_loop:
        beqz    $a2, memset_done    # while (count)
        sb      $t1, 0($a0)         # -.  *p++ = v;
        addiu   $a0, $a0, 1         # -'  p++
        addiu   $a2, $a2, -1        # count--;
        j       memset_loop
memset_done:
        jr      $ra                 # return memory;  (in $v0)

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
#
# void* memmove(void* destination, const void* source, size_t count)
#
#  SYMBOL TABLE (routine: memmove — leaf, register-based)
#
#  C variable  | memory addr | register | C type                | bytes | role / notes
#  ------------+-------------+----------+-----------------------+-------+----------------------------
#  destination | —           | $a0, $v0 | void *                |   4   | $v0 keeps it for the return
#  d           | —           | $a0      | unsigned char *       |   4   | the walking copy (reuses $a0)
#  source      | —           | $a1      | const void *          |   4   | walked as s
#  s           | —           | $a1      | const unsigned char * |   4   | the walking copy (reuses $a1)
#  count       | —           | $a2      | size_t                |   4   | bytes still to copy
#  (byte)      | —           | $t2      | unsigned char         |   1   | transient: the byte copied
#  (return)    | —           | $v0      | void *                |   4   | destination
#--------------------------------------------------------------
        .globl  memmove
memmove:
        move    $v0, $a0            # $v0 = destination; $a0 walks as d
        bltu    $a0, $a1, memmove_fwd # if (d < s)  (forward is safe)
memmove_bwd:                        # copy high -> low
        beqz    $a2, memmove_done   # while (count)
        addiu   $a2, $a2, -1        # count--;
        addu    $t0, $a0, $a2       # -.  d[count] = s[count];
        addu    $t1, $a1, $a2       #  |  &d[count] in $t0, &s[count] in $t1
        lbu     $t2, 0($t1)         #  |  s[count]
        sb      $t2, 0($t0)         # -'  store it in d[count]
        j       memmove_bwd
memmove_fwd:                        # copy low -> high
        beqz    $a2, memmove_done   # while (count)
        lbu     $t2, 0($a1)         # -.  *d++ = *s++;
        sb      $t2, 0($a0)         #  |  *d = *s
        addiu   $a0, $a0, 1         #  |  d++
        addiu   $a1, $a1, 1         # -'  s++
        addiu   $a2, $a2, -1        # count--;
        j       memmove_fwd
memmove_done:
        jr      $ra                 # return destination;  (in $v0)
