# Vendor musl, and link spimulator against it, so a debugger can enter libc

**Status:** proposed — needs go-ahead

**Priority:** 4

**Difficulty:** 5

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

## BLUF

Commit musl's source under `deps/musl` with a `make update-musl MUSL_REF=…` target,
build it with debug information in the image, and link `spimulator` against it. Done
means: in `make shell`, gdb or lldb on `spimulator` steps from `src/` into a libc
function and shows its C source, and the tests pass on that build.

## Context

- **The request (William Emerison Six <billsix@gmail.com>, 2026-12-23):** "make a make
  target to vendor musl, and have that project be used for compilation of spimulator
  itself, it already links against a system provided musl, but like apue, I want
  spimulator itself to link against it, mainly so that I can run a debugger and hit any
  part of it, just like in apue."
- **Today:**
  - The installed `spimulator` is built with clang against Fedora's glibc.
  - `spimulator-static` is a second build, by `musl-gcc` against Fedora's musl 1.2.6
    packages (`entrypoint/06-install-musl.sh`), with ncurses and libedit from `deps/`.
    It is a stripped release build, so a debugger has nothing to show.
    `tasks/reference/static-musl-binary.md` has the reasons for each choice.
- **How apue does it** (github.com/billsix/apue `Dockerfile`): `musl/` is configured
  with `CC=clang CFLAGS='-g -O0'` into a prefix in the image, and everything is compiled
  with the `musl-clang` wrapper that musl installs there.
- **The vendoring pattern:** `tools/update-libedit.sh` and
  `tools/update_dep_common.sh` here; the same script is wanted in apue
  (github.com/billsix/apue `tasks/update-musl-target.md`).

## What to watch for

- **The source must be where the debug information says.** The Dockerfile bind-mounts
  `deps/` at `/tmp/musl-deps-src` while building, and a debugger would look there. Build
  from a path that exists in `make shell` too (`/spimulator/deps/musl`), or map it with
  `-ffile-prefix-map`. ncurses and libedit need the same, and `-g`, for "any part of
  it".
- **`musl-clang` cost the warnings once.** `tasks/reference/static-musl-binary.md`: with
  Fedora's wrapper, meson's warning probes failed and `-Wconversion` and others were
  dropped without a message, and the wrapper hid clang's `<stdckdint.h>`. `musl-gcc`
  has neither problem; musl's own build installs either wrapper.
- **musl has no `<stdbit.h>`;** `include/compat/` covers it.
- **The sanitizer gate stays on glibc:** its runtimes do not work with musl.
- `deps/musl` is third-party: never formatted or swept, as for the rest of `deps/`.

## Plan

1. `tools/update-musl.sh` and `make update-musl MUSL_REF=…`: the release tarball into
   `deps/musl`. Check that a second run changes nothing. Commit the tree by itself, as
   `musl <version>`.
2. Build it in the image with `-g -O0`, before ncurses and libedit, and build those two
   with it, with `-g`.
3. Build `spimulator` against it, as question 1 settles, and run the regression suite on
   that build.
4. Drop Fedora's musl packages from `entrypoint/06-install-musl.sh`.
5. Add a test like `examples/tests/check-debugging.sh`: in batch mode, break in a libc
   function called from `src/`, and fail unless the debugger shows a source line in
   `deps/musl`.
6. Update `tasks/reference/static-musl-binary.md`, `CLAUDE.md` and `README.md`.

## Open questions

1. Which builds should use the vendored musl? (a) every `spimulator` in the image, the
   everyday one on the `PATH` included, with glibc left only for the sanitizer gate; or
   (b) a new debug build beside the present ones, `spimulator-static` moving to the
   vendored musl too, and the everyday one staying on glibc. Recommended: (a), since it
   is what apue does and what the request says.
2. Should the version be 1.2.6, the one Fedora 45 packages and the static build uses
   now? Recommended: yes.
