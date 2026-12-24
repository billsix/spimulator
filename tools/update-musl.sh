#!/usr/bin/env bash
#
# update-musl.sh -- re-vendor musl, the C library spimulator is linked with, into
# deps/musl from its release tarball (musl.libc.org), the whole unpacked tree as
# released (tasks/reference/static-musl-binary.md).
#
# Usage: tools/update-musl.sh <version>     e.g. 1.2.6
#        make update-musl MUSL_REF=1.2.6
#
# Runs on the host from any checkout; needs curl and tar. The download is
# anonymous HTTPS (curl never prompts for credentials), and HTTPS is the only
# check of it: musl publishes a PGP signature beside each release
# (musl-<version>.tar.gz.asc), which this script does not verify. Commit the
# result as 'musl <version>': the commit subject is the pin.
set -euo pipefail
shopt -s inherit_errexit
# shellcheck source=tools/update_dep_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/update_dep_common.sh"

readonly RELEASES_URL=https://musl.libc.org/releases

main() {
    if (($# != 1)); then
        echo "usage: $0 <musl version, e.g. 1.2.6>" >&2
        exit 2
    fi
    local -r version="$1"
    local scratch
    scratch="$(mktemp -d)"
    readonly scratch
    # Expanded now: the local is gone by the time the EXIT trap runs.
    # shellcheck disable=SC2064
    trap "rm -rf -- '$scratch'" EXIT

    # The site does not always answer; give up on a connection early and retry.
    curl --fail --silent --show-error --location --proto '=https' \
        --connect-timeout 20 --retry 8 --retry-connrefused --retry-all-errors \
        --output "$scratch/musl.tar.gz" \
        "$RELEASES_URL/musl-$version.tar.gz"
    tar -xzf "$scratch/musl.tar.gz" -C "$scratch"
    replace_tree musl "$scratch/musl-$version"
    echo "musl vendored at $(cat "$DEPS/musl/VERSION")"
    echo "Commit as: 'musl $version'"
}

main "$@"
