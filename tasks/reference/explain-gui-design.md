# The graphical teaching modes: how they work and why

**Reference document.** Three programs show the teaching mode in windows: one on the C
engine with Dear ImGui (`gui/`), one on the Python port with Dear ImGui
(`port/python/spimulator_gui/`), one on the Rust port with Tauri (`port/rust/tauri/`).
They look and behave alike. How to run them is in `README.md`, "The graphical teaching
mode". The records are
`tasks/archive/2026/12/23/explain-gui-python-imgui-and-rust-tauri.md` and
`tasks/archive/2026/12/24/explain-gui-c-imgui.md`, with
`tasks/archive/2026/12/24/explain-gui-webassembly.md` for the browser.

The text mode is read from top to bottom, so it says everything in place. A window can
keep still and show one step at a time: **what the instruction did stays on screen, and
what explains it is behind a link.** The learner is the text mode's
(`tasks/reference/teaching-mode-learner-model.md`).

## The parts

| Part | C | Python | Rust |
| -- | -- | -- | -- |
| the engine, with a recorder in its teaching mode | `src/explain-views.c`, `explain_record_steps` | `spimulator_py/explain_views.py`, `record_steps` | `src/explain_views.rs`, `record_steps` |
| the session: load, step, run, look; answers as data | `gui/session.c` | `spimulator_gui/session.py` | `src/session.rs` |
| the window | `gui/window.c`, over `gui/imgui-wrapper.h` | `spimulator_gui/app.py` | `tauri/src/main.rs` and `tauri/frontend/` |
| the explanation pages and the list of demos | `gui/pages.c` | `port/gui/pages.json`, `port/gui/demos.json` | the same files |

- **The engine is not changed by being watched.** The teaching mode already gathers the
  facts of each step in one structure and then prints them. With a recorder set, it
  hands them over and prints nothing.
- **The session is the contract between them.** It takes the same commands in all three
  and answers with the same JSON. `port/harness/compare_sessions.py` (the meson test
  `gui-sessions`) runs every example program through all of them and fails on any
  difference, and on any link to a page that does not exist. So the windows can hold no
  knowledge of the machine, and most of the work is tested without a display.
- **The pages are generated.** `tools/gen_gui_pages.py` (`make generate`) writes them
  from `include/opcodes.tsv`, the Python port's glossary and
  `port/gui/instructions.txt`, which has one sentence for each instruction. It also
  writes `port/gui/pages.html`, the same pages for a browser, `gui/pages.c`, the same
  pages as C data (so the C program needs no JSON reader), and `demos.json`, from the
  commands in the demos' header comments. The meson test `generated_gui_pages` fails
  when a committed file is out of date.

## What is in the window

- **Program:** the source, with the next line and the line of the step shown marked. A
  click on a line number sets a breakpoint; a right-click runs to the line.

- **This step:** the C statement, the instruction, the instruction as C, what changed,
  and one sentence. "In detail" adds the registers read and written, the bits of the
  instruction and the machine's rules.

- **Registers** and **Memory**, in decimal, hex, binary or as characters. The stack is
  drawn with the highest address on top, so that it grows downward on the screen.

- **Output**, with a line to type into. A program that is about to read more than it has
  been given waits, instead of blocking the window.

- **Explanations:** a link opens its page in one explanation window, which has a Back
  button; Ctrl-click opens another.

- **View:** practice hides what each step did until asked, as `-practice` does. "What
  the assembler did" shows the syntax tree and the assembler's listing.

- **Settings:** the command line's machine options. A change restarts the program.

- **Source** (the C program only): write SpimC or assembly, load it, and see the line of
  C that the next instruction came from.

## Links between the windows

A register leads to **Registers**, an instruction in memory to its line in **Program**,
and an address to **Memory** and, when a line of the source is at it, to that line in
**Program** too. The window comes to the front, opened if it was collapsed, and what was
asked for is in the middle and lights up for a moment. Resting the pointer on a link
shows the value without going there. Memory has a Back button. A register's name in
Registers still leads to its explanation page, and so do the names inside the pages.

