# The graphical teaching mode on the C engine, with Dear ImGui

**Status:** done 2026-12-24 (go-ahead: William Emerison Six <billsix@gmail.com>,
2026-12-23)

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

`make gui-c` opens the graphical teaching mode on the C engine. It does what the Python
and Rust windows do, and its session gives the same answers. How it is built and why:
`tasks/reference/explain-gui-design.md`.

The request: "Regarding the explaining GUIs, make an IMGUI version for the C source. I
want a custom c wrapper for calling the c++ imgui code, and only for the subset we need,
overtime."

## What was done

- **The engine.** `src/explain-views.c` gained the recorder that the ports have. The
  shared globals moved from `src/spim.c` to `src/spim-utils.c`, and the `-listing` line
  to `src/assembler-event.c`, so that a second program can link the engine without the
  prompt. `include/spim.h` lists the functions a program over the engine must supply.
  The printed output did not change.
- **The session**, `gui/session.c`, with `spimulator-c-session` for the tests. The
  comparison (`port/harness/compare_sessions.py`) now takes any number of sessions. It
  found one difference in the two older ones: a file opened by the program under study
  got descriptor 9 there and 3 on the command line. Both were corrected.
- **Dear ImGui 1.92.5** in `deps/imgui`, only the files that are compiled
  (`tools/update-imgui.sh`).
- **The wrapper**, `gui/imgui-wrapper.h` and `.cpp`, and **the window**, `gui/window.c`.
- **The pages as C data**, `gui/pages.c`, from `tools/gen_gui_pages.py`.

## Checks

- The three sessions gave the same answers in all 105 cases.
- `make gui-check` opened each window on a virtual display and stepped a demo.
- Not checked here: the window on a real display.
