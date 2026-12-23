set -e
cd /spimulator

# clangd reads builddir/compile_commands.json (named by the repo's .clangd).
# Meson records absolute paths, so a builddir configured outside this container
# (another mount path) gives clangd paths that do not exist here. Configure one
# for /spimulator when it is missing or was set up elsewhere; configuring writes
# compile_commands.json without compiling anything.
builddir_source=$(sed -n 's/.*"source": *"\([^"]*\)".*/\1/p' \
    builddir/meson-info/meson-info.json 2>/dev/null || true)
if [ "$builddir_source" != "/spimulator" ]; then
    if [ -n "$builddir_source" ]; then
        echo "shell.sh: builddir was configured for $builddir_source;" \
            "reconfiguring it for /spimulator" >&2
        rm -rf builddir
    fi
    CC=clang meson setup builddir --buildtype=debug -Dwarning_level=3 \
        -Dline_editing=enabled >/dev/null ||
        echo "shell.sh: meson setup builddir failed; clangd has no compile database" >&2
fi
ln -sfn builddir/compile_commands.json compile_commands.json

# The image's debug builds of the examples are hidden by the mounted checkout, so
# an interactive shell builds them in it (a few seconds, then only what changed).
if [ $# -eq 0 ]; then
    make -s -j"$(nproc)" -C examples/src CC=clang debug ||
        echo "shell.sh: building examples/src/bin-debug failed" >&2
fi

# No args -> interactive shell (as before). Args (a `-c '...'` payload from
# `make shell-exec`) -> run them after setup, in a fresh bash not under -e.
exec bash "$@"
