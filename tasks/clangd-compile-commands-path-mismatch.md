# clangd go-to-definition fails in the container's Emacs

**Status:** ready — questions answered 2026-12-03

**Priority:** 3

**Difficulty:** 4

**Created:** 2026-12-03 (William Emerison Six <billsix@gmail.com>)

**Next:** github.com/billsix/runClaudeInContainer
`tasks/clangd-compile-commands-in-containers.md` (write the chosen fix into the
conventions and apply it to every C/C++ project).

## BLUF

In `make shell` Emacs, lsp-mode's go-to-definition on the C sources fails. The
maintainer suspected the relative paths in meson's `compile_commands.json`. A first look
(below, unverified) suggests the cause is that **no database matching the container's
paths is visible**, not the relative paths. Done = the cause is confirmed in the
container, one fix from the options below is in place, and go-to-definition jumps across
files (a `.c` file to a function defined in another `.c`, and into `include/*.h`) in
`make shell-exec` Emacs.

## Context

- **How clangd reads the db:** each entry has an absolute `directory`; the relative
  `file` and `-I` paths are resolved against it (clangd docs, "Compile commands":
  https://clangd.llvm.org/design/compile-commands). So relative paths are fine as long
  as `directory` exists where clangd runs.
- **What is in this checkout (2026-12-03):** `builddir/compile_commands.json` was
  written by a meson run in the agent sandbox, where the repo is `/mnt/sda1/spimulator`;
  every entry says `"directory": "/mnt/sda1/spimulator/builddir"`. In the project
  container the repo is `/spimulator` (`Makefile` `FILES_TO_MOUNT`), so that directory
  does not exist there. There is no root `compile_commands.json` symlink in the checkout
  (it is gitignored; `entrypoint/buildDebug.sh` makes one).
- **The image's own db is hidden:** the `Dockerfile` configures `/spimulator/builddir`
  and symlinks `/spimulator/compile_commands.json`, but `make shell` bind-mounts the
  host repo over `/spimulator`, which hides both.
- **Emacs side:** `entrypoint/dotfiles/.emacs.d/init.el` uses **lsp-mode** (eglot hooks
  removed) with the root pinned to `/spimulator/` (`my-lsp-root`) and
  `lsp-clients-clangd-executable "clangd"`. clangd by default searches each file's
  parent directories (and their `build/` subdirectory) for `compile_commands.json`, so
  it never looks in `builddir/`. With no db, clangd guesses flags: no `-I../include`, so
  cross-file definitions fail.
- **Meson build dirs are not relocatable:** a builddir configured at one source path
  errors out at another, so the sandbox's builddir and the container's builddir cannot
  be the same directory anyway.

## Options

- **(a) Commit a `.clangd`** at the repo root with
  `CompileFlags: CompilationDatabase: builddir`, so clangd finds the db without a
  symlink (editor-neutral; works for any editor and for clangd run from the command
  line). Needs (c) or (d) as well so that the db in `builddir/` has container paths.
- **(b) The suggestion the maintainer found** (Google, 2026-12-03): a `.dir-locals.el`
  setting `eglot-server-programs` to `clangd --compile-commands-dir=/path/to/build`. As
  written it does nothing here (lsp-mode, not eglot); the lsp-mode equivalent is
  `lsp-clients-clangd-args`. It also names the build dir in an Emacs-only place and, if
  absolute, a machine-specific one. (a) does the same job for every client.
- **(c) `make shell` makes sure the container's builddir exists**: `entrypoint/shell.sh`
  runs `meson setup` (or `--reconfigure`) for `/spimulator/builddir` when it is missing
  or was configured elsewhere, and creates the root symlink. Simple; the db is always
  right for the container. Cost: start-up time on the first shell, and it fights any
  builddir made outside the container (which the "run project code in its container"
  rule already discourages).
- **(d) Separate build dirs per environment**: the container uses a build dir the host
  never touches (e.g. `builddir-container/`, or a path outside the repo such as the
  image's own `/build`), and clangd is pointed at it by (a) or by
  `--compile-commands-dir`. Keeps sandbox and container builds from clobbering each
  other.
- **(e) Mount the repo at the same path in the container as on the host**
  (`-v $(CURDIR):$(CURDIR)`), so absolute paths agree everywhere. Removes the whole
  class of mismatch, but `/spimulator` is hard-coded in many places (`REPO_MOUNT`,
  `my-lsp-root`, the docs paths in the `Makefile`, the `Dockerfile`), and the fleet
  template assumes `/<project>`.
- **(f) clangd `--path-mappings`** (clangd 23 has it) translates editor paths to server
  paths. It is for an editor and clangd that see different paths; here both run in the
  container, so it does not fix the db. Listed only to rule it out.

**Recommendation:** (a) + (c): a committed `.clangd` naming `builddir`, and `shell.sh`
making sure that builddir is configured for `/spimulator`. Fall back to (d) if the
sandbox and container keep clobbering one builddir.

## Plan

1. Confirm the diagnosis in the container: `make shell-exec` with
   `clangd --check=src/<file>.c` (it prints which db it found and the flags it used)
   before and after; record both outputs here.
2. Apply the chosen option, then check go-to-definition in Emacs under `make shell-exec`
   (lsp-mode, `xref-find-definitions` from a script, or by hand at a real display).
3. Update `CLAUDE.md`'s build notes if the builddir story changes; stage.

## Decisions

1. **(a) + (c)** (William Emerison Six <billsix@gmail.com>, 2026-12-03): commit a
   `.clangd` naming `builddir`, and have `entrypoint/shell.sh` make sure `builddir` is
   configured for `/spimulator` (and the root symlink exists). Fall back to (d) only if
   the sandbox and container keep clobbering one builddir.
