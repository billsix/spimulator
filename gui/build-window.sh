#!/usr/bin/env bash
#
# Build the window of the C engine's graphical teaching mode,
# builddir/gui/spimulator-c-gui, and the SpimC compiler it runs.
# `make gui-c` and `make gui-check` run this in the spimulator-gui image, which has SDL2
# and OpenGL; the simulator's own image has neither, so meson.build does not build it.
#
# Usage: gui/build-window.sh
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."

readonly out=builddir/gui
mkdir -p "$out"
# The simulator without its command line, the session and the window.
mapfile -t sources < <(find src gui -name '*.c' ! -name spim.c ! -name session-program.c | sort)
readonly sources
# Every directory is named from the root of the repository, so that a debugger finds it.
make --silent --no-print-directory -j "$(nproc)" -f gui/window.mk OUT="$out" \
    C_SOURCES="${sources[*]}" EXAMPLES="$PWD/examples/src" \
    PROGRAMS="$PWD/output/programs" all
