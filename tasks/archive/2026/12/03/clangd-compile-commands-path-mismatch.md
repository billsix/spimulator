# clangd go-to-definition fails in the container's Emacs

**Created:** 2026-12-03 (William Emerison Six <billsix@gmail.com>) — **done**
2026-12-03.

**Follow-on:** github.com/billsix/runClaudeInContainer
`tasks/archive/2026/12/03/clangd-compile-commands-in-containers.md` (the rule in the
conventions, and the other C/C++ projects).

## What was wrong

In `make shell` Emacs, lsp-mode's go-to-definition on the C sources failed. The
maintainer suspected the relative paths in meson's `compile_commands.json`; they were
not the cause. clangd resolves each entry's relative `file` and `-I` paths against its
absolute `directory`
([clangd, "Compile commands"](https://clangd.llvm.org/design/compile-commands)), so
relative paths are fine. The causes were:

- clangd looks for `compile_commands.json` in each file's parent directories and their
  `build/` subdirectory, never in `builddir/`, and the checkout had no root symlink.
- The `builddir/` in the checkout had been configured by a meson run in the agent
  sandbox, where the repo is `/mnt/sda1/spimulator`, so every `directory` named a path
  that does not exist in the container (`/spimulator`).
- The image's own builddir and symlink are hidden by `make shell`'s bind mount of the
  repo over `/spimulator`.

Before the fix, `clangd --check=src/run.c` in the container printed "Failed to find
compilation database" and "'spim.h' file not found".

## What was done

Decision (William Emerison Six <billsix@gmail.com>, 2026-12-03): options (a) + (c) of
the six weighed (a `.clangd`; an eglot `.dir-locals.el`; reconfigure in `shell.sh`;
separate build dirs; same mount path everywhere; clangd `--path-mappings`).

- **`.clangd`** at the repo root: `CompileFlags: CompilationDatabase: builddir`. It
  needs no editor setting, so eglot, VS Code and clangd on the command line read it too.
- **`entrypoint/shell.sh`** reads `"source"` from `builddir/meson-info/meson-info.json`.
  When that is not `/spimulator`, it removes the builddir (a meson builddir cannot be
  moved, so `--reconfigure` is not enough), warning when it was configured elsewhere,
  and runs the image's own `meson setup` (clang, debug, warning level 3, line editing).
  Then it links `compile_commands.json` to `builddir/compile_commands.json`. A failed
  setup does not stop the shell.
- `.gitignore` gained `.cache/`, clangd's background index. The index has to be built
  before a definition in another file resolves.
- `CLAUDE.md` gained a bullet on how clangd finds the database.

Verified in the container with
`make shell-exec SCRIPT=tasks/adhoc/clangd-compile-commands-path-mismatch/check_definition.sh`
(headless Emacs loads the vendored config, opens `src/run.c` with lsp-mode, then waits
for the definition capability and the index):
`PASS memory_read_word -> /spimulator/src/memory.c` and
`PASS register_word -> include/registers.h`. The image gate (`make image`: 385 tests,
then the UBSan and ASan regression suites, 54 each) passed. The one-shot check scripts
were removed when this record was archived.
