#!/bin/env bash
# Format the C with clang-format, failing if it fails. In the container it cds to the
# folder's mount; on the host, run it from pgu/. The Markdown here is formatted by the
# repository's root entrypoint/format-markdown.sh.
[ -d /pgu ] && { cd /pgu || exit 1; }
# Only src/: upstreamSource/ holds the upstream C, which is never formatted.
find src \( -iname "*.c" -o -iname "*.cpp" -o -iname "*.h" -o -iname "*.hpp" \) -print0 \
    | xargs -0 -r clang-format -i
