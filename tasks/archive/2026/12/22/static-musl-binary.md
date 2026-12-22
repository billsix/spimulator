# A static spimulator binary linked against musl

**Completed:** 2026-12-22 (William Emerison Six <billsix@gmail.com>; go-ahead in the
2026-12-22 overnight batch, decisions of 2026-11-14)

**Created:** 2026-11-14 (William Emerison Six <billsix@gmail.com>)

How it works and why: `tasks/reference/static-musl-binary.md`.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-11-14)

- "Link against musl" meant a static `spimulator`; musl for the C examples was dropped.
- Line editing stayed, so libedit and ncurses were built against musl.
- Both were vendored by source, each with a `make update-<dep>` target and a
  `tools/update-<dep>.sh` sourcing the shared `tools/update_dep_common.sh`; the image
  builds them offline.
- The image build gates on the `regression` suite passing against the static binary; the
  sanitizer gate stayed on the glibc build.
- `make static` copies the binary to `output/spimulator-static`, which is gitignored.

## What was done

- `tools/update_dep_common.sh` was copied byte-identical from
  github.com/billsix/runClaudeInContainer `tasks/reference/update_dep_common.sh`;
  `tools/update-ncurses.sh` and `tools/update-libedit.sh` download the upstream release
  tarball over anonymous HTTPS (curl, which never prompts for credentials) and replace
  `deps/<name>` with it. `make update-ncurses NCURSES_REF=…` and
  `make update-libedit LIBEDIT_REF=…` run them.
- Vendored ncurses 6.6 and libedit 20260512-3.1, the versions Fedora 45 packages, each
  in a commit whose subject is the pin. Re-running both scripts at those pins left
  `git status deps` empty.
- `deps/` was kept out of every formatter and sweep: `deps/.clang-format`
  (`DisableFormat: true`), a prune in `entrypoint/format.sh`, `.mdformat-exclude`, the
  skip set in `tools/check_asm_canonical.py`, and `linguist-vendored` in
  `.gitattributes`.
- `entrypoint/06-install-musl.sh` installs `musl-devel`, `musl-gcc`, `musl-libc-static`
  (all 1.2.6-2.fc45, checked with `dnf info`), `ncurses` and `ncurses-base`.
  `entrypoint/build-musl-deps.sh` builds both libraries static with `musl-gcc` into
  `/opt/musl-deps`, from `deps/` bind-mounted into the layer.
- The Dockerfile's "Static musl build" layer builds `spimulator` with `musl-gcc`,
  `-static`, `-Dline_editing=enabled`, fails unless the binary has no `INTERP` header
  and the regression suite passes, and installs it stripped as
  `/usr/local/bin/spimulator-static`. `make static` copies it out.
- musl 1.2.6 has no `<stdbit.h>`: `include/compat/stdbit.h` supplies
  `stdc_leading_zeros` and `stdc_leading_ones`, on the include path only when
  `cc.has_header('stdbit.h')` is false (`meson.build`).
- `CLAUDE.md` (Status, Layout, the `make static` target), `README.md` (container
  section) and `.gitignore` were updated.

## Problems met, and what was chosen

- **musl-clang** (Fedora's clang wrapper) was tried first, to match the image's clang
  build. Its wrapper adds linker flags to every compile, and meson probes arguments with
  `-Werror=unused-command-line-argument`, so every warning probe failed and the core's
  conversion warnings silently dropped out; its `-nostdinc` also hid clang's
  `<stdckdint.h>`. `musl-gcc` was used instead.
- **gcc warns where clang does not**: 16 `-Wshadow` (parameters named after their
  typedef in `src/explain-c.c` and `src/explain-views.c`), 2 `-Wformat-truncation` at
  `-O3`, 2 `-Wsign-conversion` in musl's `FD_SET`. The static build runs with
  `-Dcore_werror=false`; the clang build remains the warning gate. Follow-on task:
  `tasks/core-warnings-under-gcc.md` (proposed).
- **libedit under musl** needed `__STDC_ISO_10646__`, which gcc predefines only for
  glibc; `build-musl-deps.sh` passes `-include stdc-predef.h` (musl's header). It also
  touches libedit's generated automake files in order so make does not rerun automake.
- **ncurses** headers had to go straight into `include/` (`--enable-overwrite`) for
  libedit's configure to find `curses.h` and `termcap.h`.

## Verification

- In the sandbox (musl from Fedora 45, 2026-12-22): the static build linked, `file`
  reported "statically linked", `ldd` "not a dynamic executable"; the regression suite
  passed against it (62 tests; two Python checks timed out once under a load average of
  14 and passed when rerun alone); `-file helloworld.s` printed `Hello World`; over a
  pseudo-terminal with `TERM=xterm-256color`, the up arrow recalled the previous
  command.
- `make image` (all default flags, tagged `spimulator-musl` so the batch's other
  spimulator worktree kept its `spimulator` image) passed: the static layer found
  libedit 3.1 by pkg-config, took `include/compat` (`Has header "stdbit.h" : NO`), and
  its regression run was 62 OK, 0 failed; the glibc suites (433 OK), the software-ALU
  and sanitizer gates passed as before.
- `make static` wrote `output/spimulator-static`: `file` says "statically linked,
  stripped", 833,944 bytes; `ldd` says "not a dynamic executable"; it ran `helloworld.s`
  and `examples/src/intro/print1through10/print1through10.asm` (exit status 0); with
  `/usr/share/terminfo` hidden under an empty tmpfs (no terminfo database on the
  machine), the up arrow still recalled the last command, so the compiled-in fallbacks
  work.
- `make ci-local` (with `MAKEFLAGS=CONTAINER_NAME=spimulator-musl`, images built without
  the layer cache): `PASS checks.yml:format`, `PASS checks.yml:test`. The test job's
  static layer ran the regression suite against the static binary, 62 OK, 0 failed.

## Found and not fixed

- The README's Linux build with gcc (`dnf install meson ninja-build gcc libedit-devel`,
  `meson setup builddir`) fails: the core is built `-Werror`, and gcc reports the 16
  `-Wshadow` warnings above with glibc too. `tasks/core-warnings-under-gcc.md`.
- `ruff format --check tools/check_asm_canonical.py` (sandbox ruff 0.17.6) wants one
  line rewrapped that predates this task; `entrypoint/format.sh` does not run ruff on
  `tools/`.
- Formatting was run by name on the changed files (mdformat from the batch's pinned
  venv, clang-format on `include/compat/stdbit.h`, shellcheck on the three scripts),
  because the worktree's container cannot run git.
