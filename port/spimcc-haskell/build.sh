#!/bin/bash
# Build spimcc-haskell with GHC's own libraries only (Parsec is one), offline:
# build/spimcc-haskell.  Plain `ghc --make`, for the reason port/haskell/build.sh gives.
#
#   [CONTAINER] port/spimcc-haskell/build.sh
set -eu
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$here"
mkdir -p build
export HOME=${HOME:-$here/build}
exec ghc --make -O1 -isrc -outputdir build/obj -o build/spimcc-haskell -Wall -Werror src/Main.hs
