#!/usr/bin/env bash
#
# update-ncurses.sh -- re-vendor ncurses into deps/ncurses from its GNU release
# tarball, the whole unpacked tree as released. ncurses is libedit's terminal
# library in the static musl build of spimulator (entrypoint/build-musl-deps.sh;
# tasks/reference/static-musl-binary.md).
#
# Usage: tools/update-ncurses.sh <version>     e.g. 6.6
#        make update-ncurses NCURSES_REF=6.6
#
# Runs on the host from any checkout; needs curl and tar. The download is
# anonymous HTTPS (curl never prompts for credentials). Commit the result as
# 'ncurses <version>': the commit subject is the pin. Pick the version Fedora's
# ncurses package has, so the static build matches the glibc one
# (`dnf info ncurses`).
set -euo pipefail
shopt -s inherit_errexit
# shellcheck source=tools/update_dep_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/update_dep_common.sh"

readonly RELEASES_URL=https://ftp.gnu.org/gnu/ncurses

main() {
    if (($# != 1)); then
        echo "usage: $0 <ncurses version, e.g. 6.6>" >&2
        exit 2
    fi
    local -r version="$1"
    local scratch
    scratch="$(mktemp -d)"
    readonly scratch
    # Expanded now: the local is gone by the time the EXIT trap runs.
    # shellcheck disable=SC2064
    trap "rm -rf -- '$scratch'" EXIT

    curl --fail --silent --show-error --location --proto '=https' \
        --output "$scratch/ncurses.tar.gz" \
        "$RELEASES_URL/ncurses-$version.tar.gz"
    tar -xzf "$scratch/ncurses.tar.gz" -C "$scratch"
    replace_tree ncurses "$scratch/ncurses-$version"
    echo "ncurses vendored at $version: $(show_version ncurses/VERSION '.')"
    echo "Commit as: 'ncurses $version'"
}

main "$@"
