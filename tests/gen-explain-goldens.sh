#!/usr/bin/env bash
# Regenerate the teaching-mode view goldens (tests/tt.explain_views.*.expected)
# from the engine in BUILDDIR (default: builddir).  Run from the repo root,
# then read the diff: the goldens are the views' specification.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
spim=$(realpath "${1:-$root/builddir}")/spimulator
cd "$root/tests" || exit 1
status=0
while read -r view flags; do
  # shellcheck disable=SC2086  # $flags is a list of flags
  env -i "$spim" -exception_file "$root/src/exceptions.s" $flags -f tt.explain_views.s 2>&1 >/dev/null |
    grep -v '^Loaded: ' >"tt.explain_views.$view.expected" || status=1
done <explain-views.list
exit $status
