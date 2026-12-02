# Put the engine ports on the PATH, compiled

**Created:** 2026-12-02 (William Emerison Six <billsix@gmail.com>). **Done:**
2026-12-02.

## Outcome

The examples' headers told the reader to run `spimulator-python`, `spimulator-rust` and
`spimulator-haskell`, but none was on the container's `PATH`; the launchers existed only
under `port/` in the source tree (request, William Emerison Six <billsix@gmail.com>,
2026-12-02).

`port/install.sh` now runs in the image build, right after the layer that compiles the
Rust and Haskell ports. It copies the ports into `/usr/local/libexec/spimulator/`, laid
out as in the repo (`port/<language>/` plus `src/exceptions.s`), and links each
`spimulator-<language>` from `/usr/local/bin`, beside the C `spimulator`. It then runs
`helloworld.s` with each command and fails the build unless stdout and exit status match
the C engine's.

- **Why copies, not links into the source tree:** `make shell` mounts the host checkout
  over `/spimulator`, which hides the image's compiled binaries (`target/`, `build/` are
  gitignored), so a link into the tree would have pointed at nothing, or at an
  uncompiled tree.
- **Why the repo-shaped layout:** the first attempt copied the binaries straight to
  `/usr/local/bin`, and the new check failed the build: the Python port reads the trap
  handler from three directories above its package (`spim_utils.EXCEPTIONS_FILE`), and
  the Haskell port walks up from its resolved executable looking for `src/exceptions.s`
  (`Main.defaultHandler`). Mirroring the repo layout under `libexec` satisfies both
  without changing any port. The Rust port embeds the file.
- The installed commands are the image's build, like the installed C engine. After
  editing a port in `make shell`, its in-tree launcher rebuilds it; the tests keep
  calling the in-tree launchers. `port/README.md` and `CLAUDE.md` say so.

Verified 2026-12-02: `make image` passed (every meson suite, sanitizer gate, the new
install check); in the image, from `/tmp`, all four engines printed `hello world` with
exit 0 for `examples/src/intro/helloworld/helloworld.asm`.
