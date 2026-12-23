# C and assembly files inside the browser version, with room for the user's own

**Status:** proposed — needs go-ahead

**Priority:** 8

**Difficulty:** 5

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

**Depends on:** `tasks/explain-gui-webassembly.md` and
`tasks/explain-gui-compile-spimc.md`; do not start before both are done

## BLUF

Give the browser version of the teaching mode a pretend file system that comes with the
examples' C and assembly source, where the user can also type in new programs, compile
them and run them. Done means a student with only a browser can open a demo, change it,
save it under a new name, compile it with `spimcc`, and step it.

## Context

- **The request (William Emerison Six <billsix@gmail.com>, 2026-12-23):** "Whenever
  we're able to make the web version, and the C compiler is ready, I want a fake file
  system for the web assembly, with C source code and assembly language preloaded, with
  the ability for the user to type in new programs into that fake file system."

- **Emscripten supplies the file system.** Its default one is in memory, C code uses it
  through the ordinary `open` and `read`, and files can be put in it at build time. It
  is empty again after a reload, unless its IndexedDB variant is used to keep files in
  the browser's own storage.

- **`spimcc` cannot be started as a program in a browser**, and its system calls are
  inline assembly for real processors (`examples/src/os.h`), which WebAssembly does not
  have. Two ways to run it:

  | Way | For | Against |
  | -- | -- | -- |
  | (a) Compile `spimcc.c` to WebAssembly as a module of its own, with a small replacement for the `os_*` calls | fast; each compile starts a fresh module | a second module, and a branch in `os.h` or a replacement header |
  | (b) Run `spimcc`'s own compiled assembly on the simulator inside the page | nothing new to compile; the compiler is itself a program the student can step | slower; the engine holds one program at a time, so compiling replaces the loaded one |

  For (b), measured natively in the project's image on 2026-12-23: 1.4 s to compile
  `helloworld.c` and 2.4 s for `hanoi.c`, whose output was identical to native
  `spimcc`'s. WebAssembly will be slower than that. Recommended: (a).

## Plan

1. Preload the demos' `.c` and `.asm` files, and the shared `.asm` files that compiled
   programs load, in the same directories as in `examples/src/`.
2. Point the window's Open and Save at that file system, with a separate directory for
   the user's files, so that a preloaded demo is never overwritten.
3. Add the browser's body for the compile function of
   `tasks/explain-gui-compile-spimc.md`, by way (a) or (b).
4. Let the user download a file and upload one, since the pretend file system is
   otherwise a dead end for their work.
5. Test under Node: every demo in SpimC compiles to the same assembly as with the native
   `spimcc`.

## Open questions

1. Should the programs a user types in still be there after the page is reloaded? (a)
   Yes, kept in that browser's storage. (b) No, gone unless downloaded. Recommended:
   (a), since losing a program to a reload is a bad surprise for a student.
