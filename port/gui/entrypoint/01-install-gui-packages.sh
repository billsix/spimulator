#!/usr/bin/env bash
#
# The Fedora packages of the graphical front ends' image: Python and OpenGL for the
# Dear ImGui one, C, C++ and SDL2 for the C one (Dear ImGui too), Rust and WebKitGTK for
# the Tauri one, the X11 and Wayland libraries
# they open their windows with, and virtual X11 and Wayland displays (Xvfb, sway) for
# `make gui-check`.
#
# Runs in `podman build` (port/gui/Dockerfile) and on a Fedora host alike.
set -uo pipefail

if ! command -v dnf >/dev/null 2>&1; then
    echo "01-install-gui-packages.sh: needs dnf (it installs Fedora packages)." >&2
    exit 1
fi

dnf install -y ImageMagick \
               SDL2-devel \
               cargo \
               clippy \
               dejavu-sans-mono-fonts \
               gcc \
               gcc-c++ \
               glfw \
               gtk3-devel \
               libX11 \
               libXcursor \
               libXi \
               libXinerama \
               libXrandr \
               libsoup3-devel \
               libwayland-client \
               libwayland-cursor \
               libwayland-egl \
               libxkbcommon \
               mesa-dri-drivers \
               mesa-libEGL \
               mesa-libGL \
               mesa-libGL-devel \
               openssl-devel \
               procps-ng \
               python3 \
               python3-pip \
               rust \
               rustfmt \
               sway \
               webkit2gtk4.1-devel \
               xdotool \
               xorg-x11-server-Xvfb \
               xrdb
