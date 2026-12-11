#!/bin/bash
# Build and run the full adder in each toolchain the survey tried.
# Usage: bash run.sh (needs iverilog, verilator, ghdl; Amaranth in a venv: AMARANTH_PYTHON).
cd "$(dirname "$0")" || exit 1
work=$(mktemp -d)
status=0
echo "== Icarus Verilog"
iverilog -g2012 -o "$work/icarus" full_adder.sv full_adder_test.sv && vvp "$work/icarus" || status=1
echo "== Verilator"
verilator --binary -Wall -Wno-DECLFILENAME --top-module full_adder_test -Mdir "$work/verilator" full_adder.sv full_adder_test.sv > "$work/verilator.log" 2>&1 && "$work/verilator/Vfull_adder_test" || { tail -20 "$work/verilator.log"; status=1; }
echo "== GHDL"
(cd "$work" && ghdl -a --std=08 "$OLDPWD/full_adder.vhd" "$OLDPWD/full_adder_test.vhd" && ghdl -e --std=08 full_adder_test && ghdl -r --std=08 full_adder_test) || status=1
if [ -n "${AMARANTH_PYTHON:-}" ]; then
  echo "== Amaranth"
  "$AMARANTH_PYTHON" full_adder_amaranth.py || status=1
fi
rm -rf "$work"
exit $status
