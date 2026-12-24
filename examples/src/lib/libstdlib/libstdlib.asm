#==============================================================
# libstdlib.asm — MIPS implementations of the libstdlib functions.
#
# Adapted from musl libc (src/stdlib/, src/exit/).
#   musl:    https://musl.libc.org/
#   License: MIT — see LICENSE-musl in this directory.
#
# Calling-convention contract (same as libctype's):
#   $a0..$a3 — inputs
#   $v0      — return value
#   $s*      — preserved (callee-save)
#   $t*      — clobbered freely
#   $ra      — preserved by the library
#
# Functions currently implemented: atoi, absolute, labsolute,
# _Exit, bsearch, atexit, exit.
#
# Note on naming: `absolute` and `labsolute` correspond to the
# C library's `abs(int)` and `labs(long)`.  They're renamed
# here because `abs` is a reserved MIPS pseudoinstruction in
# spim (`abs $rd, $rs`) and would collide with a label of the
# same name.  Keeping the C and asm sides on matching names
# avoids interop friction; the longer names also self-document.
#
# Load order: libctype.asm must be loaded alongside this file
# (or before it).  Each spim invocation looks like
#   spimulator -f libctype.asm -f libstdlib.asm -f your-prog.asm
# — the cross-file forward references (atoi -> isspace, atoi ->
# isdigit) resolve at parse time because spim's symbol table
# accumulates across `-f` files.
#
#  SYMBOL TABLE (global)
#
#  C variable    | memory addr           | register | C type     | bytes | role / notes
#  --------------+-----------------------+----------+------------+-------+----------------------------
#  handlers[]    | handlers (.data)      | —        | fn ptr[32] |  128  | void (*handlers[32])(void): registered handlers
#  handler_count | handler_count (.data) | —        | int32_t    |   4   | how many are registered
#==============================================================

        .text

#--------------------------------------------------------------
# atoi(string) — parse a leading sign + decimal digits from s.
# Returns int.  Stops at the first non-digit.  Whitespace skipped.
#
# Adapted from musl src/stdlib/atoi.c.
# C:
#   int atoi(const char *string) {
#       int32_t n=0, neg=0;
#       while (isspace(*string)) string++;
#       switch (*string) { case '-': neg=1; case '+': string++; }
#       while (isdigit(*string))
#           n = 10*n - (*string++ - '0');
#       return neg ? n : -n;
#   }
#
# This is the first NON-leaf function in the library tier — it
# calls into libctype (isspace, isdigit) in a loop, so it must
# save $ra across each `jal`.  It also keeps state across calls
# (the string pointer, the accumulator, the sign flag), which
# can't live in $t* (caller-save — clobbered across `jal`), so
# we use $s0..$s2 and save them at entry.
#
# Frame layout (20 bytes):
#   0($sp)  saved $ra
#   4($sp)  saved $s0   (the string pointer)
#   8($sp)  saved $s1   (accumulator n, kept NEGATIVE)
#   12($sp) saved $s2   (sign flag — 0 = positive, 1 = negative)
#   16($sp) (unused; rounds frame to 5 words for alignment habit)
#
# int atoi(const char* string)
#
#  SYMBOL TABLE (routine: atoi — non-leaf, register-based ($s0..$s2 live across its jals))
#
#  C variable  | memory addr | register | C type       | bytes | role / notes
#  ------------+-------------+----------+--------------+-------+----------------------------
#  string      | —           | $s0      | const char * |   4   | the cursor (arrives in $a0)
#  n           | —           | $s1      | int32_t      |   4   | accumulator, kept NEGATIVE (so INT_MIN fits)
#  neg         | —           | $s2      | int32_t      |   4   | 1 if a '-' sign was read
#  (digit)     | —           | $t0      | int32_t      |   4   | transient: *string - '0'
#  (saved $ra) | 0($sp)      | —        | code addr    |   4   | across jal isspace / isdigit
#  (saved $s0) | 4($sp)      | —        | char *       |   4   | the caller's $s0
#  (saved $s1) | 8($sp)      | —        | int32_t      |   4   | the caller's $s1
#  (saved $s2) | 12($sp)     | —        | int32_t      |   4   | the caller's $s2
#  (return)    | —           | $v0      | int          |   4   | neg ? n : -n
#--------------------------------------------------------------
        .globl  atoi
