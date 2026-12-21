#!/bin/env bash
set -e
# The interactive shell starts in the examples; `make shell-exec` cds to the repo root.
cd /pgu/src/

# No args -> interactive shell. Args (a `-c '...'` payload from `make shell-exec`) ->
# run them, in a fresh bash not under -e.
exec bash "$@"
