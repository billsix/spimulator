#!/usr/bin/env bash
#
# update-libedit.sh -- re-vendor libedit into deps/libedit from Jess
# Thrysoee's portable release tarball (thrysoee.dk/editline, the NetBSD
# libedit packaged with autotools), the whole unpacked tree as released.
# libedit is the line editor of the static musl build of spimulator
# (entrypoint/build-musl-deps.sh; tasks/reference/static-musl-binary.md).
#
# Usage: tools/update-libedit.sh <version>     e.g. 20260512-3.1
#        make update-libedit LIBEDIT_REF=20260512-3.1
#
# Runs on the host from any checkout; needs curl and tar. The download is
# anonymous HTTPS (curl never prompts for credentials). Commit the result as
# 'libedit <version>': the commit subject is the pin. Pick the snapshot
# Fedora's libedit package has, so the static build matches the glibc one
# (`dnf info libedit`: release 3.1-N.<date>cvs means <date>-3.1).
set -euo pipefail
shopt -s inherit_errexit
# shellcheck source=tools/update_dep_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/update_dep_common.sh"

readonly RELEASES_URL=https://thrysoee.dk/editline

main() {
    if (($# != 1)); then
        echo "usage: $0 <libedit version, e.g. 20260512-3.1>" >&2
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
        --output "$scratch/libedit.tar.gz" \
        "$RELEASES_URL/libedit-$version.tar.gz"
    tar -xzf "$scratch/libedit.tar.gz" -C "$scratch"
    replace_tree libedit "$scratch/libedit-$version"
    echo "libedit vendored at $version: $(show_version libedit/ChangeLog '^[0-9]')"
    echo "Commit as: 'libedit $version'"
}

main "$@"