atoi:
        # ── Prologue: save $ra and the $s regs we'll use ──
        addiu   $sp, $sp, -20
        sw      $ra, 0($sp)
        sw      $s0, 4($sp)
        sw      $s1, 8($sp)
        sw      $s2, 12($sp)

        # Initialize: $s0 = string, $s1 = 0 (n), $s2 = 0 (neg)
        move    $s0, $a0            # string (arrives in $a0)
        li      $s1, 0              # -.  int32_t n = 0, neg = 0;
        li      $s2, 0              # -'

        # ── Skip whitespace: while (isspace(*string)) string++; ──
atoi_ws:
        lbu     $a0, 0($s0)         # -.  while (isspace(*string)) string++;
        jal     isspace             #  |  isspace(*string) -> $v0
        beqz    $v0, atoi_ws_done   #  |  not whitespace -> exit loop
        addiu   $s0, $s0, 1         #  |  string++
        j       atoi_ws             # -'
atoi_ws_done:

        # ── Optional sign: switch (*string) { case '-': neg=1; case '+': string++; } ──
        lbu     $t0, 0($s0)         # -.  switch (*string) {
        li      $t1, '-'            #  |
        beq     $t0, $t1, atoi_sign_neg #  |  == '-': neg = 1, string++
        li      $t1, '+'            #  |
        beq     $t0, $t1, atoi_sign_pos #  |  == '+': string++
        j       atoi_digits         # -'  no sign: on to the digits
atoi_sign_neg:
        li      $s2, 1              # case '-': neg = 1;  (falls through)
atoi_sign_pos:
        addiu   $s0, $s0, 1         # case '+': string++;  (either sign)

        # ── Accumulate digits: while (isdigit(*string)) n = 10*n - (*string++ - '0'); ──
        # n is kept NEGATIVE throughout so we can represent INT_MIN
        # exactly (a positive accumulator would overflow on it).
atoi_digits:
        lbu     $a0, 0($s0)         # -.  while (isdigit(*string))
        jal     isdigit             #  |  isdigit(*string) -> $v0
        beqz    $v0, atoi_digits_done # -'  not a digit -> leave the loop
        lbu     $t0, 0($s0)         # -.  n = 10 * n - (*string++ - '0');
        addiu   $t0, $t0, -48       #  |  $t0 = *string - '0'  ('0' = 48)
                                    #  |  10*n by shift+add: (n<<3) + (n<<1)
        sll     $t1, $s1, 1         #  |  $t1 = 2*n
        sll     $t2, $s1, 3         #  |  $t2 = 8*n
        addu    $t1, $t1, $t2       #  |  $t1 = 10*n
        subu    $s1, $t1, $t0       #  |  n = 10*n - digit  (n stays negative)
        addiu   $s0, $s0, 1         # -'  string++
        j       atoi_digits
atoi_digits_done:

        # ── return neg ? n : -n; ──
        beqz    $s2, atoi_negate    # -.  return neg ? n : -n;
        move    $v0, $s1            #  |  neg: return n as-is
        j       atoi_done           # -'
atoi_negate:
        subu    $v0, $zero, $s1     # (not neg) return -n;
atoi_done:

        # ── Epilogue: restore $ra and $s regs, free frame, return ──
        lw      $ra, 0($sp)
        lw      $s0, 4($sp)
        lw      $s1, 8($sp)
        lw      $s2, 12($sp)
        addiu   $sp, $sp, 20
        jr      $ra

