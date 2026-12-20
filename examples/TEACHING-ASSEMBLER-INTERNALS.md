# Teaching assembler internals with spim

For students who've worked through the demos under `src/` and want to look one layer
deeper — *how does the assembler actually turn the text I wrote into bytes in memory?* —
spim ships with four teaching surfaces that together cover that question.

This doc walks through a tiny example program and explains what each surface shows you,
with concrete invocations and excerpted output.

## The four surfaces

| Flag | Layer | What it shows |
| -- | -- | -- |
| `-print-ast` | Parse | The abstract syntax tree the parser built from your source |
| `-show-expansion` | Parse | Just the pseudo-op wrappers and their parser-level expansions |
| `-listing` | Assemble | An ordered event trace: every label defined, instruction emitted, data byte written, forward reference resolved |
| `-explain` | Runtime | Per-instruction narration during execution — the C it stands for, what it read and wrote, and (from level 3) its encoding |

Together they let a student answer:

- *What did the parser see?* → `-print-ast`
- *What did the parser rewrite my pseudo-ops into?* → `-show-expansion`
- *What bytes ended up in memory and in what order?* → `-listing`
- *What does each instruction do when it runs?* → `-explain`

## How the assembler works — parse to a tree, then emit

spim's parser builds an **abstract syntax tree** from your source, then a separate
`emit_ast` pass walks the tree calling the action helpers that write into memory and the
symbol table:

- **Parse** — the recursive-descent parser turns each statement into an AST node
  (expanding pseudo-ops into their real instructions as child nodes). Nothing is
  committed to memory yet.
- **Emit** — `emit_ast` walks the tree in source order and calls the action helpers
  (`r_type_inst`, `store_word`, `record_label`, …) that commit each node's effect.

Building the tree first is what makes structural inspection possible (`-print-ast`,
`-show-expansion`, `-print-ast-json`).

(Historical note: spim once also carried an inline "syntax-directed translation" path
that emitted directly during the parse, selectable with a `-parser=` flag. It was
removed in 2026 once the AST became the sole driver; there is no mode to choose any
more.)

The teaching flags below just add observers or dump the tree; the parse-then-emit
pipeline is the same either way:

| Flag | Effect |
| -- | -- |
| `-listing FILE` | fire the assemble-time event observer to FILE |
| `-explain` | narrate each instruction as it executes |
| `-print-ast` | dump the tree and exit without emitting |
| `-show-expansion` | dump just the pseudo-op expansions and exit |
| `-print-ast-json` | dump the tree as JSON and exit |

## A worked example

Save this as `hello.asm`:

```asm
        .text
        .globl  main
main:
        li      $v0, 4           # syscall 4 = print_string
        la      $a0, msg         # load address of msg
        syscall
        li      $v0, 17          # syscall 17 = exit2
        addi    $a0, $0, 0       # exit code 0
        syscall

        .data
msg:    .asciiz "hello, world\n"
```

Then run each surface in turn.

### 1. `-print-ast`: the tree

```sh
spimulator -noexception -print-ast -f hello.asm
```

Output:

```
[line 1] FILE source=hello.asm
  [line 1] DIR_TEXT
  [line 2] DIR_GLOBL name=main
  [line 3] LABEL_DEF name=main (placement)
  [line 4] PSEUDO mnemonic=li
    [line 4] INST_I op=ori rt=2 rs=0 imm=4
  [line 5] PSEUDO mnemonic=la
    [line 5] INST_I op=ori rt=4 rs=0 imm=msg
  [line 6] INST_R op=syscall rd=0 rs=0 rt=0
  [line 7] PSEUDO mnemonic=li
    [line 7] INST_I op=ori rt=2 rs=0 imm=17
  [line 8] INST_I op=addi rt=4 rs=0 imm=0
  [line 9] INST_R op=syscall rd=0 rs=0 rt=0
  [line 11] DIR_DATA
  [line 12] LABEL_DEF name=msg (placement)
  [line 12] DATA_STRING len=13 null_term=yes value="hello, world\n"
```

