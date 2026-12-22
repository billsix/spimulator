#!/usr/bin/env bash
#
# 06-install-musl.sh -- what the static musl build of spimulator needs
# (tasks/reference/static-musl-binary.md): musl 1.2.6 with its static libc and
# the musl-gcc wrapper, and ncurses's tic and infocmp plus the terminfo entries
# (ncurses-base) that entrypoint/build-musl-deps.sh compiles into the vendored
# ncurses as fallbacks. The static build is part of the test gate, so the
# Dockerfile runs this unconditionally. No options -- see 01-install-base.sh
# for the design.
#
# Single dnf call, so its own exit status is this script's exit status.
set -uo pipefail

dnf install -y musl-devel musl-gcc musl-libc-static ncurses ncurses-base
