#!/usr/bin/env bash
# Run every case in cases.txt on the demo's asm (under spim) and on its native C
# binary, and write each stdout plus exit status to OUTDIR, so a run before and
# a run after the de-duplication can be compared with `diff -r`.
#
# A case line is DEMO|ARGS|STDIN[|LOADS]: DEMO is the demo's path under
# examples/src without .asm, ARGS its whitespace-split arguments, STDIN a file
# under examples/src (or the repo root, for tasks/adhoc/...) piped in, or
# empty.  Shared .asm files a demo loads are read from its #CANONICAL block's
# `load:` line (paths relative to the demo's directory); a demo with no such
# block names them in LOADS, each loaded only when it exists (the snapshot
# predates them).  So the same case list drives the before and the after run.
# In ARGS, @ROOT@ stands for the repository root.
#
# Usage, from the repository root (in the container):
#   bash tasks/adhoc/multi-file-load/capture.sh OUTDIR [SNAPSHOT]
# SNAPSHOT is a directory holding a copy of examples/src (src/), the demos'
# native binaries (cbin/) and spimulator, taken before the edits; without it
# the working tree and builddir are used.
set -u

root=$(pwd)
here=$root/tasks/adhoc/multi-file-load
out=$root/$1
src=$root/examples/src
spim=$root/builddir/spimulator
cbin=$root/builddir/examples/src
if [ $# -ge 2 ]; then
  src=$root/$2/src
  spim=$root/$2/spimulator
  cbin=$root/$2/cbin
fi
mkdir -p "$out"

number=0
while IFS='|' read -r demo args stdin extra; do
  [ -z "$demo" ] && continue
  case "$demo" in '#'*) continue ;; esac
  number=$((number + 1))
  args=${args//@ROOT@/$root}
  dir=$src/$(dirname "$demo")
  name=$(basename "$demo")
  asm=$src/$demo.asm
  loads=()
  # The `load:` line of the #CANONICAL block lists the shared .asm files.
  for file in $(sed -n 's/^#  load: //p' "$asm"); do
    loads+=(-f "$dir/$file")
  done
  for file in $extra; do
    [ -f "$dir/$file" ] && loads+=(-f "$dir/$file")
  done
  input=/dev/null
  if [ -n "$stdin" ]; then
    input=$src/$stdin
    [ -f "$input" ] || input=$root/$stdin
  fi
  tag=$(printf '%03d-%s' "$number" "$name")
  # shellcheck disable=SC2086  # ARGS is whitespace-split on purpose
  (cd "$dir" && "$spim" -quiet "${loads[@]}" -f "$asm" $args <"$input" \
    >"$out/$tag.asm" 2>/dev/null; echo "status=$?" >>"$out/$tag.asm")
  if [ -x "$cbin/spimulator-example-$name" ]; then
    # shellcheck disable=SC2086
    (cd "$dir" && "$cbin/spimulator-example-$name" $args <"$input" \
      >"$out/$tag.c" 2>/dev/null; echo "status=$?" >>"$out/$tag.c")
  fi
  echo "$demo|$args|$stdin|$extra" >"$out/$tag.case"
done <"$here/cases.txt"
echo "captured $number cases into $out"
exit 0
