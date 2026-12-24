## spimulator

spimulator is a text-based MIPS32 simulator — a fork of SPIM (James Larus) by William
Emerison Six, used as a teaching tool. Builds on Linux and macOS.

On top of upstream SPIM, this fork adds:

- a **Meson/Ninja** build (replacing the legacy Make/xmkmf/Qt build);
- a **teaching mode** that explains each instruction as it runs (disassembly, register
  before/after, bit-layout diagrams, field decoding);
- an **examples curriculum** of paired C + MIPS-assembly demos (`examples/`);
- a MIPS port of the *Programming from the Ground Up* book (`pgu/`);
- a **tree-sitter** grammar for editor integration (`tree-sitter/`), with clang-tidy /
  clang-format configured;
- a **graphical teaching mode**, in three versions: step a program in a window, and
  click what you want explained ("The graphical teaching mode", below);
- the engine **ported to Python, GHC Haskell and Rust** (`port/`), each tested to behave
  the same as the C engine: `spimulator-python`, `spimulator-haskell` and
  `spimulator-rust` take the same flags (`port/README.md`).

### Building from source

spimulator is built with [Meson](https://mesonbuild.com/) and
[Ninja](https://ninja-build.org/).

#### Linux

- Install the toolchain. On Fedora:
  - `dnf install meson ninja-build gcc libedit-devel`
- On Debian-based systems:
  - `apt install meson ninja-build gcc libedit-dev`
- Configure and build:
  - `meson setup builddir`
  - `meson compile -C builddir`
- Optionally install system-wide:
  - `meson install -C builddir`
- Run programs:
  - batch:
    - `./builddir/spimulator -f helloworld.s`
  - interactively:
    - `./builddir/spimulator`
      - `load "helloworld.s"`
      - `disasm` — print a listing of the loaded program
      - `step`
      - `step`
      - `run`
- Every option, prompt command and syscall:
  - `man ./Documentation/spimulator.1`

#### macOS

- `brew install meson ninja gcc libedit`
- `meson setup builddir && meson compile -C builddir`

#### Container (any host)

- `podman build -t spimulator .` (or `docker build`).
- In `make shell`, gdb and lldb step from spimulator into the C library, libedit and
  ncurses, and show their source: `gdb --args builddir/spimulator -f helloworld.s`, then
  `break fopen`, `run`, `step` (after `meson compile -C builddir`).
- The included `Dockerfile` builds spim on Fedora 45, runs the regression, examples and
  port test suites, and fails the build on any test failure.
- The `Makefile` wraps this: `make shell` for a dev container, and `make docs` / `html`
  / `pdf` / `epub` to build the **pgu** book (needs the image built with `BUILD_DOCS=1`,
  which `make image` passes unless `MINIMAL_IMAGE=1`).
- [HOST] `make format`: format the C engine and the three ports.
- [HOST] `make static`: after `make image`, copy a statically linked (musl) `spimulator`
  with line editing to `output/spimulator-static`; it runs on any x86-64 Linux.
- CI (`.github/workflows/checks.yml`) runs `make check-format MINIMAL_IMAGE=1` and
  `make image MINIMAL_IMAGE=1` on every push; run either locally to reproduce it.

#### Changing the opcode table

The table of every instruction, pseudo-instruction, directive and REPL command is
`include/opcodes.tsv`, and the operand shapes are in `include/opcode-types.tsv`.
`tools/gen_opcodes.py` generates from them every table built on them: the C engine's,
each port's, and the tree-sitter grammar's keyword lists. The generated files are
committed; never edit one by hand.

- [HOST] Have an image (`make image`) from before the edit: `make generate` runs on it.
- [HOST] Edit `include/opcodes.tsv`. Keep the rows in alphabetical order.
- [HOST] `make generate`: regenerate every table, in the existing image.
- [HOST] Commit the data file together with the files `make generate` rewrote.
- [HOST] `make image`: build and test. The build fails, with a diff, if a committed
  generated file is out of date.

> Between the edit and `make generate`, `make image`, `make shell` and `make format`
> fail: the image build checks the tables. Without an image, run
> `python3 tools/gen_opcodes.py` on the host instead; it needs `clang-format` (the
> image's major version, or the C output's layout differs).

> A new instruction also needs its execution in the C engine and in each port; the port
> test suites fail until each port has it.

### The graphical teaching mode

Three programs do the same thing: one in C (Dear ImGui), one in Python (Dear ImGui) and
one in Rust (Tauri).

```
[HOST] make gui-image      # once; downloads a web engine, so it takes a while
[HOST] make gui-c          # open the C one
[HOST] make gui-python     # open the Python one
[HOST] make gui-rust       # open the Rust one; the first run compiles it
```

- Each opens on a small demo. **File > Demos** has the others, and **Settings** and
  **View** have the options.
- **Step** (F10) runs one instruction; **Statement** (F11) runs to the next line of C;
  **Run** (F5) runs on; **Back** (F9) looks at earlier steps; **Restart** is F2.
- **Click a register** to see it in the Registers window, or **an address**, a C
  variable or `-8($fp)` to see it in the middle of the Memory window. Rest the pointer
  on one to see its value.
- **Click an instruction**, or a register's name in the Registers window, to have it
  explained. Ctrl-click opens the explanation in another window.
- Click a line number for a breakpoint, or right-click it to run to that line.
- When the program reads input, type it in the line under **Output**.

To open your own program, name it from the top of this repository, with its arguments
after `--`:

```
[HOST] make gui-c PROGRAM='examples/src/arguments/echo/echo.asm -- one two'
```

**In the C one you can also write a program**: **File > New C program**, or a demo from
**File > C demos**, opens it in the Source window. **Compile and load** compiles it with
`spimcc` (the part of C it accepts: `tasks/reference/spimc-subset.md`), and the line of
C that each instruction came from is marked as you step. **New assembly program** does
the same for assembly. Your programs are kept in `output/programs/`, or, in a browser,
in that browser's own storage, from which **Download** saves a copy.

**In a browser**, with nothing installed there (the C one, as WebAssembly):

```
[HOST] make gui-web-image  # once; downloads the Emscripten SDK, about 2 GB
[HOST] make gui-serve      # then open http://localhost:8000; Ctrl-C stops it
```

The explanations also open in a browser by themselves: `port/gui/pages.html`.

> If no window opens under Wayland, use X11: `make gui-c WAYLAND_DISPLAY=`.

How they are built, and why: `tasks/reference/explain-gui-design.md`.

### Copyright

spimulator is Copyright (c) 2021, by William Emerison Six, starting from git commit
e2d4f30 All rights reserved.

spimulator is distributed under a BSD license. See LICENSE

### Original work

SPIM is Copyright (c) 1990-2020, by James R. Larus. All rights reserved.

This project is derived from spim, https://sourceforge.net/projects/spimsimulator/.
