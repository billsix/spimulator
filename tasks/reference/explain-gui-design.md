# The graphical teaching modes: how they work and why

**Reference document.** Two programs show the teaching mode in windows: one on the
Python port with Dear ImGui (`port/python/spimulator_gui/`), one on the Rust port with
Tauri (`port/rust/tauri/`). They look and behave alike. How to run them is in
`README.md`, "The graphical teaching mode". Built 2026-12-23; the record is
`tasks/archive/2026/12/23/explain-gui-python-imgui-and-rust-tauri.md`.

The text mode is read from top to bottom, so it says everything in place. A window can
keep still and show one step at a time: **what the instruction did stays on screen, and
what explains it is behind a link.** The learner is the text mode's
(`tasks/reference/teaching-mode-learner-model.md`).

## The parts

| Part | Python | Rust |
| -- | -- | -- |
| the engine, with a recorder in its teaching mode | `spimulator_py/explain_views.py`, `record_steps` | `src/explain_views.rs`, `record_steps` |
| the session: load, step, run, look; answers as data | `spimulator_gui/session.py` | `src/session.rs` |
| the window | `spimulator_gui/app.py` | `tauri/src/main.rs` and `tauri/frontend/` |
| the explanation pages and the list of demos | `port/gui/pages.json`, `port/gui/demos.json` | the same files |

- **The engine is not changed by being watched.** The teaching mode already gathers the
  facts of each step in one structure and then prints them. With a recorder set, it
  hands them over and prints nothing.
- **The session is the contract between the two.** It takes the same commands in both
  ports and answers with the same JSON. `port/harness/compare_sessions.py` (the meson
  test `gui-sessions`) runs every example program through both and fails on any
  difference, and on any link to a page that does not exist. So the windows can hold no
  knowledge of the machine, and most of the work is tested without a display.
- **The pages are generated.** `tools/gen_gui_pages.py` (`make generate`) writes them
  from `include/opcodes.tsv`, the Python port's glossary and
  `port/gui/instructions.txt`, which has one sentence for each instruction. It also
  writes `port/gui/pages.html`, the same pages for a browser, and `demos.json`, from the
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

**Back** re-reads an earlier step from a list of the last 1,000. It does not undo the
program, so the memory window says that it shows memory as it is now.

## Decisions

- **The glossary stays in the engines** rather than moving to a data file they are
  generated from. The pages take it from the Python port, and the port suites already
  fail if that port's text differs from the C engine's, so the pages and the text mode
  cannot differ either. A data file would have changed all four engines for the same
  result.
- **An image of its own** (`port/gui/Dockerfile`, `make gui-image`). The simulator's
  image is the test gate and needs neither a web engine nor OpenGL.
- **Only the Wayland socket is mounted**, not the whole of `XDG_RUNTIME_DIR`, which also
  holds the ssh and gpg agents' sockets. The Makefile follows WSL's link for it, and
  leaves Wayland out when there is no socket, so the windows open through X11.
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
- `make gui-check` runs the Tauri crate's and the web page's linters, then opens both
  windows on a virtual display, steps a demo in each, and fails if the picture does not
  change. It does not run in CI: its image takes long to build.
