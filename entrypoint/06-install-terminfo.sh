#!/usr/bin/env bash
#
# 06-install-terminfo.sh -- what entrypoint/build-musl-deps.sh needs beside the
# compilers: ncurses's tic and infocmp, and the terminfo entries (ncurses-base) that
# it compiles into the vendored ncurses as fallbacks
# (tasks/reference/static-musl-binary.md). No options -- see 01-install-base.sh for
# the design.
#
# Single dnf call, so its own exit status is this script's exit status.
set -uo pipefail

dnf install -y ncurses ncurses-base
