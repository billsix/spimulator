# The static musl binary

**Reference document.** How the image builds `spimulator-static`, one statically linked
x86-64 executable with line editing that runs on any Linux without shared libraries, and
why it is built that way. Written 2026-12-22 (William Emerison Six <billsix@gmail.com>,
decisions of 2026-11-14) from `tasks/archive/2026/12/22/static-musl-binary.md`.

## What gets built, and where

- **musl 1.2.6** from Fedora 45 (`musl-devel`, `musl-gcc`, `musl-libc-static`;
  `entrypoint/06-install-musl.sh`). Fedora's static archives of libedit and ncurses are
  built against glibc and cannot link with musl, so both are built from source.
- **ncurses and libedit, vendored by source** under `deps/ncurses` and `deps/libedit`,
  the unpacked upstream release tarballs (ftp.gnu.org/gnu/ncurses; thrysoee.dk/editline,
  the portable NetBSD libedit). The pins match Fedora 45's packages: ncurses 6.6,
  libedit 20260512-3.1. The pin is the subject of the commit that vendored it
  (`git log --oneline -- deps/`).
- **`entrypoint/build-musl-deps.sh <deps> <prefix>`** builds both with `musl-gcc` into
  `/opt/musl-deps` (`MUSL_DEPS_PREFIX`) in the image, offline: the Dockerfile
  bind-mounts `deps/`, so the sources do not stay in the image. It copies each tree to a
  scratch directory first, so the vendored tree is never written to.
- **The static build** (Dockerfile, "Static musl build"): `meson setup` with
  `CC=musl-gcc`, `PKG_CONFIG_PATH=/opt/musl-deps/lib/pkgconfig`, `-Dprefer_static=true`,
  `-Dc_link_args=-static`, `-Dline_editing=enabled`, `--buildtype=release`. The image
  build fails unless the result has no `INTERP` program header (no dynamic loader) and
  the `regression` suite passes against it. It is installed stripped as
  `/usr/local/bin/spimulator-static`, about 830 KB.
- **`make static`** copies it to `output/spimulator-static` on the host (gitignored). It
  runs on the existing image, like `make shell-exec`.

## Decisions, with the reason

- **Static binary only.** Of the readings of "link against musl" (William Emerison Six
  <billsix@gmail.com>, 2026-11-14), the static `spimulator` was kept; musl for the C
  examples was dropped. A future GUI could not be static (OpenGL drivers load
  dynamically), so this covers the command-line binary.
- **Line editing kept**, so libedit and ncurses are built against musl rather than
  shipping with `-Dline_editing=disabled`.
- **Sanitizers stay on the glibc build.** The ASan and UBSan runtimes target glibc; the
  static build is an extra build, not a replacement.
- **musl-gcc, not musl-clang.** Fedora's `musl-clang` wrapper adds linker flags to every
  compile, and meson's `has_argument` probes run with
  `-Werror=unused-command-line-argument`, so every warning probe failed and the core's
  `-Wconversion`/`-Wsign-conversion`/`-Wswitch-enum` were silently dropped. It also
  passes `-nostdinc`, which hides clang's own `<stdckdint.h>`. gcc's headers stay on the
  path under `musl-gcc`.
- **`-Dcore_werror=false` in the static build.** The clang build is the warning gate.
  gcc reports what clang does not: `-Wshadow` on a parameter named after its own typedef
  (`const statement* statement` in `src/explain-c.c`, `src/explain-views.c`; also seen
  in a glibc gcc build), `-Wformat-truncation` in `src/explain-views.c`, and
  `-Wsign-conversion` inside musl's `FD_SET` macro (`src/spim.c`, musl only). Follow-on:
  `tasks/core-warnings-under-gcc.md`.

## musl gaps the build works around

- **No `<stdbit.h>` in musl 1.2.6.** `src/run.c` uses C23's `stdc_leading_zeros` and
  `stdc_leading_ones` (the `clz` and `clo` instructions). `include/compat/stdbit.h`
  defines those two (type-generic over `unsigned int`, `unsigned long`,
  `unsigned long long`), and `meson.build` adds `include/compat` to the include path
  only when `cc.has_header('stdbit.h')` is false, so the glibc builds use glibc's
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

1. `[HOST] make update-ncurses NCURSES_REF=<version>` (or
   `make update-libedit LIBEDIT_REF=<date>-3.1`). Pick the version Fedora's package has
   (`dnf info ncurses libedit`). The scripts are `tools/update-ncurses.sh` and
   `tools/update-libedit.sh`, sourcing `tools/update_dep_common.sh`, a byte-identical
   copy of github.com/billsix/runClaudeInContainer
   `tasks/reference/update_dep_common.sh` (the pattern:
   `tasks/reference/vendoring-third-party-source-deps.md` there).
2. Commit the tree alone, subject `<dep> <version>`.
3. `make image`: the static build and its regression run are the test.

Re-vendoring the current pin leaves `git status deps` empty (checked 2026-12-22).

## Third-party code

`deps/` is never formatted or swept: `deps/.clang-format` disables clang-format,
`entrypoint/format.sh` prunes it, `.mdformat-exclude` skips it,
`tools/check_asm_canonical.py` skips it, and `.gitattributes` marks it
`linguist-vendored`. A repository-wide sweep (a regular-expression or lint fan-out)
leaves it out.
