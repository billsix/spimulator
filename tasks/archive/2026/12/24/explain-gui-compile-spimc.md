# Write SpimC in the C teaching mode's window, compile it, and step the result

**Status:** done 2026-12-24 (go-ahead: William Emerison Six <billsix@gmail.com>,
2026-12-23)

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

The Source window of `make gui-c` holds a program in SpimC or in assembly. "Compile and
load" compiles it with `spimcc` and loads the result; a mistake is shown at its line.
While the program is stepped, the line of C that the instruction came from is marked.
How it works: `tasks/reference/explain-gui-design.md`, "Compiling C in the window".

The request: "for the imgui c++, I want to be able to actually compile our C code into
our assembly code, interactively, using the spimcc language. As a first task, get it
done natively for the native gui." The browser's half is
`tasks/archive/2026/12/24/explain-gui-web-file-system.md`.

## What was decided and done

- Compiling is in the C program only, not the Python and Rust ones (William Emerison Six
  <billsix@gmail.com>, 2026-12-23).
- The compiler is the students' `spimcc`, not the Haskell one that defines the language.
- `spimcc`'s output has no line numbers. Matching the statements' text turned out to be
  reliable, so its output did not change.
- The menus list only the demos that are in SpimC (`tools/gen_gui_pages.py`,
  `build_c_programs`).

## Checks

- The meson test `gui-compile` (`gui/test_compile.py`): the 78 example programs, and one
  written for nested `for` loops. Those in SpimC compile, load, run, and have the right
  line of C for every statement; the others are refused with a line number.
- On a virtual display: a demo compiled and stepped, and an error shown at its line.
- Not checked here: typing in the window on a real display.
