# Write SpimC in the C teaching mode's window, compile it, and step the result

**Status:** proposed — needs go-ahead

**Priority:** 7

**Difficulty:** 5

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

**Depends on:** `tasks/explain-gui-c-imgui.md`; do not start before it is done

**Next:** `tasks/explain-gui-web-file-system.md` (the same thing in the browser)

## BLUF

In the native C teaching mode (`make gui-c`), let the user write a C program in the
spimcc language, compile it to our assembly with `spimcc`, and step the result, without
leaving the window. Done means a program typed into the window compiles and runs there,
and a mistake in it shows the compiler's message at its line.

## Context

- **The request (William Emerison Six <billsix@gmail.com>, 2026-12-23):** "Make a task
  that maybe blocked for a little bit, but for the imgui c++, I want to be able to
  actually compile our C code into our assembly code, interactively, using the spimcc
  language. As a first task, get it done natively for the native gui." The rest of the
  request, the browser's file system, is `tasks/explain-gui-web-file-system.md`.
- **What it waits on** is only the window. The compiler is ready enough: `spimcc`
  compiles every demo inside SpimC, and itself
  (`tasks/archive/2026/12/23/spimcc-against-every-example.md`).
- **Read first:** `tasks/reference/spimc-subset.md`, `tasks/explain-gui-c-imgui.md`, and
  `examples/src/lang/spimcc/test_spimcc.py`, which already works out which shared `.asm`
  files a compiled program needs.
- **How `spimcc` runs.** It reads one program on stdin, writes assembly on stdout, and
  stops at the first error with a line-numbered message and exit status 1. It keeps its
  state in globals and never resets it, so each compile needs a fresh start of the
  program. meson builds it natively but does not install it.
- **The compiled assembly suits this window.** It has a SYMBOL TABLE for each routine
  and brackets around each C statement with the statement's text, which is what the
  teaching mode reads to show the C beside the instructions.
- **Related:** `tasks/explain-gui-assembler-phases-and-typed-instructions.md` asks for
  typed-in *assembly* instructions in the Python and Rust windows.

## Decisions

1. The compiler is the students' `spimcc`, in C. The Haskell one
   (`tasks/spimcc-haskell-definition.md`) defines the language and is not shipped in a
   window.
2. The native window runs `spimcc` as a separate program, once per compile. That gives
   the fresh start it needs, and a crash in it cannot take the window down.
3. Calling the compiler goes behind one function, "C text in; assembly or an error with
   its line out". The browser cannot start programs, so it needs another body for it.

## Plan

1. Add a C source panel: an edit box, Open, Save, and Compile. Open lists the demos'
   `.c` files as well as the user's.
2. On Compile, run `spimcc`. On success, load the assembly with the shared `.asm` files
   it needs, and start the program. On an error, keep the old program and mark the line.
3. While stepping, mark the C line the instruction came from as well as the assembly
   line. The brackets carry the statement's text but no line number; if matching the
   text is not reliable, ask before changing `spimcc`'s output.
4. Test without a display: a session command compiles a program, and a test runs it on
   each demo in SpimC and on one bad program.

## Open questions

1. Should compiling be only in the C program's window, or also in the Python and Rust
   ones? Recommended: only the C one; the other two would each need the panel and the
   call, and the request names only this one.
