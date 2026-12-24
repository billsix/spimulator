#!/usr/bin/env bash
#
# Fail if the browser version of the teaching mode names anything on another machine: it
# must run with no network once it is served. Only our own source is read, not the page
# built from it, whose generated script mentions addresses in its messages.
#
# Runs anywhere; needs bash and grep.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

readonly sources=(gui/web/*.html gui/web/*.js gui/programs.c)
# "https://", "http://", "wss://" or "ws://"; src= or href= followed by "//host"; and
# CSS's url(//host).
readonly remote='(https?|wss?)://|(src|href)=["'\'']?//|url\(["'\'']?//'

if grep -nE "$remote" "${sources[@]}"; then
    echo "no-network: the lines above name something on another machine" >&2
    exit 1
fi
echo "no-network: OK"