#--------------------------------------------------------------
# absolute(value)  — absolute value of an int.
# labsolute(value) — absolute value of a long.
#
# Library names for what the C standard library calls abs() and
# labs().  See the header note at the top of this file for the
# rename rationale.
#
# Adapted from musl src/stdlib/abs.c and src/stdlib/labs.c.
# C: return x > 0 ? x : -x;
#
# On MIPS32, `long` is 32 bits (same as int), so absolute(int)
# and labsolute(long) are byte-identical.  Single shared body —
# labsolute falls straight through into absolute.
#
# Leaf function: no $ra save, no frame, no $s* touched.
#
# INT_MIN edge case (-2147483648): both C and asm return
# INT_MIN unchanged because `-(-2^31)` overflows to itself in
# two's complement.  Standard C calls this UB; spim/MIPS are
# two's complement so the behavior is predictable.
#
# --- Sidebar: branchless alternative ---
# A common compiler trick for the same result without a branch:
#     sra   $t0, $a0, 31        # $t0 = sign-extended mask (0 or -1)
#     xor   $t1, $a0, $t0       # one's complement of $a0 if neg
#     subu  $v0, $t1, $t0       # adds 1 (via -(-1)) if neg
#     jr    $ra
# Pre-pipelined CPUs preferred this to avoid a branch stall;
# modern CPUs with good branch prediction don't care.  spim has
# no microarchitecture model, so both versions take the same
# "time" — the branchless variant is here for educational
# contrast only.
#
# long labsolute(long value)
#
#  SYMBOL TABLE (routine: labsolute — leaf, register-based; falls through into absolute)
#
#  C variable | memory addr | register | C type | bytes | role / notes
#  -----------+-------------+----------+--------+-------+----------------------------
#  value      | —           | $a0      | long   |   4   | the argument (long is 32 bits on MIPS32)
#  (return)   | —           | $v0      | long   |   4   | value > 0 ? value : -value
#
# int absolute(int value)
#
#  SYMBOL TABLE (routine: absolute — leaf, register-based)
#
#  C variable | memory addr | register | C type | bytes | role / notes
#  -----------+-------------+----------+--------+-------+----------------------------
#  value      | —           | $a0      | int    |   4   | the argument
#  (return)   | —           | $v0      | int    |   4   | value > 0 ? value : -value
#--------------------------------------------------------------
        .globl  labsolute
labsolute:                          # labsolute falls through to absolute
        .globl  absolute
absolute:
        bgez    $a0, absolute_pos   # -.  return value > 0 ? value : -value;
        subu    $v0, $zero, $a0     #  |  $v0 = -$a0
        jr      $ra                 # -'
absolute_pos:
        move    $v0, $a0            # -.  return value;  (value >= 0)
        jr      $ra                 # -'

#--------------------------------------------------------------
# _Exit(status) — terminate the program immediately with the
# given exit status visible to the parent process (the shell's
# `$?`).
#
# Adapted from musl src/exit/_Exit.c (which on Linux is a
# one-line syscall wrapper).
#
# Uses spim's syscall 17 (exit2), which honors $a0 as the
# status.  spim ALSO has syscall 10 ("exit") but that one
# ignores $a0 and always returns 0 to the host shell — broken
# for any pipeline that wants to see a meaningful status code.
# See /spimulator/tasks/unix-process-conformance.md for the
# fix that made __start translate main's $v0 through syscall
# 17 automatically.  Library functions should always use
# syscall 17 directly.
#
# Calling-convention note: _Exit never returns, so we don't
# need to preserve $ra or any $s* — just set up the syscall
# and fire.  The simplest possible library function.
#
# void _Exit(int status)
#
#  SYMBOL TABLE (routine: _Exit — leaf, never returns)
#
#  C variable  | memory addr | register | C type  | bytes | role / notes
#  ------------+-------------+----------+---------+-------+----------------------------
#  status      | —           | $a0      | int     |   4   | the exit status the shell sees as $?
#  (syscall #) | —           | $v0      | int32_t |   4   | 17 = exit2 (status in $a0)
#--------------------------------------------------------------
        .globl  _Exit
_Exit:
        li      $v0, 17             # -.  os_exit(status);
        syscall                     # -'
        # No `jr $ra` — control transfers to the kernel and
        # never comes back.  Falling through here would be a
        # bug; spim would execute whatever bytes happen to
        # follow.  In practice the syscall itself stops
        # execution before that matters.

