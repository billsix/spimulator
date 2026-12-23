..
   Copyright 2002 Jonathan Bartlett
   Copyright 2026 William Emerison Six (MIPS/spimulator port)

   Permission is granted to copy, distribute and/or modify this
   document under the terms of the GNU Free Documentation License,
   Version 1.1 or any later version published by the Free Software
   Foundation; with no Invariant Sections, with no Front-Cover Texts,
   and with no Back-Cover Texts.  A copy of the license is included in fdl.xml

   This appendix tours programs from the spimulator examples curriculum
   (../../../examples/src), referenced in place, with real output and
   -explain traces captured from spimulator.

.. _examplesappendix:

Worked Examples and Debugging Output
====================================

This appendix tours a large slice of the spimulator **examples
curriculum** — the collection of MIPS programs under ``examples/src/`` —
explaining what each does, showing it run, and (for a few) walking
through spimulator's ``-explain`` narration. It has two purposes: to see
fuller programs than the focused chapter examples, and to learn to read
the debugger's per-instruction output.

Run any of these from the repository root. Some take command-line
arguments; the Unix filters read standard input::

   spimulator -f examples/src/intro/exit/exit.asm ; echo $?
   printf 'hello\n' | spimulator -f examples/src/transforms/rot13/rot13.asm

.. _explainlevels:

Reading ``-explain`` output
---------------------------

``-explain`` (short form ``-x``) makes spimulator narrate execution one
instruction at a time, for a reader who knows a little C. It prints a
short note describing the format, then, for each line of the program
that runs, one line::

     105  li $a0, 0                  a0 = 0;                        a0 = 0

