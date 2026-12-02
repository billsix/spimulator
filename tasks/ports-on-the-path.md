# Put the engine ports on the PATH, compiled

**Status:** ready — no open questions
**Priority:** 3
**Difficulty:** 2
**Created:** 2026-12-02 (William Emerison Six <billsix@gmail.com>)

## BLUF

The examples and docs tell the reader to run `spimulator-python`, `spimulator-rust` and
`spimulator-haskell`, but in the container none of them is on the `PATH`: the launchers live in
`port/python/`, `port/rust/` and `port/haskell/` under the source tree only. Done means a fresh
`make shell` can run all three by name, with the Rust and Haskell ones already compiled by the image
build (no compile on first use), and a check in the image build fails if any of the three is
missing from the `PATH`.

## Context

- Request (William Emerison Six <billsix@gmail.com>, 2026-12-02): "Make the ports compiled and on
  the path. For example, if you look at the example programs, they talk about running
  spimulator-python, spimulator-rust, spimulator-haskell, but none of those exist on the path."
- `port/README.md` lists the three ports and their commands. The image already compiles the Rust and
  Haskell binaries in a Dockerfile layer (`port/haskell/build.sh`, cargo offline), and
  `port/check-binaries-fresh.sh` fails the build if they are missing or stale.
- The C examples' header comments name the port commands (e.g. `git grep -l spimulator-python --
  examples/src`).
- The C engine is installed system-wide by meson; the ports are not installed anywhere.

## Plan

1. Find where the C `spimulator` is installed in the image (meson install prefix) and how the
   source tree is laid out in the image (`SPIM_SRC_DIR`).
2. Install each port launcher onto the `PATH` in the image (a symlink into `/usr/local/bin`, or a
   meson `install_symlink`), keeping the launcher's own lookup of its compiled binary working.
3. Add a build-time check (`command -v` for all three) next to `check-binaries-fresh.sh`.
4. Update `port/README.md` and `README.md` if they say otherwise.
5. Gate: `make image` and `make test`.
