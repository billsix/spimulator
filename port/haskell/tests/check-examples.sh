#!/bin/bash
# Every example (`>>>`) in a Haskell program's Haddock comments gives the result
# written under it (tasks/reference/haskell-doctests.md). doctest loads the
# modules in GHCi, interpreted, so it needs no build of the program and writes
# nothing into the tree. It prints each example that fails, then the counts,
# and exits 1 if there is a failure.
#
#   [CONTAINER] port/haskell/tests/check-examples.sh [directory]
#
# The directory holds src/: this port's by default, or port/spimcc-haskell.
set -eu
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "${1:-$here}"
mkdir -p build
export HOME=${HOME:-$PWD/build}
exec doctest -isrc src/*.hs
