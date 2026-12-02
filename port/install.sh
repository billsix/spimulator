#!/bin/bash
# Install the engine ports onto the PATH, next to the C spimulator, and check
# each one runs.
#
#   [CONTAINER, image build] port/install.sh /usr/local
#
# The C engine is installed by `meson install` into PREFIX/bin; this puts
# spimulator-python, spimulator-rust and spimulator-haskell beside it, so the
# commands the examples' headers show work by name.  The ports are copied into
# PREFIX/libexec/spimulator laid out as in the repo (port/<language>/ and
# src/exceptions.s), and linked from PREFIX/bin: the Python port finds the
# trap handler three directories above its package, and the Haskell port
# walks up from its resolved executable to a directory holding
# src/exceptions.s, so both find the copy installed beside them (the Rust
# port embeds it).  The Rust and Haskell binaries are the ones the image build
# compiled (run port/haskell/build.sh and the cargo build first); they are
# copied, not linked to the source tree, because `make shell` mounts the host
# checkout over it, which hides the image's build outputs.  Like the
# installed C engine, these are the image's build: a port edited in
# `make shell` is run through its in-tree launcher
# (port/<language>/spimulator-<language>), which rebuilds when stale.
#
# Each installed command then runs helloworld.s, and its stdout and exit
# status must match the C engine's.  Every check runs; the script fails if
# any failed.
prefix=${1:?usage: port/install.sh PREFIX}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
status=0

tree="$prefix/libexec/spimulator"
rm -rf "$tree"
install -D -m 644 "$here/../src/exceptions.s" "$tree/src/exceptions.s" || status=1
install -D -m 755 "$here/rust/target/release/spimulator-rust" "$tree/port/rust/spimulator-rust" || status=1
install -D -m 755 "$here/haskell/build/spimulator-haskell" "$tree/port/haskell/spimulator-haskell" || status=1
mkdir -p "$tree/port/python"
cp -r "$here/python/spimulator-python" "$here/python/spimulator_py" "$tree/port/python/" || status=1
find "$tree" -name __pycache__ -prune -exec rm -rf {} +
for language in python rust haskell; do
    ln -sf "$tree/port/$language/spimulator-$language" "$prefix/bin/spimulator-$language" || status=1
done

program="$here/../helloworld.s"
reference_output=$("$prefix/bin/spimulator" -f "$program")
reference_status=$?
for command in spimulator-python spimulator-rust spimulator-haskell; do
    if ! found=$(command -v "$command"); then
        echo "port/install.sh: $command is not on the PATH ($PATH)" >&2
        status=1
        continue
    fi
    output=$("$command" -f "$program")
    command_status=$?
    if [ "$output" != "$reference_output" ] || [ "$command_status" != "$reference_status" ]; then
        echo "port/install.sh: $found -f helloworld.s differs from spimulator (exit $command_status, expected $reference_status)" >&2
        status=1
    fi
done
exit $status