This is the **shape** of your source as the parser understands it. Notice that:

- Each `li`, `la` source line has become a `PSEUDO` node — the parser knows you wrote a
  pseudo-op and what real instruction it's rewriting into.
- `syscall` is `INST_R` (`op=syscall`) with all-zero register fields.
- `.asciiz "hello, world\n"` became one `DATA_STRING` node with length=13 and
  `null_term=yes` (the trailing `\0`).

The tree is the same data structure the assembler uses to drive emit — there is nothing
else hidden.

### 2. `-show-expansion`: just the rewrites

```sh
spimulator -noexception -show-expansion -f hello.asm
```

Output:

```
[line 4] PSEUDO mnemonic=li
  [line 4] INST_I op=ori rt=2 rs=0 imm=4
[line 5] PSEUDO mnemonic=la
  [line 5] INST_I op=ori rt=4 rs=0 imm=msg
[line 7] PSEUDO mnemonic=li
  [line 7] INST_I op=ori rt=2 rs=0 imm=17
```

Strips away everything that isn't a pseudo-op wrapper, so you can quickly see *exactly*
what gets rewritten. Reading this, a student should walk away knowing:

- `li $rt, IMMEDIATE` becomes `ori $rt, $0, IMMEDIATE` (the parser-level rewrite — for
  small immediates that fit in 16 bits).
- `la $rt, label` becomes `ori $rt, $0, label`-style addressing (the parser's first cut;
  the encoder may further split into `lui + ori` if the address doesn't fit 16 bits —
  that step isn't visible in the AST but does show in the listing below).

### 3. `-listing`: every byte the assembler writes

```sh
spimulator -noexception -assemble -listing - -f hello.asm 2>&1
```

Output:

```
line    3  label  main                     defined at 0x00400000  (global)
line    4  text   0x00400000  [0x00400000]  0x34020004  ori $v0, $r0, 4                 ; 4:         li      $v0, 4           # syscall 4 = print_string
  0x34020004
line    5  fref   0x00400004  uses unresolved symbol 'msg'
line    5  text   0x00400004  [0x00400004]  0x3c010000  lui $at, 0 [msg]                ; 5:         la      $a0, msg         # load address of msg
  0x3c010000
line    5  fref   0x00400008  uses unresolved symbol 'msg'
line    5  text   0x00400008  [0x00400008]  0x34240000  ori $a0, $at, 0 [msg]           ; 5:         la      $a0, msg         # load address of msg
  0x34240000
line    6  text   0x0040000c  [0x0040000c]  0x0000000c  syscall
  0x0000000c
line    7  text   0x00400010  [0x00400010]  0x34020011  ori $v0, $r0, 17                ; 7:         li      $v0, 17          # syscall 17 = exit2
  0x34020011
line    8  text   0x00400014  [0x00400014]  0x20040000  addi $a0, $r0, 0                ; 8:         addi    $a0, $0, 0       # exit code 0
  0x20040000
line    9  text   0x00400018  [0x00400018]  0x0000000c  syscall
  0x0000000c
line   12  label  msg                      defined at 0x10010000
line   12  data   0x10010000  string  len=13 (+\0)
line   12  fres   0x00400008  patched 'msg' = 0x10010000
line   12  fres   0x00400004  patched 'msg' = 0x10010000
```

This is the **emit** trace. Things to notice:

- `la $a0, msg` (one source line) emitted as **`lui $at, ...; ori $a0, $at, ...`** — two
  instructions. The parser's PSEUDO node showed only one INST_I (the parser-level
  rewrite), but the encoder split it further when the immediate didn't fit. *This is the
  deeper layer of expansion that `-show-expansion` doesn't capture* — you only see it by
  looking at what actually got written.
- The hex encoding (after the bracketed address, and again on the line below each `text`
  event) is the literal 32-bit word written at that address. You can verify by hand:
  `ori $v0, $0, 4` should be `0x34020004` (opcode 0x0d, rs=0, rt=2, imm=4).
