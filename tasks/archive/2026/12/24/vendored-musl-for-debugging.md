# musl vendored, and spimulator linked with it, so a debugger can enter libc

**Status:** done 2026-12-24 (go-ahead: William Emerison Six <billsix@gmail.com>,
2026-12-24)

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

In the container, every build of `spimulator` but the sanitizers' is linked statically
with a musl, a libedit and an ncurses built from `deps/` with debug information. gdb and
lldb step from `src/` into any of them and show the C. How it works and why it is built
this way: `tasks/reference/static-musl-binary.md`.

## Request (William Emerison Six <billsix@gmail.com>, 2026-12-23 and 2026-12-24)

"make a make target to vendor musl, and have that project be used for compilation of
spimulator itself … mainly so that I can run a debugger and hit any part of it, just
like in apue." Then: "every build of spimulator itself should use the vendored one, all
other programs should use system glibc or whatever, many of them don't. use your
discretion." The version is 1.2.6.

## What was done

- `tools/update-musl.sh` and `make update-musl MUSL_REF=<version>`; `deps/musl` is the
  1.2.6 release tarball, whose SHA-512 is the one Fedora records. musl.libc.org refused
  or timed out on most connections that night, so the script retries.
- `entrypoint/build-musl-deps.sh` builds musl first, then ncurses and libedit with it,
  all `-g -O0`, with their sources named by the path they have in `make shell`. Fedora's
  musl packages are gone from the image.
- The meson option `musl_prefix` applies to the `spimulator` target alone. The release
  build that `make static` copies out uses it too, so gcc no longer compiles the core
  anywhere in the image, and that build has `-Werror` again.
- `entrypoint/shell.sh` sets the option on a `builddir` that lacks it. meson refuses a
  new option in one step, so it reconfigures twice.
- The meson suite `libc` (`tests/check-libc-debugging.sh`) breaks in musl's `fopen` with
  each debugger, and lists a function of libedit and one of ncurses.
- **Cost:** a release build runs about 8% slower than one on glibc.

**Found on the way:** the C and Rust graphical sessions showed part of the assembler's
listing after a load that an error cut short, and Python's showed none; all three now
show none.

**Checked:** `make ci-local`, both jobs: 446 tests on the main build, the regression
suite on the software-ALU, release, UBSan and ASan builds.
