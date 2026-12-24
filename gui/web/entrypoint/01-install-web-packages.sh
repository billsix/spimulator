#!/usr/bin/env bash
#
# The Fedora packages of the browser version's image (gui/web/Dockerfile): what the
# Emscripten SDK needs to install and run, the font the page carries, Python to serve
# it, and a browser with no display for the check.
set -uo pipefail

if ! command -v dnf >/dev/null 2>&1; then
    echo "01-install-web-packages.sh: needs dnf (it installs Fedora packages)." >&2
    exit 1
fi

dnf install -y ImageMagick \
               chromium-headless \
               dejavu-sans-mono-fonts \
               git \
               make \
               python3 \
               xz
