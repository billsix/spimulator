# The graphical teaching mode on the C engine, with Dear ImGui

**Status:** proposed — needs go-ahead

**Priority:** 5

**Difficulty:** 7

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

**Next:** `tasks/explain-gui-webassembly.md` and `tasks/explain-gui-compile-spimc.md`

## BLUF

The graphical teaching mode exists on the Python port (Dear ImGui) and the Rust port
(Tauri), but not on the C engine. Add it there: a program in C over the C engine, which
draws with Dear ImGui through a small C wrapper of our own. Done means `make gui-c`
opens a window that does what `make gui-python` does, and its session gives the same
answers as the other two.

## Context

- **The request (William Emerison Six <billsix@gmail.com>, 2026-12-23):** "Regarding the
  explaining GUIs, make an IMGUI version for the C source. I want a custom c wrapper for
  calling the c++ imgui code, and only for the subset we need, overtime."
- **Read first:**
  - `tasks/reference/explain-gui-design.md`: the design of the two that exist, and why.
  - `port/python/spimulator_gui/app.py` (about 960 lines): the window to match.
  - `port/python/spimulator_gui/session.py` (about 1,020 lines) and
    `port/rust/src/session.rs`: the layer under the window. It takes commands, answers
    in JSON and draws nothing.
  - `port/harness/compare_sessions.py`: compares the two sessions on every example (the
    meson test `gui-sessions`).
- **Two earlier projects to learn from:**
  - github.com/billsix/towersofhanoi `cpp/`: one Dear ImGui program that builds as a
    native window and as WebAssembly. Its `tasks/reference/imgui-cpp-native-and-wasm.md`
    is the guide, and `cpp/CMakeLists.txt` the working flags.
  - github.com/billsix/Craft `src/gui.h`, `src/gui.cpp` and `src/gui-gl.cpp`: a C
    program that calls Dear ImGui through a header C can include. There the panels
    themselves are written in C++ behind five calls (`gui_init`, `gui_create_frame`,
    ...). Here the panels are C, so the wrapper also has the widgets.
- **What the C engine lacks.** The Python and Rust ports have a recorder
  (`record_steps`): with it set, the teaching mode hands over the facts of each step and
  prints nothing. `src/explain-views.c` has none and only prints.
- **What stands in the way in the C engine:**
  - `src/spim.c` holds `main`, the REPL and the definitions of the shared globals
    (`message_out`, `bare_machine` and the rest). `source_files` in `meson.build` is the
    engine without that file, so a second program needs those definitions from
    somewhere.
  - `run_error` returns to the REPL with `longjmp`, and `fatal_error` ends the process.
    A session has to catch both, as the other two do.
- **Dear ImGui is C++ and Fedora 45 does not package it** (`dnf repoquery imgui-devel`
  finds nothing, 2026-12-23). `SDL2-devel` is, as a layer over SDL3.

## Decisions

1. **The wrapper is ours and starts small** (the request): one header that C can
   include, and one `.cpp` that calls Dear ImGui. A function is added when the program
   first needs it. It is not `cimgui`, which wraps everything.
2. **The program is C, and only the wrapper is C++.** The engine is C, and so is this
   program.
3. **Dear ImGui is vendored in `deps/`** at a pinned release, with a `make update-imgui`
   target, as ncurses and libedit are. It is third-party: never formatted or linted.
4. **SDL2 and OpenGL 3 open the window**, because hanoi's `cpp/` already runs that pair
   both natively and in a browser from one source. (The Python program uses GLFW; that
   pair is not proven in a browser in any of these projects.)
5. **The engine's printed output does not change**, so the ports have nothing to follow.

## Plan

1. Add the recorder to `src/explain-views.c`. The existing goldens prove the printed
   narration unchanged.
2. Move the shared globals out of `src/spim.c`, so that a program without the REPL can
   link the engine.
3. Write the session in C, with the same commands and JSON as the other two, and a small
   program that reads commands on stdin, as `spimulator-session` does in Rust. Extend
   `compare_sessions.py` to compare all three. None of this needs a display, so it goes
   in the main image's gate.
4. Vendor Dear ImGui, and write the wrapper and the window, one panel at a time in the
   order of `explain-gui-design.md`, "What is in the window". Use the same generated
   pages (`port/gui/pages.json`).
5. Add `gcc-c++` and `SDL2-devel` to the `spimulator-gui` image, add `make gui-c` on it,
   and open the window in `port/gui/check.sh` beside the other two.
6. Keep the window's code free of blocking calls and child processes, and have it draw
   one frame per call. The browser version then needs no second design.
7. Update `explain-gui-design.md`, `README.md` and `CLAUDE.md`.

## Verification

- `make image`: the goldens are unchanged, and the three sessions agree on every example
  program.
- `make gui-check`: the new window opens on the virtual display, and stepping changes
  the picture.
- The maintainer opens `make gui-c` on a real display.

## Open questions

1. Should the C session answer in the same JSON as the Python and Rust ones and join
   their comparison test? It costs a JSON writer in C, which the window itself does not
   need. Recommended: yes; it tests nearly everything without a display.
