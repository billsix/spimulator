#!/bin/bash
# Compile each GHC record-syntax probe under the port's flags (-Wall -Werror)
# and print what GHC says, so the findings in
# tasks/haskell-port-record-construction-syntax.md can be re-checked.
#
#   [CONTAINER] tasks/adhoc/haskell-port-record-construction-syntax/run-probes.sh
#   [HOST] make shell-exec SCRIPT=tasks/adhoc/haskell-port-record-construction-syntax/run-probes.sh
#
# Each probe runs under plain ghc (GHC2021, as port/haskell/build.sh builds),
# then the two that matter for the cabal file run again under -XHaskell2010.
# Some probes are expected to fail; the comment at the top of each says what
# it tests.  Output goes to a temporary directory that is removed afterwards.
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
ghc --version
compile() {
  echo "===== $*"
  ghc -Wall -Werror -fforce-recomp -outputdir "$out/obj" -o "$out/a.out" "$@" 2>&1 |
    grep -v '^\[\|^Linking'
}
for probe in "$here"/probes/*.hs; do
  compile "$probe"
done
compile -XHaskell2010 "$here/probes/P6DoBind.hs"
compile -XHaskell2010 "$here/probes/P7Selector.hs"
exit 0