#--------------------------------------------------------------
# bsearch(key, array, element_count, element_size, compare) — binary search a sorted
# array; returns pointer to match or NULL.
#
# Adapted from musl src/stdlib/bsearch.c.
#
# === Two new pedagogical concepts in this function ===
#
# 1. The 5th argument lives ON THE STACK.
#
#    MIPS o32 passes args 1..4 in $a0..$a3.  Args 5+ go on the
#    caller's stack, at offset 16 from the caller's $sp at the
#    moment of `jal bsearch`.  bsearch reads compare from there as
#    its FIRST instruction, BEFORE allocating its own frame
#    (since after `addiu $sp, $sp, -N` the caller's slot is at
#    16+N($sp), an extra layer of arithmetic).  The caller is
#    responsible for setting 16($sp) before the jal.
#
# 2. Indirect call via `jalr`.
#
#    Where `jal label` calls a fixed label resolved at assemble
#    time, `jalr $reg` calls whatever address is in $reg —
#    decided at runtime.  This is how every "callback" mechanism
#    in C (qsort, bsearch, signal, atexit, GTK signals, vtables,
#    ...) ultimately works.  bsearch keeps compare in $s4 so it
#    survives across loop iterations, and does `jalr $s4` once
#    per iteration.
#
# Frame layout (32 bytes):
#   0($sp)  $ra
#   4($sp)  $s0 — key (pointer)
#   8($sp)  $s1 — array (pointer, may advance)
#   12($sp) $s2 — element_count  (element count, shrinks)
#   16($sp) $s3 — element_size (sizeof each element)
#   20($sp) $s4 — compare  (function pointer)
#   24($sp) $s5 — try  (current candidate pointer, kept across
#                       the compare call so we can return it on hit
#                       or advance past it on greater-than)
#   28($sp) (padding — keeps 8-byte alignment habit)
#
# void* bsearch(const void* key, const void* array, unsigned element_count,
#               unsigned element_size, int (*compare)(const void*, const void*))
#
#  SYMBOL TABLE (routine: bsearch — non-leaf, register-based ($s0..$s5 live across the jalr))
#
#  C variable    | memory addr | register | C type       | bytes | role / notes
#  --------------+-------------+----------+--------------+-------+----------------------------
#  key           | —           | $s0      | const void * |   4   | arrives in $a0
#  array         | —           | $s1      | const void * |   4   | arrives in $a1; advances past try
#  element_count | —           | $s2      | unsigned     |   4   | arrives in $a2; shrinks
#  element_size  | —           | $s3      | unsigned     |   4   | arrives in $a3
#  compare       | —           | $t0, $s4 | fn ptr       |   4   | 5th arg: the caller's 16($sp), read at entry
#  try           | —           | $s5      | void *       |   4   | the candidate; kept across the call
#  sign          | —           | $v0      | int32_t      |   4   | compare's result, tested at once
#  (saved $ra)   | 0($sp)      | —        | code addr    |   4   | across the jalr
#  (saved $s0)   | 4($sp)      | —        | —            |   4   | the caller's $s0
#  (saved $s1)   | 8($sp)      | —        | —            |   4   | the caller's $s1
#  (saved $s2)   | 12($sp)     | —        | —            |   4   | the caller's $s2
#  (saved $s4)   | 20($sp)     | —        | —            |   4   | the caller's $s4
#  (saved $s5)   | 24($sp)     | —        | —            |   4   | the caller's $s5
#  (return)      | —           | $v0      | void *       |   4   | try, or 0 (NULL) when not found
#
#  The table names no 16($sp) row: before the prologue that slot is the
#  caller's (compare), after it the saved $s3.
#--------------------------------------------------------------
        .globl  bsearch
bsearch:
        # ── Read the 5th arg BEFORE allocating our frame ──
        # At entry, $sp is unchanged from the caller; the caller
        # put compare at 16($sp).  After our frame alloc it would be
        # at 16+32 = 48($sp), but reading now is one fewer
        # constant to remember.
        lw      $t0, 16($sp)        # $t0 = compare pointer (5th arg)

        # ── Prologue ──
        addiu   $sp, $sp, -32
        sw      $ra,  0($sp)
        sw      $s0,  4($sp)
        sw      $s1,  8($sp)
        sw      $s2, 12($sp)
        sw      $s3, 16($sp)
        sw      $s4, 20($sp)
        sw      $s5, 24($sp)

        move    $s0, $a0            # key
        move    $s1, $a1            # array
        move    $s2, $a2            # element_count
        move    $s3, $a3            # element_size
        move    $s4, $t0            # compare

