# Software ALU: closer to the books' diagrams

**Status:** proposed — steps 1 and 2 done (the mapping and the proposal below); step 3
waits on the open questions

**Priority:** 6

**Difficulty:** 4

**Created:** 2026-12-11 (William Emerison Six <billsix@gmail.com>).

**Depends on:** `tasks/archive/2026/12/11/apue-c-subset-reference-for-the-alu.md`
(done).

## BLUF

The software ALU is for learning, so its C should follow the circuit diagrams in
Patterson & Hennessy (*Computer Organization and Design*, chapter 3 and appendix A) as
closely as C allows: one function per box in a figure, named as the figure names it,
wired as the figure wires it. That may mean dropping helpers that do not appear in a
diagram, such as the bitwise-operation function (the maintainer, 2026-12-11: "we may not
even want something like the bitwise function"). Done = each ALU function cites the
figure it implements, and every helper that has no figure is either removed or kept with
a written reason.

## Plan

1. List the figures the ALU follows and map each `src/alu.c` function onto them; list
   the helpers with no figure.
2. Propose the changes (a table: function, figure, keep / rewrite / remove) and wait for
   the maintainer's answer.
3. Apply them in the subset from `tasks/reference/teaching-c-subset.md`.

## Step 1: the mapping (the agent, 2026-12-11)

The figure numbers are the ones `src/alu.c` already cites (appendix A, chapter 3). They
were not checked against a copy of the book: which edition the maintainer reads is
question 1, and later editions move the ALU appendix to B.

| `src/alu.c` function | Figure or passage it follows | Has a figure? |
| -- | -- | -- |
| `bit_of`, `place_bit` | none: reading and placing one wire of a 32-bit word | no |
| `and_gate`, `or_gate`, `nor_gate` | the gates (appendix A.2) | yes |
| `xor_gate` | used inside the full adder's sum; P&H's ALU has no XOR operation | partly |
| `multiplexer` | the 2-to-1 multiplexer (appendix A.3) | yes |
| `bitwise` (a gate per bit, gate passed as a function pointer) | none: P&H do AND and OR inside each one-bit ALU slice | no |
| `invert` | the Binvert line, which P&H draw as a multiplexer inside each slice | no, as a separate function |
| `full_adder` | the one-bit full adder (A.5.2) | yes |
| `alu_add_with_carry` | the ripple-carry adder: 32 slices chained by carry (A.5.10) | yes, but as an adder only, not the full slice |
| `alu_subtract_with_carry` | a + ~b + 1 (A.5, "Subtraction") | text |
| `alu_and`, `alu_or`, `alu_xor`, `alu_nor` | P&H get AND and OR from the slice's Operation multiplexer and NOR from Ainvert + Binvert into AND (De Morgan); XOR has no figure | no |
| `alu_set_on_less_than` | the Set and Less lines and the most-significant-bit slice with overflow detection (A.5, "Tailoring the 32-bit ALU to MIPS") | text, computed outside the slices |
| `alu_set_on_less_than_unsigned` | none: read from the subtractor's carry out | no |
| `barrel_shift` and the three shifts | none in the chapters the code cites | no |
| `alu_multiply_unsigned` | the refined multiplier (3.5) | yes |
| `negate`, `negate_pair`, `alu_multiply` | "Signed Multiplication" (3.3): convert to positive, negate when the signs differ | text |
| `alu_divide_unsigned` | the improved divider (3.11) | yes |
| `alu_divide` | "Signed Division" (3.4) | text |
| `arithmetic_*` | none: the switch between the ALU and the host, outside the book's scope | n/a |

## Step 2: the proposal

| Function | Proposal |
| -- | -- |
| `alu_add_with_carry`, `invert`, `bitwise`, `alu_and`, `alu_or`, `alu_nor`, `alu_subtract*`, `alu_set_on_less_than` | **Rewrite** as P&H's design: a one-bit ALU slice with Ainvert, Binvert, CarryIn, Less and a 2-bit Operation multiplexer (AND, OR, add, less), a separate most-significant-bit slice that also yields Set and Overflow, and a 32-slice ALU whose Set feeds slice 0's Less. `bitwise` and `invert` go away; and, or, nor, add, sub and slt become control-line settings of one function, as in the figure's control table. (Question 2) |
| `alu_xor` | No figure. Either a fifth Operation input in each slice, or its own loop of XOR gates outside the ALU. (Question 3) |
| `bit_of`, `place_bit` | **Keep**, with a comment that they stand in for the wires of a 32-bit bus, unless the bus becomes a `bool[32]`. (Question 4) |
| `barrel_shift` | **Keep** the five-stage multiplexer shifter with its comment naming it as the design the code follows, since P&H draw none. (Question 5) |
| `alu_set_on_less_than_unsigned` | **Keep**, read from the subtractor's carry out, with that reason in its comment. |
| `full_adder`, `multiplexer`, the gates, the multiplier and the divider | **Keep**; add the figure each follows where the comment lacks it. |
| `negate`, `negate_pair`, `alu_multiply`, `alu_divide` | **Keep**: they implement the book's text for signed operations, and say so. |

## Open questions

1. Which edition of *Computer Organization and Design* should the comments cite? The
   code cites appendix A and figures 3.5 and 3.11, unchecked; the agent recommends the
   edition you teach from, and will renumber every citation to it.
2. Rewrite and, or, nor, add, sub and slt as P&H's one-bit ALU slice with Ainvert,
   Binvert, Operation and Less, chained 32 times (removing `bitwise` and `invert`)? The
   agent recommends yes: it is the figure the chapter builds up to.
3. For `xor`, which P&H's ALU lacks: (a) a fifth input on each slice's Operation
   multiplexer, or (b) its own loop of XOR gates outside the slice? The agent recommends
   (b), so the slice matches the figure exactly.
4. Keep the 32-bit bus as a `uint32_t` read through `bit_of` / `place_bit`, rather than
   a `bool[32]` array? The agent recommends keeping the `uint32_t`: `run.c` and the
   `arithmetic_*` functions pass words.
5. Keep the five-stage barrel shifter, which has no P&H figure, rather than writing a
   shifter as repeated one-bit shifts? The agent recommends keeping it.
