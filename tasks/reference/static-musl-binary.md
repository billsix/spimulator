# spimulator's C library: the vendored musl

**Reference document.** How the image links `spimulator` with a musl, a libedit and an
ncurses built here from vendored source, so that a debugger can step into any of them,
and how the same build gives one file that runs on any x86-64 Linux. Records:
`tasks/archive/2026/12/22/static-musl-binary.md` and
`tasks/archive/2026/12/24/vendored-musl-for-debugging.md`.

## What gets built, and where

- **musl, ncurses and libedit, vendored by source** under `deps/`, the unpacked upstream
  release tarballs (musl.libc.org; ftp.gnu.org/gnu/ncurses; thrysoee.dk/editline, the
  portable NetBSD libedit). The pins match Fedora 45's packages: musl 1.2.6, ncurses
  6.6, libedit 20260512-3.1. The pin is the subject of the commit that vendored it
  (`git log --oneline -- deps/`).
- **`entrypoint/build-musl-deps.sh <deps> <prefix>`** builds the three as static
  libraries with `-g -O0` into `/opt/musl-deps` (`MUSL_DEPS_PREFIX`) in the image,
  offline: the Dockerfile bind-mounts `deps/`, so the sources do not stay in the image.
  It copies each tree to a scratch directory first, so the vendored tree is never
  written to.
- **`-Dmusl_prefix=/opt/musl-deps`** (`meson.build`) compiles and links the `spimulator`
  target with `clang --target=x86_64-linux-musl --sysroot=/opt/musl-deps`, and
  `-static`. Everything else in the same build directory uses the system's glibc. The
  option is on in the image's main build, the software-ALU build, the release build and
  the `builddir` that `make shell` configures. Without it, as in a build on a host,
  `spimulator` uses the system's C library and libedit.
- **`spimulator-static`** is the same program built with `--buildtype=release` and
  stripped. The image build fails unless it has no `INTERP` program header (no dynamic
  loader) and the `regression` suite passes against it. **`make static`** copies it to
  `output/spimulator-static` on the host (gitignored), from the existing image.

## Stepping into the library

In `make shell`: `meson compile -C builddir`, then
`gdb --args builddir/spimulator -f helloworld.s`, `break fopen`, `run`, `step`. The
debug information names the sources as `/spimulator/deps/...` (`-ffile-prefix-map` in
`build-musl-deps.sh`), which is where `make shell` has them. The meson suite `libc`
(`tests/check-libc-debugging.sh`, with gdb and with lldb) fails if the debugger cannot
go from `src/` into musl and show its source, or show a function of libedit or ncurses.

## Decisions, with the reason

- **Only `spimulator` is linked with it.** "every build of spimulator itself should use
  the vendored one, all other programs should use system glibc or whatever" (William
  Emerison Six <billsix@gmail.com>, 2026-12-24). The graphical teaching mode could not
  be static: OpenGL drivers load dynamically.
- **Sanitizers stay on glibc.** The ASan and UBSan runtimes target it.
- **`--sysroot`, not a compiler wrapper.** musl's `musl-clang` wrapper adds linker flags
  to every compile, and meson's `has_argument` probes run with
  `-Werror=unused-command-line-argument`, so every warning probe fails and the core's
  `-Wconversion`/`-Wsign-conversion`/`-Wswitch-enum` are dropped without a message. It
  also passes `-nostdinc`, which hides clang's own `<stdckdint.h>`. Two clang flags have
  neither problem, and can be given to one target. musl's `musl-gcc` wrapper builds
  ncurses and libedit, whose `configure` scripts want a compiler that needs no flags.
- **The libraries are `-O0` in the release build too**, which is one build of them
  instead of two. It costs little: `spimcc.asm` compiling `od.c` takes 2.0 to 2.1 s,
  against 1.8 to 2.0 s for the same release build on glibc (2026-12-24).
- **Line editing kept**, so libedit and ncurses are built against musl as well.

## musl gaps the build works around

- **No `<stdbit.h>` in musl 1.2.6.** `src/run.c` uses C23's `stdc_leading_zeros` and
  `stdc_leading_ones` (the `clz` and `clo` instructions). `include/compat/stdbit.h`
  defines those two (type-generic over `unsigned int`, `unsigned long`,
  `unsigned long long`), and `meson.build` adds `include/compat` to a target's include
  path only when its C library has no `stdbit.h`, so the glibc builds use glibc's
  header.
- **`__STDC_ISO_10646__` is not predefined under musl-gcc.** libedit's `chartype.h`
  refuses to build without it. musl's `stdc-predef.h` defines it, but gcc includes that
  file on its own only for glibc, so `build-musl-deps.sh` passes
  `-include stdc-predef.h`.
- **libedit's automake timestamps.** A git checkout or a `COPY` leaves the generated
  `aclocal.m4`, `configure` and `Makefile.in` with times in no particular order, and
  make would then try to rerun automake. `build-musl-deps.sh` touches them in generation
  order before `configure`.

## ncurses configuration

Narrow-character (`--disable-widec`; libedit uses only the termcap interface), static
only, no programs, tests, C++, Ada or manual pages, headers straight into `include/`
(`--enable-overwrite`, where libedit's configure looks for `curses.h` and `termcap.h`),
and no terminfo database installed. At run time it reads the target's terminfo from
`/etc/terminfo:/lib/terminfo:/usr/share/terminfo:/usr/lib/terminfo`, and has compiled-in
fallbacks for `linux`, `vt100`, `vt220`, `xterm`, `xterm-256color`, `screen`,
`screen-256color`, `tmux` and `tmux-256color` (taken from the build image's
`ncurses-base` entries) for a machine with no terminfo database.

## Bumping a dependency

1. `[HOST] make update-musl MUSL_REF=<version>`,
   `make update-ncurses NCURSES_REF=<version>` or
   `make update-libedit LIBEDIT_REF=<date>-3.1`. Pick the version Fedora's package has
   (`dnf info musl-devel ncurses libedit`). The scripts are `tools/update-<name>.sh`,
   sourcing `tools/update_dep_common.sh`, a byte-identical copy of
   github.com/billsix/runClaudeInContainer `tasks/reference/update_dep_common.sh` (the
   pattern: `tasks/reference/vendoring-third-party-source-deps.md` there).
2. Commit the tree alone, subject `<dep> <version>`.
3. For musl, compare the tarball's SHA-512 with the one Fedora records
   (`https://src.fedoraproject.org/rpms/musl/raw/rawhide/f/sources`), and read
   `deps/musl/WHATSNEW`.
4. `make image` is the test.

Re-vendoring the current pin leaves `git status deps` empty (checked 2026-12-22).

## Third-party code

`deps/` is never formatted or swept: `deps/.clang-format` disables clang-format,
`entrypoint/format.sh` prunes it, `.mdformat-exclude` skips it,
`tools/check_asm_canonical.py` skips it, and `.gitattributes` marks it
`linguist-vendored`. A repository-wide sweep (a regular-expression or lint fan-out)
leaves it out.