# doc-region-begin bsearch loop
bsearch_loop:
        beqz    $s2, bsearch_null   # while (element_count > 0)

        # try = array + element_size * (nel/2)
        srl     $t0, $s2, 1         # -.  void* try = (char*)array + ...;
        mult    $t0, $s3            #  |  mid * element_size -> HI:LO
        mflo    $t1                 #  |  $t1 = mid * element_size
        addu    $s5, $s1, $t1       # -'  try = array + offset  (kept in $s5)

        # Call compare(key, try).
        move    $a0, $s0            # -.  int32_t sign = compare(key, try);
        move    $a1, $s5            #  |
        jalr    $s4                 # -'  *** the indirect call ***

        # Dispatch on the sign of $v0.
        bltz    $v0, bsearch_less   # if (sign < 0)
        bgtz    $v0, bsearch_greater # else if (sign > 0)
        # ── equal: return try ──
        move    $v0, $s5            # -.  return try;
        j       bsearch_done        # -'

bsearch_less:
        # element_count = element_count / 2  (key < *try, search lower half)
        srl     $s2, $s2, 1         # element_count /= 2;
        j       bsearch_loop
# doc-region-end bsearch loop

bsearch_greater:
        # array = try + element_size,  element_count -= (nel/2 + 1)
        # (key > *try, search upper half above try)
        addu    $s1, $s5, $s3       # array = (char*)try + element_size;
        srl     $t0, $s2, 1         # -.  element_count -= element_count/2 + 1;
                                    #  |  (recomputed: compare may clobber $t*)
        addiu   $t0, $t0, 1         #  |  + 1
        subu    $s2, $s2, $t0       # -'  element_count -= mid + 1
        j       bsearch_loop

bsearch_null:
        li      $v0, 0              # return 0;  (NULL)

bsearch_done:
        # ── Epilogue ──
        lw      $ra,  0($sp)
        lw      $s0,  4($sp)
        lw      $s1,  8($sp)
        lw      $s2, 12($sp)
        lw      $s3, 16($sp)
        lw      $s4, 20($sp)
        lw      $s5, 24($sp)
        addiu   $sp, $sp, 32
        jr      $ra

#==============================================================
# atexit + exit — the cleanup-on-exit chain.
#
# This is the second `jalr` lesson in the curriculum (after
# bsearch).  Where bsearch jalr's a single comparator once per
# iteration, exit walks a TABLE of function pointers in reverse
# order, jalr'ing each entry.  Same indirect-call primitive,
# now applied to a callback registry.
#
# Library state lives in .data:
#   handlers[]      — array of MAX_ATEXIT function pointers
#   handler_count   — how many have been registered
#==============================================================
        .data
        .align  2
        .globl  handlers
handlers:        .space 128         # MAX_ATEXIT (32) * 4 bytes
        .globl  handler_count
handler_count:   .word  0

        .text

#--------------------------------------------------------------
# atexit(function) — append function to handlers[]; return 0 on success,
# -1 if the table is full.
#
# Pure leaf — no jal, no $ra save, no $s* touched.
#
# int atexit(void (*function)(void))
#
#  SYMBOL TABLE (routine: atexit — leaf, register-based)
#
#  C variable | memory addr | register | C type  | bytes | role / notes
#  -----------+-------------+----------+---------+-------+----------------------------
#  function   | —           | $a0      | fn ptr  |   4   | the handler to register
#  (count)    | —           | $t0      | int32_t |   4   | working copy of handler_count
#  (return)   | —           | $v0      | int     |   4   | 0, or -1 when the table is full
#--------------------------------------------------------------
        .globl  atexit
