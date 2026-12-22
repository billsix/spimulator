# The simulator core warns under gcc

**Status:** proposed — needs go-ahead

**Priority:** 4

**Difficulty:** 2

**Created:** 2026-12-22 (William Emerison Six <billsix@gmail.com>)

**Source:** the static musl build (`tasks/archive/2026/12/22/static-musl-binary.md`).

## BLUF

The core builds `-Werror` clean under clang (the image's compiler) but not under gcc:
the README's Linux build (`dnf install … gcc`, `meson setup builddir`) stops at 16
`-Wshadow` errors, and the static musl build (`musl-gcc`) runs with
`-Dcore_werror=false`. Done means the core compiles without warnings under gcc as well,
with glibc and with musl, and the Dockerfile's static build drops `-Dcore_werror=false`.

## Context

- gcc 16.2 under `musl-gcc`, `-Dwarning_level=3`, the project's flags, 20 warnings
  (2026-12-22):
  - 16 `-Wshadow`: a parameter named after its own typedef
    (`const statement* statement`, `const operand* operand`) in `src/explain-c.c` (10)
    and `src/explain-views.c` (6). clang does not warn on this; gcc does, with glibc too
    (a plain `CC=gcc meson setup` debug build fails on exactly these 16, checked
    2026-12-22).
  - 2 `-Wformat-truncation=`: `src/explain-views.c` near line 1600, a `%s` into a fixed
    buffer (the release build's `-O3` only).
  - 2 `-Wsign-conversion` inside musl's `FD_SET` macro, `src/spim.c` (the `select` poll
    in the mapped-I/O path). musl only; glibc's macro is clean.
- The comment above `core_c_args` in `meson.build` says the core is clean under gcc's
  `-Wconversion`/`-Wsign-conversion`, which holds for glibc; it says nothing of
  `-Wshadow`.
- How the static build is set up: `tasks/reference/static-musl-binary.md`.

## Plan

1. Rename the shadowing parameters (the type keeps its name).
2. Size or bound the `snprintf` targets gcc flags, or show the truncation cannot happen
   and say so at the site.
3. For `FD_SET`, cast inside a small helper or replace the `select` poll with `poll`,
   whichever reads better; check the ports (`port/`) need no change (no behaviour
   changes).
4. Build with `CC=gcc` (glibc) and in the image's static build without
   `-Dcore_werror=false`; then remove that flag and its comment from the Dockerfile and
   the reference doc.

## Open questions

None.