— the **line number** in the source file, the **instruction** as
written, the same thing as a **C statement** (a register is a variable
named without its ``$``), and **what changed**. The lines are grouped
under the statement comments of the ``.asm`` file, so each C statement
heads the instructions that carry it out; a statement the file marks with
a bracket in the comment column (``-.`` … ``-'``) is shown, indented,
above its instructions.

How much spimulator says is set by the level, ``-explain=N``:

- **0** — silent; the program just runs.
- **1** — the C view above, and how the program exited. This is what
  bare ``-explain`` gives.
- **2** — a block for each instruction: a line starting ``=>`` that says
  what it did, then what it was in C, what it read, what it wrote and
  which line runs next. A term is explained the first time it appears
  (``new here``). When the assembler wrote a different instruction than
  the one on the line, the block's first line shows it.
- **3** — adds the machine's rules for the instruction and a bit-layout
  box showing its fields.
- **4** — replaces the box with a step-by-step decode of the 32-bit word.

At every level the program runs exactly as it does without
``-explain``: the same output, the same exceptions, the same exit
status. An instruction that runs a second time prints one line, not its
whole block, so a loop stays readable. Three more flags choose what to
look at: ``-explain-only=LABEL`` narrates only the routine named,
``-encoding`` adds the bit-layout box at any level, and ``-practice``
shows what a debugger shows (every register after each step, the
changed ones marked) for when you want to find the change yourself.

The *same* instruction — the ``li $a0, 0`` that begins ``exit`` — at
four levels. At ``-explain=1``::

     105  li $a0, 0                  a0 = 0;                        a0 = 0

At ``-explain=2`` (the instruction's block)::

   line 105  li $a0, 0                    (assembled as: ori $a0, $zero, 0)
     => a0 = 0
        in C      a0 = 0;
        wrote     $a0: 1 -> 0
        next      line 106 (PC 0x0040002c)

Here the source says ``li`` and the assembler wrote ``ori``: ``li`` is a
pseudo-instruction, and this is the real instruction produced for it.
At ``-explain=3`` (adds the machine's rules and the bit-layout box)::

        machine   OR Immediate — computed $zero OR zero-extended immediate;
                  the result was placed in $a0.

     ┌────────┬───────┬───────┬──────────────────┐
     │ 001101 │ 00000 │ 00100 │ 0000000000000000 │
     └────────┴───────┴───────┴──────────────────┘
       opcode    rs      rt        immediate (16-bit)
       = 0x0d  = $zero = $a0     = 0  (unsigned) / 0x0000
     -> opcode=0x0d selects the `ori` instruction.

At ``-explain=4`` (walks the decode)::

     Step 1 — start with the opcode.
       Opcode 0x0d in the primary table is `ori`. This is an
       I-type instruction; the rest of the word is rs, rt, and
       a 16-bit unsigned immediate.
     Step 2 — read the remaining I-type fields.
       rs = $zero   rt = $a0   imm = 0  (0x0000)

**How to read it.** For each step ask three things: *what was
written*, *where does control go next*, and *which C statement is this
part of*. Everything else can wait:

- the startup and exit code — until you study how a program starts;
- addresses and the PC — until a branch is more to you than "go to that
  line";
- ``$at`` and the second half of a two-instruction line — until
  pseudo-instructions are covered;
- sign extension, traps, alignment and the encoding — until you ask for
  them with a higher level.

Knowing what to pass over is the skill a debugger will demand of you,
because a debugger shows every register after every step and marks
nothing. ``-practice`` is that display with the changes starred;
``-practice=unmarked`` is the same with no stars. When you can follow a
loop there, you no longer need the narration; exercises on both follow
``print1through10`` below.

Start low to follow control flow; raise the level to dissect one
instruction (at the prompt, ``more`` does that for the step just run).
Every program also runs through spimulator's startup code first
(``__start`` in ``exceptions.s``), which builds ``argc``/``argv`` and
calls ``main``; the narration sums it up in one line.

Part 1 — Intro
--------------

exit
~~~~

**exit** (``intro/exit``) does one thing: ends the process with a status
code. In C it is a single call:

.. literalinclude:: ../../../examples/src/intro/exit/exit.c
   :language: c
   :start-after: doc-region-begin start
   :end-before: doc-region-end start
   :caption: intro/exit/exit.c

.. literalinclude:: ../../../examples/src/intro/exit/exit.asm
   :language: gas
   :start-after: doc-region-begin exit syscall
   :end-before: doc-region-end exit syscall
   :caption: intro/exit/exit.asm

``os_exit(0)`` becomes the syscall sequence dissected at the top of this
appendix: the status (0) into ``$a0``, the call number (17, ``exit2``)
into ``$v0``, then ``syscall``. The status is what the shell reads as
``$?``.

helloworld
~~~~~~~~~~

**helloworld** (``intro/helloworld``) prints a string and exits:

.. literalinclude:: ../../../examples/src/intro/helloworld/helloworld.c
   :language: c
   :start-after: doc-region-begin main
   :end-before: doc-region-end main
   :caption: intro/helloworld/helloworld.c

.. literalinclude:: ../../../examples/src/intro/helloworld/helloworld.asm
   :language: gas
   :start-after: doc-region-begin main
   :end-before: doc-region-end main
   :caption: intro/helloworld/helloworld.asm — main

The ``print_string(...)`` call is ``print_string`` syscall 4: ``$v0`` =
4 selects it, and ``$a0`` gets the *address* of the string — loaded with
``la`` (load address), since (load/store architecture) you can't name a
memory location directly. ``main`` then sets ``$v0`` back to 0 and
``jr $ra``: returning from ``main`` lets spimulator's startup code use
``$v0`` as the exit status. (Every syscall clobbered ``$v0`` with its
call number, which is why the explicit ``li $v0, 0`` is needed before
returning.) ::

   $ spimulator -f .../helloworld.asm
   hello world

print1through10
~~~~~~~~~~~~~~~

**print1through10** (``intro/print1through10``) is a counting loop:

.. literalinclude:: ../../../examples/src/intro/print1through10/print1through10.c
   :language: c
   :start-after: doc-region-begin start
   :end-before: doc-region-end start
   :caption: intro/print1through10/print1through10.c

.. literalinclude:: ../../../examples/src/intro/print1through10/print1through10.asm
   :language: gas
   :start-after: doc-region-begin main
   :end-before: doc-region-end main
   :caption: intro/print1through10/print1through10.asm — main

``main`` builds an 8-byte frame (the caller's ``$fp`` and one slot), and
``i`` lives in that slot, ``-8($fp)``; ``$t0`` is only a working copy,
loaded with ``lw`` and stored back with ``sw``. The C
``while (i <= 10)`` becomes a test-at-the-top loop:
``bgt $t0, 10, endOfLoop`` leaves when the counter exceeds 10, the body
prints ``i`` (``print_int``, syscall 1) and a newline,
``lw``/``addiu``/``sw`` is the ``i++``, and ``b beginningOfLoop`` jumps
back. It actually counts 0 through 10 (the C starts ``i`` at 0)::

   $ spimulator -f .../print1through10.asm
   0 1 2 3 4 5 6 7 8 9 10

Under ``-explain=1`` you can watch the loop turn — the same lines
recur as ``i`` climbs by one each pass::

   i++;
     102  lw $t0, -8($fp)            t0 = i;                        t0 = 0
     103  addiu $t0, $t0, 1          t0 = t0 + 1;                   t0: 0 -> 1
     104  sw $t0, -8($fp)            i = t0;                        i: 0 -> 1
     105  b beginningOfLoop          goto beginningOfLoop;          go to beginningOfLoop (line 88)
   pass 2 of the loop at beginningOfLoop

Practice: the register display
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

Before you move on, read the same loop the way a debugger shows it.
``-practice`` prints, after each step, the line that ran, the PC of the
next instruction, ``hi`` and ``lo``, and all 32 registers; a ``*``
marks each register that changed, and a ``*memory`` line gives a word
of memory that a store changed. These are the steps of the second pass
through ``i++`` (lines 102 to 105), and the line that runs after them::

   $ spimulator -practice -f .../print1through10.asm

   line 102  lw $t0, -8($fp)
     pc 0x00400064   hi 0   lo 0
     zero 0             at 1               v0 4               v1 0
     a0 0x10010000      a1 0x7fffffd8      a2 0x7fffffe0      a3 0
     t0 1               t1 0               t2 0               t3 0
     ...
     gp 0x10008000      sp 0x7fffffcc      fp 0x7fffffd4      ra 0x00400018

   line 103  addiu $t0, $t0, 1
     pc 0x00400068   hi 0   lo 0
     zero 0             at 1               v0 4               v1 0
     a0 0x10010000      a1 0x7fffffd8      a2 0x7fffffe0      a3 0
    *t0 2               t1 0               t2 0               t3 0
     ...
     gp 0x10008000      sp 0x7fffffcc      fp 0x7fffffd4      ra 0x00400018

   line 104  sw $t0, -8($fp)
     pc 0x0040006c   hi 0   lo 0
     zero 0             at 1               v0 4               v1 0
     a0 0x10010000      a1 0x7fffffd8      a2 0x7fffffe0      a3 0
     t0 2               t1 0               t2 0               t3 0
     ...
     gp 0x10008000      sp 0x7fffffcc      fp 0x7fffffd4      ra 0x00400018
     *memory 0x7fffffcc: 1 -> 2

   line 105  b beginningOfLoop            (assembled as: bgez $zero, beginningOfLoop)
     pc 0x0040003c   hi 0   lo 0
     ...

   line 88   lw $t0, -8($fp)
     pc 0x00400040   hi 0   lo 0
     ...

(The ``...`` stands for the four rows of registers that hold 0 the
whole time, ``t4`` to ``k1``; the simulator prints them.)

1. Line 102 loads ``i`` into ``$t0``, yet ``t0`` carries no star. Why?
2. Which address holds the C variable ``i``? Name two places in the
   display that tell you.
3. What is ``i`` after line 104, and which line of the display says so?
4. After line 105, the PC is ``0x0040003c``. Which source line is at
   that address?

Now the same display with no stars, ``-practice=unmarked``, as a
debugger shows it. These are lines 92 and 93 of the third pass::

   line 92   lw $a0, -8($fp)
     pc 0x0040004c   hi 0   lo 0
     zero 0             at 1               v0 4               v1 0
     a0 2               a1 0x7fffffd8      a2 0x7fffffe0      a3 0
     t0 2               t1 0               t2 0               t3 0
     ...
     gp 0x10008000      sp 0x7fffffcc      fp 0x7fffffd4      ra 0x00400018

   line 93   li $v0, 1                    (assembled as: ori $v0, $zero, 1)
     pc 0x00400050   hi 0   lo 0
     zero 0             at 1               v0 1               v1 0
     a0 2               a1 0x7fffffd8      a2 0x7fffffe0      a3 0
     t0 2               t1 0               t2 0               t3 0
     ...
     gp 0x10008000      sp 0x7fffffcc      fp 0x7fffffd4      ra 0x00400018

5. Which register did line 93 change, and from what to what? (Compare
   it with the step before; nothing marks it.)
6. What will the ``syscall`` on line 94 print?

**Answers.**

1. ``$t0`` already held 1: line 88, at the top of this pass, loaded
   ``i`` into it, and nothing changed it since. A star marks a change,
   not a write.
2. ``0x7fffffcc``. The ``*memory`` line under line 104 names it, and
   ``-8($fp)`` with ``fp 0x7fffffd4`` is ``0x7fffffd4 - 8``. (It is
   also ``sp``: ``main``'s frame is 8 bytes, and ``i`` is its lowest
   word.)
3. 2: the line ``*memory 0x7fffffcc: 1 -> 2``. ``$t0`` holds 2 as well,
   but only the store makes it ``i``.
4. Line 88, ``lw $t0, -8($fp)`` at ``beginningOfLoop``: the next step
   shown is line 88. The ``pc`` under a step is the address of the
   instruction that runs next.
5. ``v0``, from 4 to 1: line 97 had set it to 4 for ``print_string``.
   This is the reading a debugger asks of you: look for the value that
   differs from the step before.
6. ``2``: ``$v0`` is 1, which asks for ``print_int``, and ``$a0`` holds
   2, which line 92 loaded from ``i``.

increment-ints
~~~~~~~~~~~~~~

**increment-ints** (``intro/increment-ints``) is a small lesson in
pre- versus post-increment:

.. literalinclude:: ../../../examples/src/intro/increment-ints/increment-ints.c
   :language: c
   :start-after: doc-region-begin start
   :end-before: doc-region-end start
   :caption: intro/increment-ints/increment-ints.c

.. literalinclude:: ../../../examples/src/intro/increment-ints/increment-ints-1.asm
   :language: gas
   :start-after: doc-region-begin print pre-increment
   :end-before: doc-region-end print pre-increment
   :caption: intro/increment-ints/increment-ints-1.asm — first computation

The C ``++a + 5`` increments ``a`` *first* (to 6) then adds 5, giving
11; ``b++ + 5`` uses ``b`` (5) and adds 5, giving 10, *then* increments
``b``. ``a`` and ``b`` live in the frame slots ``-8($fp)`` and
``-12($fp)``, each loaded into ``$t0`` to work on. The MIPS makes the
ordering explicit: for ``++a`` it does ``addiu $t0, $t0, 1`` and stores
the new ``a`` *before* computing ``addiu $a0, $t0, 5``; for ``b++`` it
computes ``addiu $a0, $t0, 5`` from the old ``b`` first, prints, and
only then does ``addiu $t0, $t0, 1`` and stores it back. The output is
``11 / 6 / 10 / 6``.

yes
~~~

**yes** (``intro/yes``) is the tightest possible loop — print ``y``
forever:

.. literalinclude:: ../../../examples/src/intro/yes/yes.c
   :language: c
   :start-after: doc-region-begin start
   :end-before: doc-region-end start
   :caption: intro/yes/yes.c

.. literalinclude:: ../../../examples/src/intro/yes/yes.asm
   :language: gas
   :start-after: doc-region-begin main
   :end-before: doc-region-end main
   :caption: intro/yes/yes.asm — main

The MIPS shows a small optimization the C compiler would also find:
``print_string`` always wants the same two arguments (``$v0`` = 4,
``$a0`` = the string), so they are set up *once* before the loop, and
the loop itself is just ``syscall`` followed by an unconditional
``j forever``. Stop it with Ctrl-C.

Part 2 — Algorithms
-------------------

fizzbuzz
~~~~~~~~

**fizzbuzz** (``algorithms/fizzbuzz``) — the classic interview warm-up:

.. literalinclude:: ../../../examples/src/algorithms/fizzbuzz/fizzbuzz.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: algorithms/fizzbuzz/fizzbuzz.c — my_main

.. literalinclude:: ../../../examples/src/algorithms/fizzbuzz/fizzbuzz.asm
   :language: gas
   :start-after: doc-region-begin fizz buzz ladder
   :end-before: doc-region-end fizz buzz ladder
   :caption: algorithms/fizzbuzz/fizzbuzz.asm — the Fizz/Buzz ladder

The interesting MIPS detail is the modulo test. MIPS has **no remainder
instruction** — instead, ``div $t0, $t1`` divides and leaves the
quotient in the ``LO`` register and the **remainder in ``HI``**;
``mfhi $t2`` ("move from HI") fetches it. All three remainders are
computed up front into ``$t2``, ``$t3`` and ``$t4`` (``i`` itself lives
at ``-16($fp)``); then ``i % 15 == 0`` is ``bnez $t2, try3`` (branch if
the remainder is non-zero) to the next test. The three tests cascade
exactly as the C's ``if/else if`` ladder does::

   $ spimulator -f .../string-to-int.asm -f .../fizzbuzz.asm 15
   1 2 Fizz 4 Buzz Fizz 7 8 Fizz Buzz 11 Fizz 13 14 FizzBuzz

sieve
~~~~~

**sieve** (``algorithms/sieve``) finds primes with the Sieve of
Eratosthenes:

.. literalinclude:: ../../../examples/src/algorithms/sieve/sieve.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: algorithms/sieve/sieve.c — my_main

.. literalinclude:: ../../../examples/src/algorithms/sieve/sieve.asm
   :language: gas
   :start-after: doc-region-begin allocate and mark
   :end-before: doc-region-end allocate and mark
   :caption: algorithms/sieve/sieve.asm — allocate and mark

Two MIPS techniques stand out. First, **dynamic allocation**: ``sbrk``
(syscall 9) grows the heap by ``limit + 1`` bytes and returns the base
of the new block in ``$v0`` — the dynamic memory of
:ref:`intermediatememory`. Second, the sieve is a *byte* array, so it
uses ``lbu`` (load byte unsigned) to test a flag and ``sb`` (store byte)
to mark a composite, rather than the word ``lw``/``sw``. The ``i * i``
bound is computed with ``mult``/``mflo`` (the product's low word)::

   $ spimulator -f .../string-to-int.asm -f .../sieve.asm 30
   2 3 5 7 11 13 17 19 23 29

bubble-sort
~~~~~~~~~~~

**bubble-sort** (``algorithms/bubble-sort``) reads integers from stdin
and sorts them in place:

.. literalinclude:: ../../../examples/src/algorithms/bubble-sort/bubble-sort.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: algorithms/bubble-sort/bubble-sort.c — my_main

.. literalinclude:: ../../../examples/src/algorithms/bubble-sort/bubble-sort.asm
   :language: gas
   :start-after: doc-region-begin read loop
   :end-before: doc-region-end read loop
   :caption: algorithms/bubble-sort/bubble-sort.asm — reading the input

Reading is the instructive part. ``read_int`` (syscall 5) returns the
integer in ``$v0`` *and* sets ``$a3`` to 1 at end of file — so
``bnez $a3, after_read`` ends the input loop. Each value is stored into
the ``data`` array at index ``n`` (whose home is the frame slot
``-12($fp)``): because the elements are words, ``sll $t1, $t0, 2``
multiplies the index by 4 (shift left by 2) to turn it into a byte
offset, which is then added to the array's base — the
manual index arithmetic MIPS requires (it has no scaled-index mode). The
sort itself is the textbook nested-loop swap.

binary-search
~~~~~~~~~~~~~

**binary-search** (``algorithms/binary-search``) takes a target on the
command line, reads a sorted array of ints from standard input, and looks
for the target in it both ways:

.. literalinclude:: ../../../examples/src/algorithms/binary-search/binary-search.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: algorithms/binary-search/binary-search.c — my_main

.. literalinclude:: ../../../examples/src/algorithms/binary-search/binary-search.asm
   :language: gas
   :start-after: doc-region-begin compare and halve
   :end-before: doc-region-end compare and halve
   :caption: algorithms/binary-search/binary-search.asm — the binary search

The binary search keeps its ``lo``, ``hi`` and ``mid`` indexes in its
frame (``-16($fp)``, ``-20($fp)`` and ``-24($fp)``) and computes the
midpoint in ``$t3`` as ``mid = (lo + hi) / 2`` — and "divide by 2" is just
``srl $t3, $t3, 1`` (shift right by 1), cheaper than a ``div``. The word
at ``data[mid]`` is reached with the same ``sll ..., 2`` (×4) index
arithmetic as bubble-sort, then three branches decide the case: equal
(``beq`` → found), greater (search the lower half), otherwise the upper
half. It is worth running it next to ``linear_search`` in the same
program to feel the difference the algorithm makes.

Part 3 — Unix filters
---------------------

These read standard input and write standard output, so they drop into
a pipeline like any Unix tool. ``wc`` (below) is dissected in full; the
rest of the toolchest follows, each with its C and the telling part of
its MIPS.

tr
~~

**tr** (``transforms/tr``) is the archetype — a byte-at-a-time transform
(here, lowercase to uppercase):

.. literalinclude:: ../../../examples/src/transforms/tr/tr.c
   :language: c
   :start-after: doc-region-begin start
   :end-before: doc-region-end start
   :caption: transforms/tr/tr.c

.. literalinclude:: ../../../examples/src/transforms/tr/tr.asm
   :language: gas
   :start-after: doc-region-begin main loop
   :end-before: doc-region-end main loop
   :caption: transforms/tr/tr.asm

``read_char`` (syscall 12) returns one byte in ``$v0``, or -1 at end of
file. For each byte, if it's between ``'a'`` and ``'z'`` the program
subtracts 32 (``'a' - 'A'``) to uppercase it, then ``print_char`` (syscall
11). The whole filter is this read-transform-write loop::

   $ printf 'hello\n' | spimulator -f .../tr.asm
   HELLO

rot13
~~~~~

**rot13** (``transforms/rot13``) has tr's shape but a more interesting
transform — rotate each letter 13 places, wrapping around:

.. literalinclude:: ../../../examples/src/transforms/rot13/rot13.c
   :language: c
   :start-after: doc-region-begin start
   :end-before: doc-region-end start
   :caption: transforms/rot13/rot13.c

.. literalinclude:: ../../../examples/src/transforms/rot13/rot13.asm
   :language: gas
   :start-after: doc-region-begin main loop
   :end-before: doc-region-end main loop
   :caption: transforms/rot13/rot13.asm

The wraparound is ``(ch - 'a' + 13) % 26``, and the ``% 26`` is again a
``div`` followed by ``mfhi`` (MIPS has no remainder instruction). Because
ROT13 is its own inverse, running it twice returns the original — a handy
self-check::

   $ printf 'Hello, World!\n' | spimulator -f .../rot13.asm | spimulator -f .../rot13.asm
   Hello, World!

head
~~~~

**head** (``transforms/head``) prints the first N lines (default 10),
with an ``-n N`` flag:

.. literalinclude:: ../../../examples/src/transforms/head/head.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: transforms/head/head.c — my_main

.. literalinclude:: ../../../examples/src/transforms/head/head.asm
   :language: gas
   :start-after: doc-region-begin read loop
   :end-before: doc-region-end read loop
   :caption: transforms/head/head.asm — the line-counting loop

It parses ``-n N`` from ``argv`` (``strcmp`` from ``lib/libstr`` finds
the flag, and ``parse_int`` from the shared ``string-to-int.asm`` reads
the number), then copies bytes while counting newlines, stopping once the
line count reaches the limit::

   $ printf 'a\nb\nc\nd\n' | spimulator -f .../string-to-int.asm -f .../libstr.asm -f .../head.asm -n 2
   a
   b

rev
~~~

**rev** (``transforms/rev``) reverses each line:

.. literalinclude:: ../../../examples/src/transforms/rev/rev.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: transforms/rev/rev.c — my_main

.. literalinclude:: ../../../examples/src/transforms/rev/rev.asm
   :language: gas
   :start-after: doc-region-begin main to flush
   :end-before: doc-region-end main to flush
   :caption: transforms/rev/rev.asm

Unlike a pure streaming filter, ``rev`` must hold a whole line before it
can print it back to front: it reads bytes into a line buffer until a
newline (the length ``len`` kept at ``-16($fp)``), then walks an index
down from ``len - 1`` to 0, printing each character::

   $ printf 'abcde\n' | spimulator -f .../rev.asm
   edcba

expand
~~~~~~

**expand** (``transforms/expand``) turns tabs into spaces, keeping
columns aligned:

.. literalinclude:: ../../../examples/src/transforms/expand/expand.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: transforms/expand/expand.c — my_main

.. literalinclude:: ../../../examples/src/transforms/expand/expand.asm
   :language: gas
   :start-after: doc-region-begin main to first read
   :end-before: doc-region-end main to first read
   :caption: transforms/expand/expand.asm

The trick is a *column counter*, ``col``, kept in the frame slot
``-16($fp)``: a normal byte advances the column by one, a newline resets
it to zero, and a tab emits ``8 - (col & 7)`` spaces, bringing the
column to the next multiple of the tab width — so the alignment depends
on position, not a fixed number of spaces.

uniq
~~~~

**uniq** (``transforms/uniq``) drops adjacent duplicate lines:

.. literalinclude:: ../../../examples/src/transforms/uniq/uniq.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: transforms/uniq/uniq.c — my_main

.. literalinclude:: ../../../examples/src/transforms/uniq/uniq.asm
   :language: gas
   :start-after: doc-region-begin main to newline
   :end-before: doc-region-end main to newline
   :caption: transforms/uniq/uniq.asm

It keeps the *previous* line in a buffer; each new line is compared to it
byte by byte, and printed only if it differs. (Like the real ``uniq``,
it removes only *adjacent* duplicates.) ::

   $ printf 'a\na\nb\n' | spimulator -f .../uniq.asm
   a
   b

nl
~~

**nl** (``transforms/nl``) numbers the lines:

.. literalinclude:: ../../../examples/src/transforms/nl/nl.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: transforms/nl/nl.c — my_main

.. literalinclude:: ../../../examples/src/transforms/nl/nl.asm
   :language: gas
   :start-after: doc-region-begin main to line number
   :end-before: doc-region-end main to line number
   :caption: transforms/nl/nl.asm

A ``line_started`` flag (at ``-24($fp)``) remembers whether the current
line's number has been printed yet; at the first byte of each line
``jal print_padded`` prints the counter ``line_num`` right-aligned in a
6-column field, then a tab and the text, and the counter is bumped at
the newline.

base64
~~~~~~

**base64** (``transforms/base64``) is the most bit-twiddly filter:

.. literalinclude:: ../../../examples/src/transforms/base64/base64.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: transforms/base64/base64.c — my_main

.. literalinclude:: ../../../examples/src/transforms/base64/base64.asm
   :language: gas
   :start-after: doc-region-begin main to first byte
   :end-before: doc-region-end main to first byte
   :caption: transforms/base64/base64.asm

It reads three input bytes at a time (24 bits) and repacks them as four
6-bit groups, each used to index the base64 alphabet. The repacking is
pure shifting and masking — ``srl`` to slide a group down, ``andi`` (or
the ``& 0x3f`` mask) to keep six bits — exactly the kind of work the
:ref:`countingchapter` chapter's bit operations are for::

   $ printf 'Man' | spimulator -f .../base64.asm
   TWFu

tac
~~~

**tac** (``transforms/tac``) prints the lines in reverse order — which,
unlike the streaming filters, means it must hold the *entire* input
first:

.. literalinclude:: ../../../examples/src/transforms/tac/tac.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: transforms/tac/tac.c — my_main

.. literalinclude:: ../../../examples/src/transforms/tac/tac.asm
   :language: gas
   :start-after: doc-region-begin main to buffer growth
   :end-before: doc-region-end main to buffer growth
   :caption: transforms/tac/tac.asm

Because the input can be any size, ``tac`` grows its buffer with
``sbrk`` as it reads (the dynamic-memory idea of
:ref:`intermediatememory`), then scans the buffer backwards, printing
each line as it finds the newline before it::

   $ printf '1\n2\n3\n' | spimulator -f .../tac.asm
   3
   2
   1

wc, in depth
~~~~~~~~~~~~

``transforms/wc`` counts the bytes and lines of its input. It is worth
reading closely, because its three movements — choosing where to read
from, the read loop, and reporting — recur in nearly every filter.

First, the C the MIPS is a port of — every example in the curriculum is
paired with a C version, so you can read the two side by side:

.. literalinclude:: ../../../examples/src/transforms/wc/wc.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: transforms/wc/wc.c — my_main

And the hand-written MIPS that implements it:

.. literalinclude:: ../../../examples/src/transforms/wc/wc.asm
   :language: gas
   :start-after: doc-region-begin main
   :end-before: doc-region-end main
   :caption: transforms/wc/wc.asm — main

*Choosing the input (up to* ``read_loop``\ *).* ``main`` first builds a 24-byte
frame (it makes no ``jal``, so ``$ra`` stays untouched and needs no
slot) and gives each C local a home in it: ``fd`` at ``-8($fp)``,
``byte_count`` at ``-12($fp)``, ``line_count`` at ``-16($fp)``,
``file_arg`` at ``-20($fp)`` and the byte ``c`` at ``-24($fp)``. It
defaults ``fd`` to 0, standard input, then dispatches on ``argc`` (in
``$a0``): exactly one argument means "read stdin"; more than two is a
usage error; exactly two means a filename — or ``-`` — was given. For
two arguments it loads ``argv[1]`` and peeks at its first byte: a lone
``-`` means stdin, while anything else is opened with ``open`` (syscall
13, ``O_RDONLY``), the returned descriptor stored into ``fd``. A
negative return means the open failed, and it branches to
``open_failed``.

*The read loop (from* ``read_loop``\ *).* This is the heart of the program.
``read`` (syscall 14) is asked for **one byte** into ``c``'s own stack
slot (``addiu $a1, $fp, -24`` is ``&c``); it returns the count actually
read in ``$v0``, and ``blez`` (branch if less-than-or-equal zero) leaves
the loop at end of file. Otherwise ``byte_count`` is bumped, the byte is
loaded with ``lb``, and if it equals ``'\n'`` ``line_count`` is bumped
as well. Two things are worth pausing on. First, the *same* ``read``
works whether ``fd`` is standard input or an opened file — to the
program a file descriptor is just a number, which is the whole Unix
"everything is a file" idea. Second, the running state (``fd``,
``byte_count``, ``line_count``) lives in the frame, not in registers:
every ``syscall`` clobbers ``$v0`` (and reading needs ``$a0``–``$a2``),
so each pass reloads what it needs with ``lw`` and stores a counter
straight back with ``sw``, using ``$t0`` only as a working copy.

*Reporting (after the loop).* At end of file it closes the descriptor
(syscall 16), but only if it isn't standard input, then prints the two
tallies with ``print_int`` (syscall 1) and their labels with
``print_string`` (syscall 4), pops the frame and returns 0. The
``open_failed`` and ``usage`` paths each write a message and exit with
status 1 (``exit2``) — the robust-program pattern of
:ref:`developingrobustprograms`. Run it::

   $ printf 'one two\nthree\n' | spimulator -f .../wc.asm
   14 bytes, 2 lines

(14 bytes: ``one two`` is 7, a newline, ``three`` is 5, a newline.)

**od** (``transforms/od``) dumps its input as a byte offset followed by
the byte values, like the Unix ``od`` — handy for seeing exactly what
bytes a file holds::

   $ printf 'AB' | spimulator -f .../od.asm
   0000000   A   B
   0000002

**tail** (``transforms/tail``) keeps only the last N lines, using a ring
buffer so it never has to hold the whole input in memory::

   $ printf '1\n2\n3\n4\n5\n6\n' | spimulator -f .../string-to-int.asm -f .../libstr.asm -f .../tail.asm -n 3
   4
   5
   6

(``transforms/`` also has ``cut`` for column extraction.)

Part 4 — Files
--------------

The file system calls of :ref:`filesch` put to work.

cat
~~~

**cat** (``fileio/cat``) copies a file (or stdin) to standard output:

.. literalinclude:: ../../../examples/src/fileio/cat/cat.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: fileio/cat/cat.c — my_main

.. literalinclude:: ../../../examples/src/fileio/cat/cat.asm
   :language: gas
   :start-after: doc-region-begin read loop
   :end-before: doc-region-end read loop
   :caption: fileio/cat/cat.asm — the copy loop

Where ``wc`` read one byte at a time, ``cat`` reads in **blocks**: each
``read`` (syscall 14) asks for up to 4096 bytes into ``buf`` and returns
the number actually read in ``$v0``; that count is saved as ``n`` (at
``-16($fp)``) and then handed to ``write`` (syscall 15) so only the
bytes that were read are written. ``blez`` ends the loop when ``read``
returns 0 (end of file) or a negative error. Block I/O like this is how
a real tool gets its speed::

   $ spimulator -f .../cat.asm somefile.txt        # prints the file

cp
~~

**cp** (``fileio/cp``) copies one named file to another — the same copy
loop, but with *two* descriptors:

.. literalinclude:: ../../../examples/src/fileio/cp/cp.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: fileio/cp/cp.c — my_main

.. literalinclude:: ../../../examples/src/fileio/cp/cp.asm
   :language: gas
   :start-after: doc-region-begin open both files
   :end-before: doc-region-end open both files
   :caption: fileio/cp/cp.asm — opening source and destination

The source is opened ``O_RDONLY`` (flag 0) and its descriptor saved in
the frame slot ``-12($fp)``; the destination is opened
``O_WRONLY | O_CREAT | O_TRUNC`` (flag ``577`` = ``1 | 0x40 | 0x200``)
with mode ``420`` (octal 0644), its descriptor at ``-16($fp)``. Then a
``read``-from-``src`` / ``write``-to-``dst`` loop, identical in shape to
``cat``'s, copies the bytes. Both fds live in the frame and are reloaded
with ``lw`` before each syscall, because every syscall reuses ``$a0``
and ``$v0``.

cksum
~~~~~

**cksum** (``fileio/cksum``) computes a CRC32 checksum:

.. literalinclude:: ../../../examples/src/fileio/cksum/cksum.asm
   :language: gas
   :start-after: doc-region-begin byte loop
   :end-before: doc-region-end byte loop
   :caption: fileio/cksum/cksum.asm — the CRC update

This is the most arithmetic-heavy file demo. It carries a precomputed
256-entry polynomial table (``crctab`` in ``.data``) and, for each input
byte, folds it into the running CRC ``ck``: load the data byte with
``lbu``, take the top byte of the CRC (``srl $t5, $t0, 24``), XOR in the
data byte, use that as an index into the word table (scaled by 4 with
``sll $t6, $t5, 2``), and XOR the table entry into the CRC shifted left
by 8. It is a good study in keeping a running value in a stack slot
(``ck`` at ``-20($fp)``, loaded and stored back on every byte) across a
byte loop, and in indexing a ``.word`` table::

   $ printf 'hello\n' | spimulator -f .../print-uint.asm -f .../cksum.asm
   3015617425 6

touch
~~~~~

**touch** (``fileio/touch``) creates an empty file — which is just open
followed immediately by close:

.. literalinclude:: ../../../examples/src/fileio/touch/touch.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: fileio/touch/touch.c — my_main

.. literalinclude:: ../../../examples/src/fileio/touch/touch.asm
   :language: gas
   :start-after: doc-region-begin main
   :end-before: doc-region-end main
   :caption: fileio/touch/touch.asm — main

``open`` with ``O_WRONLY | O_CREAT`` (flag ``65``) brings the file into
existence if it isn't there; nothing is written, and ``close`` (syscall
16) finishes. The descriptor is kept in ``fd``'s slot, ``-12($fp)``. A
negative descriptor means the create failed (e.g. a bad path), handled
by the error branch ``open_failed``.

comm
~~~~

**comm** (``fileio/comm``) opens *two* files at once and compares their
sorted lines, printing three columns — lines only in the first (no
indent), only in the second (one tab), and common to both (two tabs):

.. literalinclude:: ../../../examples/src/fileio/comm/comm.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: fileio/comm/comm.c — my_main

It keeps two open descriptors and a one-line buffer for each, reading a
fresh line from whichever side "fell behind" in the comparison — the
classic merge of two sorted streams. The column a line lands in is just
how many tabs are printed before it::

   $ spimulator -f .../comm.asm file1 file2
   apple                 # only in file1
           banana        # common to both (two tabs)
           cherry
       date              # only in file2 (one tab)

(``fileio/`` also has ``nologin``, a minimal open/close demo.)

Part 5 — Command-line arguments
-------------------------------

These take ``argv``; the numeric ones parse it with ``parse_int``, whose
assembly is the shared ``examples/src/string-to-int.asm``: a demo loads it
with ``-f`` before its own file, and its ``jal parse_int`` resolves across
the two. ``factorial``, the first of them, keeps a private copy named
``atoi`` so that it can walk through it.

echo
~~~~

**echo** (``arguments/echo``) prints its arguments, space-separated:

.. literalinclude:: ../../../examples/src/arguments/echo/echo.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: arguments/echo/echo.c — my_main

.. literalinclude:: ../../../examples/src/arguments/echo/echo.asm
   :language: gas
   :start-after: doc-region-begin argv loop
   :end-before: doc-region-end argv loop
   :caption: arguments/echo/echo.asm — the argv loop

This is the clearest look at how ``argv`` is walked. ``argv`` is an
array of pointers; ``main`` homes ``argc``, ``argv`` and ``i`` in its
frame (``-8($fp)``, ``-12($fp)``, ``-16($fp)``). To reach ``argv[i]``
the loop loads ``i`` and computes ``i * 4`` (``sll $t0, $t0, 2`` —
pointers are 4 bytes), adds it to the array base, then ``lw`` loads the
pointer and ``print_string`` prints it. The loop counts ``i`` from 1
(skipping ``argv[0]``, the program name) up to ``argc``::

   $ spimulator -f .../echo.asm hello world
   hello world

factorial
~~~~~~~~~

**factorial** (``arguments/factorial``) computes N! from a command-line N:

.. literalinclude:: ../../../examples/src/arguments/factorial/factorial.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: arguments/factorial/factorial.c — my_main

.. literalinclude:: ../../../examples/src/arguments/factorial/factorial.asm
   :language: gas
   :start-after: doc-region-begin main and loop
   :end-before: doc-region-end main and loop
   :caption: arguments/factorial/factorial.asm — main

``main`` saves ``$ra`` in its frame (it calls ``jal atoi``), parses
``argv[1]`` and stores the result as ``n`` at ``-12($fp)``, then
multiplies ``result`` (at ``-16($fp)``) down with ``mult``/``mflo``,
storing both back to their slots on every pass. Past 12! the product
overflows 32 bits and the output goes wrong — a worthwhile thing to
observe rather than hide::

   $ spimulator -f .../print-uint.asm -f .../factorial.asm 5
   120

gcd
~~~

**gcd** (``arguments/gcd``) is Euclid's algorithm on two arguments:

.. literalinclude:: ../../../examples/src/arguments/gcd/gcd.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: arguments/gcd/gcd.c — my_main

.. literalinclude:: ../../../examples/src/arguments/gcd/gcd.asm
   :language: gas
   :start-after: doc-region-begin gcd loop
   :end-before: doc-region-end gcd loop
   :caption: arguments/gcd/gcd.asm — the Euclid loop

The loop is wonderfully tight: while ``B`` is non-zero, replace the pair
``(A, B)`` with ``(B, A mod B)``. The ``mod`` is once again ``div``
followed by ``mfhi`` (the remainder), and two ``sw`` instructions do the
swap, writing ``b`` into ``a``'s slot and the remainder into ``b``'s.
Note that ``a`` and ``b`` live in the frame, at ``-16($fp)`` and
``-20($fp)`` — a stack slot survives the ``jal parse_int`` that parsed the
second argument, where a ``$t`` register would not::

   $ spimulator -f .../string-to-int.asm -f .../gcd.asm 48 36
   12

factor
~~~~~~

**factor** (``arguments/factor``) prints the prime factorization:

.. literalinclude:: ../../../examples/src/arguments/factor/factor.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: arguments/factor/factor.c — my_main

.. literalinclude:: ../../../examples/src/arguments/factor/factor.asm
   :language: gas
   :start-after: doc-region-begin main to print factor
   :end-before: doc-region-end main to print factor
   :caption: arguments/factor/factor.asm — main

Trial division: for each candidate divisor ``d`` from 2 while
``d * d <= n``, divide out every factor of ``d`` (printing it each time)
before moving on. The ``d * d`` bound uses ``mult``/``mflo``; the
divisibility test and the division both come from ``div`` (remainder via
``mfhi``, quotient via ``mflo``)::

   $ spimulator -f .../string-to-int.asm -f .../factor.asm 60
   60: 2 2 3 5

seq
~~~

**seq** (``arguments/seq``) prints a range of integers:

.. literalinclude:: ../../../examples/src/arguments/seq/seq.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: arguments/seq/seq.c — my_main

.. literalinclude:: ../../../examples/src/arguments/seq/seq.asm
   :language: gas
   :start-after: doc-region-begin main to print number
   :end-before: doc-region-end main to print number
   :caption: arguments/seq/seq.asm — main

With one argument it counts from 1 to N; with two it parses both
(``parse_int`` twice, ``m`` stored at ``-16($fp)`` before the second call and
``argv`` reloaded from ``-12($fp)`` after the first) and counts from
``m`` up to ``n``, printing each with ``print_int``. If the start is
above the end it prints nothing::

   $ spimulator -f .../string-to-int.asm -f .../seq.asm 1 5
   1 2 3 4 5

tee
~~~

**tee** (``arguments/tee``) copies standard input to standard output
*and* to every file named on the command line:

.. literalinclude:: ../../../examples/src/arguments/tee/tee.c
   :language: c
   :start-after: doc-region-begin my_main
   :end-before: doc-region-end my_main
   :caption: arguments/tee/tee.c — my_main

.. literalinclude:: ../../../examples/src/arguments/tee/tee.asm
   :language: gas
   :start-after: doc-region-begin main to first read
   :end-before: doc-region-end main to first read
   :caption: arguments/tee/tee.asm — main

This shows a *variable* number of file descriptors. First it walks
``argv`` opening each named file (``O_WRONLY|O_CREAT|O_TRUNC``), saving
the descriptors in an array. Then, for each block read from stdin, it
writes to standard output and loops over the descriptor array writing the
same block to each file — a fan-out write::

   $ printf 'shared\n' | spimulator -f .../tee.asm out1 out2
   shared
   # ... and out1 and out2 now both contain "shared"

Part 6 — Recursion
------------------

**fibonacci** (``recursion/fibonacci``) computes the *N*-th Fibonacci
number both iteratively and recursively; its ``fib_rec`` is genuinely
recursive::

   $ spimulator -f .../string-to-int.asm -f .../fibonacci.asm 10
   iter: 55
   rec:  55

.. literalinclude:: ../../../examples/src/recursion/fibonacci/fibonacci.asm
   :language: gas
   :start-after: doc-region-begin fib_rec
   :end-before: doc-region-end fib_rec
   :caption: recursion/fibonacci/fibonacci.asm — fib_rec (the recursive function)

Watch one call descend into the next under ``-explain=1`` (run it as
``... fibonacci.asm 10``). Each entry past the base case opens a fresh
16-byte frame and saves ``$ra``, the caller's ``$fp`` and ``n`` (from
``$a0``, into ``-12($fp)``) before recursing — then the same prologue
appears again, one level deeper, the frames nesting on the stack::

   fr_recurse:
     266  addiu $sp, $sp, -16        sp = sp - 16;                  sp = an address
     267  sw $ra, 12($sp)            *(int *)(sp + 12) = ra;        *(int *)(sp + 12) = an address
     268  sw $fp, 8($sp)             *(int *)(sp + 8) = fp;         *(int *)(sp + 8): 55 -> an address
     269  addiu $fp, $sp, 16         fp = sp + 16;                  fp = an address
     270  sw $a0, -12($fp)           n = a0;                        n: 89 -> 10
   fib_rec(n - 1)
     273  lw $a0, -12($fp)           a0 = n;                        a0 = 10
     274  addi $a0, $a0, -1          a0 = a0 - 1;                   a0: 10 -> 9
     275  jal fib_rec                fib_rec();                     call fib_rec (line 260)
   ...

(The old values a store replaces, 55 and 89 here, are whatever an
earlier call left in that part of the stack.)

That repetition of the prologue, one level deeper each time, *is*
recursion made visible.

Two recursive calls per frame: ``hanoi``
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

**hanoi** (``recursion/hanoi``) prints the moves for the Towers of
Hanoi. The C is the textbook three-line solution::

   $ spimulator -f .../string-to-int.asm -f .../hanoi.asm 3
   Move disk from A to C
   Move disk from A to B
   Move disk from C to B
   Move disk from A to C
   ... (7 moves total)

.. literalinclude:: ../../../examples/src/recursion/hanoi/hanoi.c
   :language: c
   :start-after: doc-region-begin hanoi
   :end-before: doc-region-end hanoi
   :caption: recursion/hanoi/hanoi.c — the recursive function

.. literalinclude:: ../../../examples/src/recursion/hanoi/hanoi.asm
   :language: gas
   :start-after: doc-region-begin hanoi
   :end-before: doc-region-end hanoi
   :caption: recursion/hanoi/hanoi.asm — hanoi(n, src, dst, tmp)

This is the cleanest demonstration in the tree of *why* you save
registers across a call. The function takes four arguments in
``$a0``–``$a3`` (``n``, ``src``, ``dst``, ``tmp``) and calls itself
*twice*. Past the ``beqz $a0, h_done`` base case, the 24-byte frame
saves ``$ra``, the caller's ``$fp`` and all four arguments, ``n`` to
``tmp`` at ``-12($fp)`` down to ``-24($fp)``. The first recursive call,
``hanoi(n-1, src, tmp, dst)``, loads its arguments from those slots in
the new order (``tmp`` into ``$a2``, ``dst`` into ``$a3``). After that
call returns, ``$a0``–``$a3`` are *gone* — the recursion and the
intervening ``print`` syscalls clobbered them — so the print and the
second call, ``hanoi(n-1, tmp, dst, src)``, reload every value from the
frame (``lw $a1, -24($fp)`` and friends) before ``jal``\ ing again. The
frame is the only reason ``src``, ``dst``, and ``tmp`` still exist after
the first descent. Drop the saves and the moves print garbage.

Backtracking: ``queens``
~~~~~~~~~~~~~~~~~~~~~~~~~~

**queens** (``recursion/queens``) solves the N-queens problem by
recursive backtracking, printing each solution as the column chosen in
each row::

   $ spimulator -f .../string-to-int.asm -f .../queens.asm 6
   1 3 5 0 2 4   2 5 1 4 0 3   3 0 4 1 5 2   4 2 0 5 3 1

.. literalinclude:: ../../../examples/src/recursion/queens/queens.c
   :language: c
   :start-after: doc-region-begin solve
   :end-before: doc-region-end solve
   :caption: recursion/queens/queens.c — solve(row)

.. literalinclude:: ../../../examples/src/recursion/queens/queens.asm
   :language: gas
   :start-after: doc-region-begin solve
   :end-before: doc-region-end solve
   :caption: recursion/queens/queens.asm — solve(row), the backtracking core

Backtracking is recursion with a loop inside each frame, and the MIPS
shows exactly that. ``solve`` saves ``$ra``, the caller's ``$fp`` and
its ``row`` argument (at ``-12($fp)``), plus a slot at ``-16($fp)`` for
the loop variable ``col`` — note that ``col`` lives *in the frame*, not
in a register, precisely because the recursive ``jal solve`` in the
middle of the loop would clobber any ``$t`` register holding it. Each
iteration reloads ``row`` and ``col`` from the frame, calls ``safe``,
and on success writes ``columns[row] = col`` (the ``sll $t0, $t0, 2`` is
the familiar ×4 for a word index) before recursing on ``row + 1``. When
``row == N_global`` the recursion bottoms out into ``print_solution``
and returns, and the loop in the parent frame simply advances ``col``
and keeps searching — that resumption of the *caller's* loop after the
*callee* returns is the backtrack.

A bug on purpose: ``get-char-from-user``
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The two ``recursion/get-char-from-user`` demos are the most instructive
in the whole tree, because the first one is *wrong on purpose*. It
allocates a stack frame of the wrong size, so the slot it stores into
lands at an address that is not a multiple of 4 — and a word store to an
unaligned address is illegal on MIPS. Run it under ``-explain=1`` and
you watch the exact instruction blow up::

     111  sw $t0, 0($fp)             *(int *)fp = t0;               exception 5 (an address error on a store): the instruction did not finish
   Exception occurred at PC=0x00400034
     Unaligned address in store: 0x7ffff28b
     Exception 5  [Address error in store]  occurred and ignored
   [the exception handler ran 44 instructions]

The exception handler (at ``0x80000180``) prints the ``Exception 5``
line and resumes the program after the ``sw``; the program ends
with status 133 (128 + exception code 5), with or without ``-explain``.
``$fp`` holds ``0x7ffff28b`` (the exact address depends on the
environment) — not a multiple of 4 — so the ``sw`` faults (exactly the
rule from :ref:`records`). The second demo,
``get-char-from-user-2``, fixes the frame size so every slot is
word-aligned, and it just works::

   $ printf 'x\n' | spimulator -f .../get-char-from-user-2.asm
   ch was 120, value x

This is the best single argument for keeping stack frames a multiple of
4 — and a perfect example of using ``-explain`` to pinpoint a bug.

Calling conventions by hand: ``subrountines``
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The two ``extras/subrountines`` demos compute the same result (printing
``5`` then ``26``) two ways: ``subrountines-1`` spells out the
stack-based calling convention longhand, while ``subrountines-2`` writes
it the idiomatic way. Reading them side by side shows what the
conventions of :ref:`functionschapter` actually buy you::

   $ spimulator -f .../subrountines-1.asm      # -2 prints the same
   5
   26

Part 7 — Libraries
------------------

A small library is just a file of ``.globl`` routines that other
programs call — the idea of :ref:`linking`. The demos here load the
library and the program together, each with its own ``-f``, and the
linker resolves the cross-file ``jal`` targets at load time.

Calling across files: ``ctype-demo``
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

**libctype** (``lib/libctype``) provides the character-classification
functions (``isalpha``, ``isdigit``, ...); **ctype-demo** exercises them
over every printable byte::

   $ spimulator -f examples/src/lib/libctype/libctype.asm \
                -f examples/src/lib/libctype-demo/ctype-demo.asm
   c=32 ' '  alpha=0 alnum=0 digit=0 upper=0 lower=0 space=1  up=' ' lo=' '
   c=33 '!'  alpha=0 alnum=0 digit=0 upper=0 lower=0 space=0  up='!' lo='!'
   ...

.. literalinclude:: ../../../examples/src/lib/libctype-demo/ctype-demo.c
   :language: c
   :start-after: doc-region-begin first tests
   :end-before: doc-region-end first tests
   :caption: lib/libctype-demo/ctype-demo.c — the printing loop (excerpt)

.. literalinclude:: ../../../examples/src/lib/libctype-demo/ctype-demo.asm
   :language: gas
   :start-after: doc-region-begin first test
   :end-before: doc-region-end first test
   :caption: lib/libctype-demo/ctype-demo.asm — main's loop head

The point of this demo is what survives the storm of calls. ``main``
saves the runtime's return address in its frame (at ``-4($fp)``), and
the loop variable ``c`` lives in the frame slot ``-12($fp)``; before
each call that needs it, ``lw $a0, -12($fp)`` loads a fresh copy. The
frame is chosen deliberately because the body ``jal``\ s perhaps a dozen
times per iteration (``_ps``, ``_pi``, then ``isalpha``, ``isalnum``,
``isdigit``, ... each defined in the *other* file), and the loop ends
with ``blt $t0, 127, loop``. Had ``c`` lived only in a ``$t`` or ``$a``
register it would be destroyed by the first ``jal isalpha``. The
``jal isalpha`` itself is the linking lesson: nothing in this file
defines ``isalpha``; the symbol is resolved against ``libctype.asm``
only because both files were passed on the command line, exactly as
:ref:`linking` describes.

A function passed as data: ``bsearch-demo``
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

``lib/libstdlib`` is a second library (``atoi``, ``abs``, ``bsearch``,
``_Exit``). Because its ``atoi`` calls into ``libctype``, its demos load
all three files. **bsearch-demo** calls ``bsearch`` with a *comparison
routine* — a function passed as data, a pointer to code that the library
calls back::

   $ spimulator -f .../libctype.asm -f .../libstdlib.asm -f .../bsearch-demo.asm
   bsearch(5) = idx 0
   bsearch(47) = idx 4
   bsearch(100) = idx 9
   bsearch(23) = idx 2

.. literalinclude:: ../../../examples/src/lib/libstdlib-demo/bsearch-demo.asm
   :language: gas
   :start-after: doc-region-begin int_cmp
   :end-before: doc-region-end int_cmp
   :caption: lib/libstdlib-demo/bsearch-demo.asm — the comparator

.. literalinclude:: ../../../examples/src/lib/libstdlib/libstdlib.asm
   :language: gas
   :start-after: doc-region-begin bsearch loop
   :end-before: doc-region-end bsearch loop
   :caption: lib/libstdlib/libstdlib.asm — bsearch's loop, with the indirect call

The comparator ``int_cmp`` is an ordinary function: load the two ints it
is handed pointers to, subtract, return the sign in ``$v0``. What makes
it interesting is how ``bsearch`` *invokes* it. ``main`` passes the
**address** of ``int_cmp`` as the fifth argument, and ``bsearch`` stashes
it in ``$s4``; the call site is ``jalr $s4`` — "jump and link to the
address in a register" — rather than ``jal somelabel``. That single
instruction is the whole idea of a callback: the library was compiled
with no knowledge of ``int_cmp``, yet calls it on every probe of the
binary search, dispatching on the sign of the returned ``$v0`` to halve
the range. A function pointer is just an address you ``jalr`` to.

Cleanup handlers in reverse: ``atexit-demo``
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

**atexit-demo** registers cleanup handlers with ``atexit`` and then lets
the program exit; the handlers run in **reverse** order of
registration::

   $ spimulator -f .../libctype.asm -f .../libstdlib.asm -f .../atexit-demo.asm
   main about to exit
   handler 3 ran
   handler 2 ran
   handler 1 ran

.. literalinclude:: ../../../examples/src/lib/libstdlib-demo/atexit-demo.c
   :language: c
   :start-after: doc-region-begin handlers and start
   :end-before: doc-region-end handlers and start
   :caption: lib/libstdlib-demo/atexit-demo.c — handlers and _start

.. literalinclude:: ../../../examples/src/lib/libstdlib/libstdlib.asm
   :language: gas
   :start-after: doc-region-begin exit loop
   :end-before: doc-region-end exit loop
   :caption: lib/libstdlib/libstdlib.asm — exit's reverse-walk loop

``atexit`` simply appends each handler's address to a ``handlers[]``
array in the library's data segment and bumps ``handler_count``. The
reversal happens in ``exit``: it loads ``handler_count``, sets ``i =
count - 1``, and walks *downward*, ``jalr``\ ing ``handlers[i]`` each
time — the same function-pointer call as ``bsearch``, but driven by a
table instead of a single argument. Loop state (``i``, the saved status,
the table base) lives in ``$s0``–``$s2`` so it survives each handler
call; when ``i`` goes negative the loop falls through to ``_Exit``, which
hands the status to syscall 17. Registering three handlers and walking
the array backward is exactly why "last registered, first run."

Going further
-------------

This tour covers most of the curriculum; a handful remain under
``examples/src/`` (sequenced in ``examples/READING-ORDER.md``):
``transforms/cut``, ``algorithms/pascals-triangle``, ``intro/clear``,
``extras/print-out-ascii`` and ``extras/testStringsForEquality``, the
other ``libstdlib`` demos (``abs``, ``atoi``, ``exit``), and a few
near-duplicates of programs shown here. Open any of them under
``-explain`` and read along — it is the fastest way to build fluency in
MIPS.