- **The sessions decide what is a link**, so the comparison tests it. A state's
  `segments` say which values lie in the program's memory: any such value is a link,
  wherever it is shown. `links KIND TEXT` cuts a text into registers, addresses and the
  rest, and `locate ADDRESS` answers with the region that shows an address, what is
  there, and its line in the source: the instruction's, or for data the one that defines
  the label at exactly that address.
- **Memory is raised last**, so it has the keyboard, and its Back button returns Memory
  only.
- **What a word means depends on the text it is in**, so `links` is told the kind. In
  what a step did (`step`), `t0`, a C variable, a label, a number and the words "an
  address" can each be one; a variable goes before a register, as one may be named `lo`.
  In the assembler's output (`program`) there are labels and `$t0`, and an instruction's
  encoding is left alone, since `beq` begins with the digits of a data address. In a
  message (`message`) only `$t0` and a hex address are, since a label may be an English
  word.
- **Two numbers in memory are not links**: the largest `int32_t` is the stack's last
  byte and the least is where the kernel's text begins, but a program that has them
  nearly always means the numbers.
- **The first and the last word can be in the middle too**: after a link, half a window
  is left free over and under the words. A region chosen by hand has no such space.
- **"An address" shows the words around the one named**, 32 before it and 31 after.

## Widget IDs

Dear ImGui knows a widget by its label and where it was defined, and two with the same
ID lose clicks. How to choose IDs is in github.com/billsix/runClaudeInContainer
`tasks/reference/imgui-native-and-webassembly.md`, "Widget IDs: when to push one". Here:

- **A function that draws a text with links in it takes an ID from its caller** and
  draws in a scope of that name, so its numbered parts cannot meet the caller's.
- **`make gui-check` looks for clashes.** Dear ImGui's own warning sees only the widget
  under the pointer. With `SPIMULATOR_GUI_CHECK_IDS` set, `gui/imgui-wrapper.cpp`
  compares the ID of every button, link, selectable, collapsing header and closed combo
  of a frame, and `port/gui/check_ids.py` does so for the Python window. Text fields,
  menus and tabs are not watched.

**Back**, in Program, re-reads an earlier step from a list of the last 1,000. It does
not undo the program, so the memory window says that it shows memory as it is now.

## Compiling C in the window

Only the C program has this (decided 2026-12-23). `gui/compiler.c` holds it.

- **The compiler is the students' `spimcc`**, run as a program of its own for each
  compile. It never resets its variables, so it needs a fresh start, and a crash in it
  cannot take the window down. Running it is one function, `run_spimcc`, because a
  browser needs another way.
- **What it needs is loaded with it.** A compiled program may call `print_uint` or
  `strlen`, so the shared assembly files that define what it calls are loaded first. The
  list is the one in `examples/src/lang/spimcc/test_spimcc.py`.
- **From an instruction back to its line of C.** `spimcc` writes each statement's text
  over its bracket, but no line number. Its output has the statements in the source's
  order, apart from the step of a `for` loop, so each one is searched for after the one
  before it, and a step backwards. White space and comments do not count.
  `gui/test_compile.py` checks the result on every demo in SpimC, so `spimcc`'s output
  did not have to change.
- **The user's programs have a directory of their own.** A demo opened in the Source
  window is saved there under a new name, never over the demo.

## In a browser

`gui/web/` compiles the C window to WebAssembly with Emscripten. The general facts about
Dear ImGui and Emscripten are in github.com/billsix/runClaudeInContainer
`tasks/reference/imgui-native-and-webassembly.md`; what is particular to this program:

- **The same source runs in both.** `gui_run` hands `frame()` to the browser instead of
  looping. Nothing in the session or the window knows which it is, apart from the font's
  path and the Quit item.
- **The page brings its files**: the examples' source and the font are packed into it
  and appear under `/examples/src` and `/fonts`.
- **The user's programs are in `/programs`**, which Emscripten's IDBFS keeps in the
  browser's own storage: `gui/web/page.js` reads it in before the program starts, and
  `save_program` writes it back. A browser may still clear its storage, so a program can
  be downloaded and uploaded.