- The events come in source order: the text first, then the `.data` string at
  0x10010000. The directive decides the segment, and each segment has its own next
  address.
- `la $a0, msg` uses `msg` before it is defined, so each of its two words is first
  written with a placeholder (`lui $at, 0`) and logged as a forward reference (`fref`).
  When line 12 defines `msg`, both words are patched (`fres`) with its address,
  0x10010000.
- `-assemble` stops after assembly. Without it, spim would go on to run the program, and
  with `-noexception` there is no startup code to call `main`.

### 4. `-explain`: each instruction at runtime

```sh
spimulator -explain -f hello.asm
```

Narrates each instruction after it runs, for a reader who knows a little C. Level 1 (the
default) prints one line per source line: the instruction, the same thing as a C
statement, and what changed, grouped under the file's statement comments. `-explain=2`
gives each instruction a block that leads with an `=>` outcome line and lists what it
read and wrote; `-explain=3` adds the machine's rules and the bit-field diagram, and
`-explain=4` the decoder walkthrough ("opcode=0x0d selects `ori`"). `-practice` shows a
debugger's register display in its place. An instruction that runs again gets one line,
so a loop does not bury the reader.

## What each surface is good for

- **`-print-ast` / `-print-ast-json`** — when you're curious about the parser as a thing
  in itself, or you want to write tooling that consumes the structure (the `-json`
  variant is a clean data surface for IDE plugins, GUIs, autograders, etc.).

- **`-show-expansion`** — for a quick "what's the rewrite shape" answer. Particularly
  clear in office-hours conversations where a student asks "is `move` an instruction?".

- **`-listing`** — for understanding the **assemble-time** mechanic of what's actually
  getting written to memory. Pairs naturally with `-print-ast` for the parse-vs-emit
  comparison.

- **`-explain`** — for understanding the **runtime** mechanic of individual
  instructions.

## Suggested reading order for the internals

1. Work through `examples/src/intro/` and at least one demo from
   `examples/src/algorithms/` to get comfortable writing MIPS.
2. Re-run any of those programs with `-explain=2` to see runtime narration.
3. Try `-show-expansion` on something with `la` and `li` to see the parser-level pseudo
   rewrites.
4. Then `-print-ast` on the same program to see the full tree.
5. Finally `-listing - 2>&1 | less` to follow the assembler's byte-by-byte commit order.

The combined experience: starting from source you wrote, you can trace exactly how each
layer turns it into runnable bytes.

## Where the layers stop being visible

Three deeper layers exist but aren't directly inspectable from these flags:

- **The MIPS instruction encoder inside `src/instruction.c`** — when a 32-bit immediate
  doesn't fit a 16-bit field, the encoder splits it into `lui + ori` (or `addu + ori`).
  The split happens during the emit pass and shows up in `-listing` as separate text
  events, but the parser-level AST doesn't capture the split.
- **The dynamic linker** — there isn't one. spim is single-file; forward-reference
  resolution is built into the parser via the symbol table.
- **The CPU pipeline** — spim is an architecturally accurate interpreter but not a
  microarchitectural one. No branch prediction, no pipeline stalls; `-explain` shows the
  architectural state, not the microarchitectural one.

## Source for these tools

For students who want to look at the source:

- The AST lives in `include/ast.h` and `src/ast.c`.
- The parser-to-AST construction is in `src/parser.c`.
- The emit pass that walks the AST and calls action helpers is also in `src/parser.c`
  (`emit_ast` near the bottom).
- The event-log layer that produces `-listing` is in `include/assembler-event.h` and
  `src/assembler-event.c`.
- The runtime narration that produces `-explain` is in `src/explain-views.c` (the
  views), `src/explain-c.c` (the C rendering) and `src/explain.c` (the machine prose and
  the encoding diagrams).

Each of those four pieces is independently understandable; you can read them in any
order.