atexit:
        lw      $t0, handler_count  # -.  if (handler_count >= MAX_ATEXIT)
        li      $t1, 32             #  |  MAX_ATEXIT
        bge     $t0, $t1, atexit_full # -'  full -> return -1
        # handlers[count] = function
        sll     $t2, $t0, 2         # -.  handlers[handler_count] = function; handler_count++;
        la      $t3, handlers       #  |
        addu    $t3, $t3, $t2       #  |  &handlers[handler_count]
        sw      $a0, 0($t3)         #  |  = function
                                    #  |  handler_count++
        addiu   $t0, $t0, 1         #  |  handler_count + 1
        sw      $t0, handler_count  # -'
        li      $v0, 0              # -.  return 0;
        jr      $ra                 # -'
atexit_full:
        li      $v0, -1             # -.  return -1;
        jr      $ra                 # -'

#--------------------------------------------------------------
# exit(status) — walk handlers[] in reverse-registration order,
# call each, then jump to _Exit(status).
#
# Non-leaf: we `jalr` each handler in a loop.  Loop state ($s0
# = current index, $s1 = saved status, $s2 = base of handlers
# table) must survive across each call, so it lives in $s regs.
#
# Frame layout (20 bytes):
#   0($sp)  $ra            (so we can be jal'd in turn, even though
#                           the trailing _Exit means we never restore)
#   4($sp)  $s0  (i)
#   8($sp)  $s1  (status)
#   12($sp) $s2  (handlers base)
#   16($sp) (padding for 8-byte alignment habit)
#
# At exit_done we tail-call _Exit via `j _Exit` rather than `jal`
# — saves one entry of `jal` overhead since _Exit never returns
# (it transfers to the kernel via syscall 17).  We deliberately
# DON'T restore the $s* regs in the tail-call path: there's no
# caller waiting to read them.
#
# void exit(int status)
#
#  SYMBOL TABLE (routine: exit — non-leaf, register-based ($s0..$s2 live across the jalr))
#
#  C variable  | memory addr | register | C type    | bytes | role / notes
#  ------------+-------------+----------+-----------+-------+----------------------------
#  status      | —           | $s1      | int       |   4   | arrives in $a0; handed to _Exit
#  i           | —           | $s0      | int32_t   |   4   | handler index, counts down to 0
#  (handlers)  | —           | $s2      | fn ptr *  |   4   | &handlers[0], the loop's base
#  (fn)        | —           | $t1      | fn ptr    |   4   | transient: handlers[i]
#  (saved $ra) | 0($sp)      | —        | code addr |   4   | never restored: exit tail-calls _Exit
#  (saved $s0) | 4($sp)      | —        | —         |   4   | the caller's $s0
#  (saved $s1) | 8($sp)      | —        | —         |   4   | the caller's $s1
#  (saved $s2) | 12($sp)     | —        | —         |   4   | the caller's $s2
#--------------------------------------------------------------
        .globl  exit
exit:
        # ── Prologue ──
        addiu   $sp, $sp, -20
        sw      $ra,  0($sp)
        sw      $s0,  4($sp)
        sw      $s1,  8($sp)
        sw      $s2, 12($sp)

        move    $s1, $a0            # status (arrives in $a0)
# doc-region-begin exit loop
        lw      $s0, handler_count  # -.  int32_t i = handler_count - 1;
        addiu   $s0, $s0, -1        # -'
        la      $s2, handlers       # &handlers[0], the loop's base

exit_loop:
        bltz    $s0, exit_done      # for (...; i >= 0; ...)  (i < 0: done)

        # fn = handlers[i]
        sll     $t0, $s0, 2         # -.  handlers[i]();
        addu    $t0, $s2, $t0       #  |  &handlers[i]
        lw      $t1, 0($t0)         #  |  $t1 = handlers[i]
                                    #  |  then call it via the pointer
        jalr    $t1                 # -'  *** the indirect call ***

        addiu   $s0, $s0, -1        # i--
        j       exit_loop

exit_done:
        # Tail-call _Exit($s1).  No frame teardown — we're not
        # returning, so the saved $s* regs and $ra never get
        # restored (and don't need to be: the syscall in _Exit
        # transfers control to the kernel).
        move    $a0, $s1            # -.  _Exit(status);
        j       _Exit               # -'  tail call: _Exit never returns
# doc-region-end exit loop
