# The teaching mode as a GUI: design for review

**Reference document.** The design for
`tasks/explain-gui-python-imgui-and-rust-tauri.md`, steps 1 and 2 (2026-12-23).
**Nothing here is built.** The sketches wait for the maintainer; the questions are in
the task.

The text mode is read from top to bottom, so it has to say everything in place. A GUI
can keep still and show one step at a time: **what the instruction did stays on screen,
and everything that explains it is a link.** The learner and the wording are the text
mode's (`tasks/reference/teaching-mode-learner-model.md`).

## The windows

`_underlined_` marks a link. The values are those of
`examples/src/intro/print1through10/print1through10.asm` as it reaches line 91.

### 1. The main window

```
+- print1through10.asm ------------------------------------------------------+
| File   View   Help          [Step] [C line] [Back] [Run to line] [Run]     |
| -------------------------------------------------------------------------- |
| int i;                               main  | i = t0;                       |
|    85  addiu $sp, $sp, -8                  |                               |
|    86  sw $fp, 4($sp)                      | i is now 0                    |
|    87  addiu $fp, $sp, 8                   |                               |
| i = 0;                                     | sw copies a register to       |
|    90  li $t0, 0                           | memory.  _learn more_         |
| => 91  sw $t0, -8($fp)                     |                               |
| while (i <= 10) {                          | _-8($fp)_    _$t0_            |
|    95  lw $t0, -8($fp)                     | _the bits_   _the stack_      |
|    96  bgt $t0, 10, endOfLoop              |                               |
| -------------------------------------------------------------------------- |
| Changed: i = 0                             | Output                        |
|  _all registers_   _all memory_            | (nothing printed yet)         |
+----------------------------------------------------------------------------+
```

- **Left: the program**, grouped under its C statements as in the text mode's C view.
- **Right: this step**, in at most three short statements: the instruction as C, what
  changed, and one sentence on the instruction. That is all that shows without a click.
- **Links under it** are the operands and the two larger pictures. `learn more` is there
  the first few times an instruction appears, then goes; its name in the program still
  links.
- **Back** re-reads an earlier step from a stored list. It does not undo the program.

### 2. A static page: the same text whatever the program does

```
+- sw: store word -------------------------------------------------------+
| sw $t0, -8($fp)            *(int *)(fp - 8) = t0;                      |
|                                                                        |
| Copies the 4 bytes in a register to memory. The address must be a      |
| multiple of 4.   _alignment_                                           |
|                                                                        |
| Bits:  | op 101011 | rs (base) | rt (source) | offset (16 bits) |      |
|          _op_         _rs_        _rt_          _offset_               |
|                                                                        |
| Others like it:  _sb_  _sh_  _lw_             _the whole opcode table_ |
+------------------------------------------------------------------------+
```

One page for each instruction, register, system call, field name and glossary term, and
one for each whole table (opcodes, registers, system calls).

### 3. A page with a live part

```
+- -8($fp) -------------------------------------------------------------+
| -8($fp) means: the memory 8 bytes below the address in $fp.           |
|                                                                       |
|   Here:  $fp        0x7ffffea8                                        |
|          minus 8    0x7ffffea0   <- i lives here                      |
|                                                                       |
| This is called base + offset addressing. A function finds each of its |
| variables this way, because $fp stays put while the function runs.    |
|                                                                       |
| See also:  _$fp_   _the stack_   _lw_   _sw_                          |
+-----------------------------------------------------------------------+
```

A static explanation with the present step's numbers put in. Without a running program
the "Here" part is left out.

### 4. The memory window: live

```
+- Memory -------------------------------------------------------------------+
| Show:  (*) the stack  ( ) my data  ( ) the program    Go to: [__________]  |
| Values:  (*) decimal  ( ) hex  ( ) binary  ( ) characters   [x] follow $sp |
| -------------------------------------------------------------------------- |
|   address       value   name                  higher addresses             |
|   0x7ffffea8        1   argc                  <- $fp                       |
|   0x7ffffea4        0   saved $fp                                          |
| * 0x7ffffea0        0   i                     <- $sp    just written       |
|   0x7ffffe9c        0                         below the stack: not in use  |
|                                               lower addresses              |
+----------------------------------------------------------------------------+
```

It follows the program as it steps. The register window works the same way, with 32
rows, and shares the choice of decimal, hex or binary.

## What goes where

| The text mode prints | In the GUI | Kind | Source |
| -- | -- | -- | -- |
| the `=>` outcome line and `in C` | the step panel | live | `line_outcome`, `source_c` in the step's facts |
| the C statement headings | the program panel | live | `explain_source` |
| `read`, `wrote` | the changed line; the rest in the register and memory windows | live | `reads`, `writes`, `memory_*` in the step's facts |
| `next` | the arrow in the program panel | live | `next_program_counter` |
| `new here` terms | a link to the term's page | static | the glossary, `_GLOSSARY` in `explain_views.py` |
| instruction-class notes and level 3's machine rules | the instruction's page | static, with a live "Here" part | `explain.py` |
| the bit-field box | the instruction's page, and `the bits` with this instruction's own | both | `include/opcodes.tsv`; the encoding views |
| the decode frames | the opcode-table page, with the path to this instruction lit | both | `include/opcodes.tsv` |
| the stack pictures | the memory window on the stack | live | the machine's memory |
| `try` hints, `more`, `watch` | not needed: the windows show it |  |  |
| `-practice` | View menu: hide the step panel, unmark the changes | live |  |
| repeated and startup steps, shortened to a line | Run to line; startup skipped, with a menu item to see it |  |  |

## Opening a link

- **Python (imgui):** a second window inside the program's window. A link followed from
  it replaces its page, with a Back button; holding Ctrl opens another. Every page is
  drawn by the program.
- **Rust (Tauri):** a real second window, reused in the same way. The static pages are
  HTML files the program carries, so they also open in a browser on their own.

## How it is built

- **One source for the pages.** A generator writes the static pages from
  `include/opcodes.tsv` and the glossary as Markdown, committed like the opcode tables.
  Each GUI renders the same files. The glossary is written out three times today, in C,
  Python and Rust; it would become a data file that all of them are generated from.
- **One seam in each port.** `explain_after` gathers a step's facts and then prints
  them. A GUI needs the first half alone: a public function that returns the facts of
  the step just run. The text mode calls the same function, so its output does not
  change.
- **Stepping** is `run_program` with a step count of 1, which the REPL already uses.
- **Reading input** blocks inside the engine. The engine therefore runs on its own
  thread, and the output panel turns into an input box when the program asks to read.
- **Fatal errors** end the process in both ports. The GUI has to catch that and show the
  message, so that a bad program does not close the window.
- **Where it lives:** `port/python/spimulator_gui/`, with imgui-bundle and glfw as
  towersofhanoi has them, and `port/rust/tauri/`, a crate of its own. Neither port's
  text build gains a dependency.

## The first slice

Step `print1through10` in Python, with the main window, the pages for `sw`, `$fp` and
`-8($fp)`, and the memory window. It is enough to judge the amount of text on screen,
which is what this design is about, before the other pages are generated.
