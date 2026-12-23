#!/usr/bin/env bash
# Check spimcc, the mini C compiler, against the hand-written demos: for
# each demo it handles so far, compile the demo's C with spimcc, run the
# output under spimulator, and require the same stdout and exit status as
# the demo's hand-written .asm (NAME.asm, or NAME-1.asm for a demo whose
# asm comes in numbered versions).  Then check that each demo outside
# SpimC is refused with exit status 1, and that spimcc accepts its own
# source.
#
# With --self-host, it also compiles spimcc.c with spimcc, runs that
# output under spimulator on spimcc.c again, and requires the same
# assembly back (the compiler compiled by itself is a fixed point).  That
# run takes about two minutes, so the meson test leaves it out.
#
# Usage:
#   test-spimcc.sh <spimulator> <spimcc> [--self-host]
#
# Exits 0 when every case passes.  The demos are listed in curriculum
# order (examples/READING-ORDER.md); tasks/mini-c-compiler.md says which
# come next.

set -u

if [ $# -lt 2 ] || [ $# -gt 3 ]; then
  echo "usage: $0 <spimulator> <spimcc> [--self-host]" >&2
  exit 2
fi
self_host=""
[ "${3:-}" = "--self-host" ] && self_host=1

spim=$(realpath "$1")
spimcc=$(realpath "$2")
src=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# DEMO (path under examples/src, no extension) | STDIN (under the demo's
# folder, or empty)
cases="
intro/exit/exit|
intro/helloworld/helloworld|
intro/print1through10/print1through10|
intro/clear/clear|
transforms/tr/tr|tr.input
transforms/rot13/rot13|rot13.input
extras/commaAndPeriodCounter/commaAndPeriodCounter|commaAndPeriodCounter.input
extras/print-out-ascii/print-out-ascii|
"

# Demos outside SpimC (tasks/reference/spimc-subset.md): refused.
refused="
intro/increment-ints/increment-ints
"

status=0
for entry in $cases; do
  demo=${entry%%|*}
  input=${entry#*|}
  folder=$src/$(dirname "$demo")
  name=$(basename "$demo")
  stdin=/dev/null
  [ -n "$input" ] && stdin=$folder/$input
  hand=$folder/$name.asm
  [ -f "$hand" ] || hand=$folder/$name-1.asm
  if ! "$spimcc" < "$src/$demo.c" > "$work/$name.asm" 2> "$work/$name.err"; then
    echo "FAIL: $demo: spimcc: $(cat "$work/$name.asm" "$work/$name.err")"
    status=1
    continue
  fi
  "$spim" -quiet -f "$work/$name.asm" < "$stdin" > "$work/$name.compiled" 2>&1
  compiled_status=$?
  "$spim" -quiet -f "$hand" < "$stdin" > "$work/$name.hand" 2>&1
  hand_status=$?
  if ! cmp -s "$work/$name.hand" "$work/$name.compiled"; then
    echo "FAIL: $demo: output differs from $(basename "$hand")"
    diff "$work/$name.hand" "$work/$name.compiled" | head -10
    status=1
  elif [ "$compiled_status" != "$hand_status" ]; then
    echo "FAIL: $demo: exit status $compiled_status, $(basename "$hand") gives $hand_status"
    status=1
  else
    echo "PASS: $demo"
  fi
done

for demo in $refused; do
  "$spimcc" < "$src/$demo.c" > "$work/refused.out" 2>&1
  refused_status=$?
  if [ "$refused_status" = 1 ] && grep -q '^spimcc: line [0-9]*: ' "$work/refused.out"; then
    echo "PASS: $demo refused ($(head -1 "$work/refused.out"))"
  else
    echo "FAIL: $demo: expected a line-numbered error and status 1, got $refused_status"
    status=1
  fi
done

# spimcc.c stays inside SpimC: spimcc accepts its own source.  (Running
# that output is --self-host, below.)
if "$spimcc" < "$src/lang/spimcc/spimcc.c" > "$work/self.asm" 2>&1; then
  echo "PASS: spimcc accepts spimcc.c"
else
  echo "FAIL: spimcc refuses spimcc.c: $(head -1 "$work/self.asm")"
  status=1
fi

if [ -n "$self_host" ]; then
  # spimcc's arrays need more than spim's default 1 MB data segment; it
  # calls the shared lib/libstr routines, loaded first.
  "$spimcc" < "$src/lang/spimcc/spimcc.c" > "$work/stage1.asm"
  "$spim" -quiet -ldata 8000000 -f "$src/lib/libstr/libstr.asm" \
    -f "$work/stage1.asm" < "$src/lang/spimcc/spimcc.c" > "$work/stage2.asm" 2>&1
  if cmp -s "$work/stage1.asm" "$work/stage2.asm"; then
    echo "PASS: self-host (spimcc on spim compiles spimcc.c to the same asm)"
  else
    echo "FAIL: self-host: the asm spimcc on spim writes differs"
    diff "$work/stage1.asm" "$work/stage2.asm" | head -10
    status=1
  fi
fi

exit $status