- **`spimcc` is a second program in the page.** A page cannot start programs, so
  `run_spimcc` makes a fresh copy of the compiler each time (`createSpimcc`) and calls
  it. It is compiled to JavaScript, because browsers limit starting a WebAssembly
  program at once rather than later. `gui/web/spimcc-os.h` takes the place of
  `examples/src/os.h`, whose system calls are assembly for real processors; `spimcc.c`
  itself is unchanged.
- **A script linked before the program adds to `Module.preRun`** and does not replace
  it: Emscripten's list already holds what unpacks the page's files.
- **`run_error` leaves the engine with `longjmp`**, so every C file is compiled and
  linked with `-sSUPPORT_LONGJMP=emscripten`.
- **The session is also built for Node** (`builddir/web/session.js`), and
  `compare_sessions.py` compares it with the others. For that build
  `gui/web/session-node.js` shows the program the real files and environment.
- **The page is checked in a headless browser** (`gui/web/check-page.mjs`), which fails
  on an error in the console, on a request to another machine, when stepping changes
  nothing, and when a link does not put its address in the middle of the memory.

## Decisions

- **The glossary stays in the engines** rather than moving to a data file they are
  generated from. The pages take it from the Python port, and the port suites already
  fail if that port's text differs from the C engine's, so the pages and the text mode
  cannot differ either. A data file would have changed all four engines for the same
  result.
- **In C, the session gives the engine its own input and output functions** instead of
  redirecting the process's descriptors, as the two ports do. `include/spim.h` lists
  what the engine asks of the program over it; `src/spim.c` answers for the command line
  and `gui/session.c` for the window. A browser has no descriptors to redirect.
- **Our own C wrapper over Dear ImGui**, not `cimgui`, which wraps everything: a
  function is added to `gui/imgui-wrapper.h` when the window first needs it. It takes no
  Dear ImGui types, so the rest of the program is C and does not see the library.
- **SDL2 and OpenGL 3 open the C window**, because github.com/billsix/towersofhanoi
  `cpp/` runs that pair natively and in a browser from one source.
- **The C window never waits.** `frame()` in `gui/window.c` draws one picture and
  returns, so the same code can run in a browser.
- **A file that the program opens is descriptor 3 in every session**, as on the command
  line. The ports keep their own descriptors at 100 and above.
- **An image of its own** (`port/gui/Dockerfile`, `make gui-image`). The simulator's
  image is the test gate and needs neither a web engine nor OpenGL.
- **Only the Wayland socket is mounted**, not the whole of `XDG_RUNTIME_DIR`, which also
  holds the ssh and gpg agents' sockets. The Makefile follows WSL's link for it, and
  leaves Wayland out when there is no socket, so the windows open through X11.
- **The windows follow the desktop's scale.** Under Wayland a window's size is in units
  that the compositor scales, so the program does nothing, except to ask for that:
  Fedora's SDL2 is `sdl2-compat`, which by default makes a unit one pixel
  (`SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY`, set to `0` in `gui_run`). Under X11 a unit is a
  pixel, and the font, the style, the window and every fixed length are scaled by the
  desktop's DPI over 96 (`gui_length`; `scaled` in Python). A new fixed length must go
  through that function. Tauri's web engine scales by itself.
- **The Tauri crate has its own workspace**, outside the Rust port's build, which uses
  the standard library only and is built offline.
- **The Rust engine runs on one thread of its own.** Its state cannot move between
  threads, and it takes over the process's stdin and stdout while it runs. For the same
  reason, a message that the web engine prints during a step can end up in Output.
- **A fatal error in the engine** ends the command-line program. A session catches it
  and shows the message, so a bad program does not close the window.
- **Running to a place stops after 20,000 instructions** and says so, because a program
  that never gets there would freeze the window.

## Checking a change

- `make image` runs the comparison, the linters and the doctests.
- `make gui-check` runs the Tauri crate's and the web page's linters, then opens each
  window on a virtual display, steps a demo in each, and fails if the picture does not
  change, or if the value of `pc` does not lead to its instruction in the middle of the
  memory. It also opens the two Dear ImGui windows on virtual X11 and Wayland desktops
  set to 160 DPI and compares their sizes. It does not run in CI: its image takes long
  to build.
- `make gui-web-check` does the same for the browser version, and compares its session
  and compiles every demo in SpimC there.
