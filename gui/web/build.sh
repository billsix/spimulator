#!/usr/bin/env bash
#
# Compile the C engine's graphical teaching mode to WebAssembly: the page in
# builddir/web/page, and its session for the test under Node, builddir/web/session.js.
# `make gui-webassembly` runs this in the spimulator-web image, which has the Emscripten
# SDK.
#
# Usage: gui/web/build.sh
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/../.."
# The SDK's own script reads variables that need not be set.
set +u
# shellcheck source=/dev/null
source /opt/emsdk/emsdk_env.sh >/dev/null 2>&1
set -u

readonly out=builddir/web
# The files the page comes with: the examples, and the font.
rm -rf -- "$out/files"
mkdir -p "$out/files/examples" "$out/files/fonts"
(cd examples && find src \( -name '*.asm' -o -name '*.c' -o -name '*.h' -o -name '*.input' \
    -o -name 'LICENSE*' \) -print0 | tar --null -cf - -T -) | tar -xf - -C "$out/files/examples"
cp /usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono.ttf "$out/files/fonts/"
cp /usr/share/licenses/dejavu-sans-mono-fonts/LICENSE "$out/files/fonts/"

# The simulator without its command line, and the session.
mapfile -t sources < <(find src gui -name '*.c' ! -name spim.c ! -name session-program.c \
    ! -name window.c | sort)
readonly sources
mapfile -t files < <(find "$out/files" -type f)
readonly files
make --silent --no-print-directory -j "$(nproc)" -f gui/web/page.mk OUT="$out" \
    C_SOURCES="${sources[*]}" FILES="${files[*]}" all
