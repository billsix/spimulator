#!/bin/bash
# Show that the Haskell port's code is what it was at a base revision: only
# comments (and the layout ormolu gives a commented declaration) differ.
#
# GHC parses every module of the port at the base revision and in the
# working tree and prints each parse tree back as source (-ddump-parsed),
# which drops comments and normalizes layout. The two sets of dumps are
# compared with diff; the script exits 0 only if none differs.
#
#   tasks/adhoc/port-haskell-docstrings-and-doctests/no_code_change.sh <base revision>
set -eu
base=${1:?usage: no_code_change.sh <base revision>}
root=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME=${HOME:-$work}

mkdir -p "$work/tree" "$work/before" "$work/after"
git -C "$root" archive "$base" port/haskell/src | tar -x -C "$work/tree"

# dump_parsed <directory holding src/> <directory for the dumps>
dump_parsed() {
  (cd "$1" && ghc --make -v0 -fno-code -isrc \
    -ddump-parsed -ddump-to-file -dsuppress-timestamps \
    -outputdir "$2" src/Main.hs)
  find "$2" -type f ! -name '*.dump-parsed' -delete
}
dump_parsed "$work/tree/port/haskell" "$work/before"
dump_parsed "$root/port/haskell" "$work/after"

count=$(find "$work/after" -name '*.dump-parsed' | wc -l)
if diff -r "$work/before" "$work/after"; then
  echo "no code change: $count modules parse to the same tree as at $base"
else
  echo "the parse trees differ from $base" >&2
  exit 1
fi
