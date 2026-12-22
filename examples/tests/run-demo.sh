#!/usr/bin/env bash
# Run a library demo on BOTH the C side and the spim asm side,
# verify the stdout matches the pinned `.expected` golden, and
# (for demos that pin one) verify the host shell exit status
# matches `.expected-status`.  An asm-only demo (the Forth ladder) has
# no C side; only its spim run is checked.
#
# Mirrors /spimulator/tests/run-test.sh's structure.  Each demo
# name names a case below that knows which .asm files to load
# for it (libctype always; libstdlib for demos that use it).
#
# Usage:
#   run-demo.sh <c-binary-dir> <spim-binary> <exception-file> <demo-name>
#
# Exits 0 on pass, 1 on fail.

set -u

if [ $# -lt 4 ]; then
  echo "usage: $0 <c-binary-dir> <spim> <exception-file> <demo-name>" >&2
  exit 2
fi

C_BIN_DIR=$1
SPIM=$2
EF=$3
NAME=$4

# Resolve to absolute paths before cd'ing.
case "$C_BIN_DIR" in /*) ;; *) C_BIN_DIR=$(realpath "$C_BIN_DIR") ;; esac
case "$SPIM"      in /*) ;; *) SPIM=$(realpath "$SPIM") ;; esac
case "$EF"        in /*) ;; *) EF=$(realpath "$EF") ;; esac

TESTS_DIR=$(cd "$(dirname "$0")" && pwd)
SRC_DIR=$(cd "$TESTS_DIR/../src" && pwd)
LIB_DIR=$SRC_DIR/lib

out_c=$(mktemp)
out_asm=$(mktemp)
trap 'rm -f "$out_c" "$out_asm"' EXIT

fail() {
  echo "FAIL: $NAME — $1" >&2
  [ -s "$out_c" ]   && { echo "--- C stdout: ---"   >&2; tail -10 "$out_c" >&2; }
  [ -s "$out_asm" ] && { echo "--- asm stdout: ---" >&2; tail -10 "$out_asm" >&2; }
  exit 1
}

# Per-demo: what golden file, what .asm files to load for spim,
# optional stdin to pipe in, and whether to also verify exit status.
expected_status=""
input=""
asm_only=""
args=""
spim_stderr_apart=""
case "$NAME" in
  strings)
    # First non-library demo with a pinned golden: printable-run
    # extraction over deliberately binary-ish stdin.
    expected=$SRC_DIR/transforms/strings/strings.expected
    input=$SRC_DIR/transforms/strings/strings.input
    asm_files="-f $SRC_DIR/transforms/strings/strings.asm"
    ;;
  ctype-demo)
    expected=$LIB_DIR/libctype-demo/ctype-demo.expected
    asm_files="-f $LIB_DIR/libctype/libctype.asm \
               -f $LIB_DIR/libctype-demo/ctype-demo.asm"
    ;;
  str-demo)
    expected=$LIB_DIR/libstr-demo/str-demo.expected
    asm_files="-f $LIB_DIR/libstr/libstr.asm \
               -f $LIB_DIR/libstr-demo/str-demo.asm"
    ;;
  atoi-demo)
    expected=$LIB_DIR/libstdlib-demo/atoi-demo.expected
    asm_files="-f $LIB_DIR/libctype/libctype.asm \
               -f $LIB_DIR/libstdlib/libstdlib.asm \
               -f $LIB_DIR/libstdlib-demo/atoi-demo.asm"
    ;;
  abs-demo)
    expected=$LIB_DIR/libstdlib-demo/abs-demo.expected
    asm_files="-f $LIB_DIR/libctype/libctype.asm \
               -f $LIB_DIR/libstdlib/libstdlib.asm \
               -f $LIB_DIR/libstdlib-demo/abs-demo.asm"
    ;;
  exit-demo)
    expected=$LIB_DIR/libstdlib-demo/exit-demo.expected
    expected_status=$LIB_DIR/libstdlib-demo/exit-demo.expected-status
    asm_files="-f $LIB_DIR/libctype/libctype.asm \
               -f $LIB_DIR/libstdlib/libstdlib.asm \
               -f $LIB_DIR/libstdlib-demo/exit-demo.asm"
    ;;
  bsearch-demo)
    expected=$LIB_DIR/libstdlib-demo/bsearch-demo.expected
    asm_files="-f $LIB_DIR/libctype/libctype.asm \
               -f $LIB_DIR/libstdlib/libstdlib.asm \
               -f $LIB_DIR/libstdlib-demo/bsearch-demo.asm"
    ;;
  atexit-demo)
    expected=$LIB_DIR/libstdlib-demo/atexit-demo.expected
    expected_status=$LIB_DIR/libstdlib-demo/atexit-demo.expected-status
    asm_files="-f $LIB_DIR/libctype/libctype.asm \
               -f $LIB_DIR/libstdlib/libstdlib.asm \
               -f $LIB_DIR/libstdlib-demo/atexit-demo.asm"
    ;;
  cksum-1-stdin)
    # Rung 1 of the cksum ladder: the CRC32 algorithm over stdin.
    expected=$SRC_DIR/fileio/cksum/cksum-1-stdin.expected
    input=$SRC_DIR/fileio/cksum/cksum-1-stdin.input
    asm_files="-f $SRC_DIR/print-uint.asm \
               -f $SRC_DIR/fileio/cksum/cksum-1-stdin.asm"
    ;;
  cksum)
    # Rung 2 (the finished demo), default stdin path (no filename column).
    expected=$SRC_DIR/fileio/cksum/cksum.expected
    input=$SRC_DIR/fileio/cksum/cksum.input
    asm_files="-f $SRC_DIR/print-uint.asm \
               -f $SRC_DIR/fileio/cksum/cksum.asm"
    ;;
  cksum-core)
    # I/O-separated cksum: shares cksum's golden (same behavior; pure cksum_of(buf,len) core).
    expected=$SRC_DIR/fileio/cksum/cksum.expected
    input=$SRC_DIR/fileio/cksum/cksum.input
    asm_files="-f $SRC_DIR/print-uint.asm \
               -f $SRC_DIR/fileio/cksum/cksum-core.asm"
    ;;
  cksum-core-test)
    # Unit tests for the pure cksum_of() core: a hardcoded battery, no stdin; the
    # golden pins "<label> => <crc> <byte_count>" per case (oracle: system cksum).
    expected=$SRC_DIR/fileio/cksum/cksum-core-test.expected
    asm_files="-f $SRC_DIR/print-uint.asm \
               -f $SRC_DIR/fileio/cksum/cksum-core-test.asm"
    ;;
  head-1-count)
    # Rung 1 of the head ladder: fixed-N stdin line filter (no argv).
    expected=$SRC_DIR/transforms/head/head-1-count.expected
    input=$SRC_DIR/transforms/head/head-1-count.input
    asm_files="-f $SRC_DIR/transforms/head/head-1-count.asm"
    ;;
  head)
    # Rung 2 (the finished demo), default stdin path (N=10, no args).
    expected=$SRC_DIR/transforms/head/head.expected
    input=$SRC_DIR/transforms/head/head.input
    asm_files="-f $SRC_DIR/string-to-int.asm \
               -f $LIB_DIR/libstr/libstr.asm \
               -f $SRC_DIR/transforms/head/head.asm"
    ;;
  wc)
    # Byte/line counter (a port of `sbase/wc -cl`), stdin path. The fixed input's
    # last line has no trailing newline, so byte_count still counts it while
    # line_count (newlines only, matching `wc -l`) does not. Golden from the
    # system `wc -c`/`wc -l` oracle.
    expected=$SRC_DIR/transforms/wc/wc.expected
    input=$SRC_DIR/transforms/wc/wc.input
    asm_files="-f $SRC_DIR/transforms/wc/wc.asm"
    ;;
  bubble-sort-1-fixed)
    # Rung 1 of the bubble-sort ladder: sort a fixed array (no stdin).
    expected=$SRC_DIR/algorithms/bubble-sort/bubble-sort-1-fixed.expected
    asm_files="-f $SRC_DIR/algorithms/bubble-sort/bubble-sort-1-fixed.asm"
    ;;
  bubble-sort)
    # Rung 2 (the finished demo): read ints from stdin, then sort.
    expected=$SRC_DIR/algorithms/bubble-sort/bubble-sort.expected
    input=$SRC_DIR/algorithms/bubble-sort/bubble-sort.input
    asm_files="-f $SRC_DIR/algorithms/bubble-sort/bubble-sort.asm"
    ;;
  bubble-sort-dynamic)
    # bubble-sort with no cap: the array grows with sbrk.  The input has 300
    # numbers, more than bubble-sort's 256.
    expected=$SRC_DIR/algorithms/bubble-sort/bubble-sort-dynamic.expected
    input=$SRC_DIR/algorithms/bubble-sort/bubble-sort-dynamic.input
    asm_files="-f $SRC_DIR/algorithms/bubble-sort/bubble-sort-dynamic.asm"
    ;;
  tail-dynamic)
    # tail with no cap on N: the ring is allocated with sbrk once N is known.
    # -n 70 is more than tail's 64; the input is 1..100.  The shared
    # parse_int and strcmp load first, so every file is named with -f, and
    # after `-f FILE` spim warns about a program flag like -n on stderr
    # (tasks/spim-warns-on-program-flags-after-dash-f.md): this case leaves
    # spim's stderr out of the compared output.
    expected=$SRC_DIR/transforms/tail/tail-dynamic.expected
    input=$SRC_DIR/transforms/tail/tail-dynamic.input
    asm_files="-f $SRC_DIR/string-to-int.asm \
               -f $LIB_DIR/libstr/libstr.asm \
               -f $SRC_DIR/transforms/tail/tail-dynamic.asm"
    args="-n 70"
    spim_stderr_apart=1
    ;;
  bubble-sort-core-test)
    # Unit tests for the pure bubble_sort(): a hardcoded array battery, no stdin;
    # the golden pins "<input> => <sorted>" per case.
    expected=$SRC_DIR/algorithms/bubble-sort/bubble-sort-core-test.expected
    asm_files="-f $SRC_DIR/algorithms/bubble-sort/bubble-sort-core-test.asm"
    ;;
  rpn-1-stack)
    # Rung 1 of the rpn ladder: push whitespace-separated integers, print top.
    expected=$SRC_DIR/algorithms/rpn/rpn-1-stack.expected
    input=$SRC_DIR/algorithms/rpn/rpn-1-stack.input
    asm_files="-f $SRC_DIR/algorithms/rpn/rpn-1-stack.asm"
    ;;
  rpn-2-ops)
    # Rung 2 of the rpn ladder: the four operators, integer.
    expected=$SRC_DIR/algorithms/rpn/rpn-2-ops.expected
    input=$SRC_DIR/algorithms/rpn/rpn-2-ops.input
    asm_files="-f $SRC_DIR/algorithms/rpn/rpn-2-ops.asm"
    ;;
  rpn-3-float)
    # Rung 3 of the rpn ladder: the FPU — doubles + decimals.
    expected=$SRC_DIR/algorithms/rpn/rpn-3-float.expected
    input=$SRC_DIR/algorithms/rpn/rpn-3-float.input
    asm_files="-f $SRC_DIR/algorithms/rpn/rpn-3-float.asm"
    ;;
  rpn)
    expected=$SRC_DIR/algorithms/rpn/rpn.expected
    input=$SRC_DIR/algorithms/rpn/rpn.input
    asm_files="-f $SRC_DIR/print-double.asm \
               -f $SRC_DIR/algorithms/rpn/rpn.asm"
    ;;
  rpn-eval)
    # I/O-separated rpn: shares rpn's golden (same behavior; pure eval(str) core).
    expected=$SRC_DIR/algorithms/rpn/rpn.expected
    input=$SRC_DIR/algorithms/rpn/rpn.input
    asm_files="-f $SRC_DIR/print-double.asm \
               -f $SRC_DIR/algorithms/rpn/rpn-eval.asm"
    ;;
  rpn-eval-test)
    # Unit tests for the pure eval() core: a hardcoded battery, no stdin; the
    # golden pins "<expr> => <result>" per case.
    expected=$SRC_DIR/algorithms/rpn/rpn-eval-test.expected
    asm_files="-f $SRC_DIR/print-double.asm \
               -f $SRC_DIR/algorithms/rpn/rpn-eval-test.asm"
    ;;
  calc-1-numbers)
    # Rung 1 of the calc ladder (tasks/calc-incremental-versions.md): read &
    # print one whole integer per line.
    expected=$SRC_DIR/lang/calc/calc-1-numbers.expected
    input=$SRC_DIR/lang/calc/calc-1-numbers.input
    asm_files="-f $SRC_DIR/lang/calc/calc-1-numbers.asm"
    ;;
  calc-2-addsub)
    # Rung 2: integer '+'/'-' left-to-right.
    expected=$SRC_DIR/lang/calc/calc-2-addsub.expected
    input=$SRC_DIR/lang/calc/calc-2-addsub.input
    asm_files="-f $SRC_DIR/lang/calc/calc-2-addsub.asm"
    ;;
  calc-3-muldiv)
    # Rung 3: integer '*'/'/' binding tighter than '+'/'-'.
    expected=$SRC_DIR/lang/calc/calc-3-muldiv.expected
    input=$SRC_DIR/lang/calc/calc-3-muldiv.input
    asm_files="-f $SRC_DIR/lang/calc/calc-3-muldiv.asm"
    ;;
  calc-4-parens)
    # Rung 4: parentheses for grouping (mutual recursion expr<->factor).
    expected=$SRC_DIR/lang/calc/calc-4-parens.expected
    input=$SRC_DIR/lang/calc/calc-4-parens.input
    asm_files="-f $SRC_DIR/lang/calc/calc-4-parens.asm"
    ;;
  calc-5-neg)
    # Rung 5: unary minus / negative integers.
    expected=$SRC_DIR/lang/calc/calc-5-neg.expected
    input=$SRC_DIR/lang/calc/calc-5-neg.input
    asm_files="-f $SRC_DIR/lang/calc/calc-5-neg.asm"
    ;;
  calc-6-float)
    # Rung 6: the FPU — doubles + decimal literals; '/' now yields decimals.
    expected=$SRC_DIR/lang/calc/calc-6-float.expected
    input=$SRC_DIR/lang/calc/calc-6-float.input
    asm_files="-f $SRC_DIR/lang/calc/calc-6-float.asm"
    ;;
  calc-sdt)
    expected=$SRC_DIR/lang/calc/calc-sdt.expected
    input=$SRC_DIR/lang/calc/calc-sdt.input
    asm_files="-f $SRC_DIR/print-double.asm \
               -f $SRC_DIR/lang/calc/calc-sdt.asm"
    ;;
  calc-tree)
    # Shares calc-sdt's golden + input: the AST-building version must produce
    # byte-identical output to the syntax-directed one.
    expected=$SRC_DIR/lang/calc/calc-sdt.expected
    input=$SRC_DIR/lang/calc/calc-sdt.input
    asm_files="-f $SRC_DIR/print-double.asm \
               -f $SRC_DIR/lang/calc/calc-tree.asm"
    ;;
  calc-eval)
    # I/O-separated calc: shares calc-sdt's golden (same behavior; pure eval(str) core).
    expected=$SRC_DIR/lang/calc/calc-sdt.expected
    input=$SRC_DIR/lang/calc/calc-sdt.input
    asm_files="-f $SRC_DIR/print-double.asm \
               -f $SRC_DIR/lang/calc/calc-eval.asm"
    ;;
  calc-eval-test)
    # Unit tests for the pure eval() core: a hardcoded battery, no stdin; the
    # golden pins "<expr> => <result>" per case.
    expected=$SRC_DIR/lang/calc/calc-eval-test.expected
    asm_files="-f $SRC_DIR/print-double.asm \
               -f $SRC_DIR/lang/calc/calc-eval-test.asm"
    ;;
  forth-*)
    # The Forth ladder (tasks/reference/forth-incremental-versions.md): one
    # .asm per rung and no C twin, so only the spim side runs, and it must
    # exit 0.  A rung without a .input file runs on empty stdin.
    expected=$SRC_DIR/lang/forth/$NAME.expected
    [ -f "$SRC_DIR/lang/forth/$NAME.input" ] && input=$SRC_DIR/lang/forth/$NAME.input
    asm_files="-f $SRC_DIR/lang/forth/$NAME.asm"
    asm_only=1
    ;;
  *)
    fail "unknown demo: $NAME"
    ;;
esac

[ -f "$expected" ] || fail "missing golden: $expected"

# --- Run the C side ---
# Demo executables install/build with a `spimulator-example-` prefix so the
# coreutil-named ones (cp, head, wc, …) don't shadow system tools on PATH.
# An asm-only demo has no C binary: skip this side, and expect exit 0.
if [ -n "$asm_only" ]; then
  c_status=0
else
  "$C_BIN_DIR/spimulator-example-$NAME" $args < "${input:-/dev/null}" > "$out_c" 2>&1
  c_status=$?
fi

# --- Run the asm side under spim ---
if [ -n "$spim_stderr_apart" ]; then
  $SPIM -exception_file "$EF" -noexplain -quiet $asm_files $args \
    < "${input:-/dev/null}" > "$out_asm" 2>/dev/null
  asm_status=$?
else
  $SPIM -exception_file "$EF" -noexplain -quiet $asm_files $args \
    < "${input:-/dev/null}" > "$out_asm" 2>&1
  asm_status=$?
fi

# --- Golden diff (C side) ---
if [ -z "$asm_only" ] && ! diff -q "$expected" "$out_c" > /dev/null; then
  fail "C stdout differs from golden ($expected); see diff:
$(diff "$expected" "$out_c" | head -10)"
fi

# --- Golden diff (asm side) ---
if ! diff -q "$expected" "$out_asm" > /dev/null; then
  fail "spim stdout differs from golden ($expected); see diff:
$(diff "$expected" "$out_asm" | head -10)"
fi

# --- Exit-status check: the pinned status, or else the C side's ---
if [ -n "$expected_status" ]; then
  [ -f "$expected_status" ] || fail "missing status golden: $expected_status"
  want=$(tr -d ' \t\n' < "$expected_status")
  [ -n "$asm_only" ] || [ "$c_status" = "$want" ] || fail "C exit was $c_status, expected $want"
  [ "$asm_status" = "$want" ] || fail "asm exit was $asm_status, expected $want"
else
  # The asm is the C demo's translation, so it must exit the same way; this
  # also catches a simulator that prints the right output and then crashes.
  [ "$asm_status" = "$c_status" ] || fail "asm exit was $asm_status, the C binary's was $c_status"
fi

echo "PASS: $NAME"
