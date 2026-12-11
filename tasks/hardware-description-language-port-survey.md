# Survey: a hardware description language for a working port of spimulator

**Status:** proposed — questions answered; ready to start

**Priority:** 6

**Difficulty:** 4

**Created:** 2026-12-11 (William Emerison Six <billsix@gmail.com>).

## BLUF

Find which hardware description languages (HDLs) could describe a MIPS processor that
runs the programs spimulator runs, compare several, and recommend one, written for a
reader new to hardware design. The deliverable is a reference doc,
`tasks/reference/hardware-description-language-options.md`; any port is a later task.
Done = the doc compares at least five options on the criteria below, recommends one with
reasons, and names the first step of a port.

## Context

- The maintainer is new to HDLs (2026-12-11: "I don't know much about this").
- spimulator emulates the MIPS32 instruction set plus SPIM's system calls (console I/O,
  `sbrk`, files). A hardware port would implement the processor (likely the integer
  subset first) and either simulate the system calls or provide them some other way; how
  is one of the survey's findings.
- The software ALU (`src/alu.c`, built from gates per Patterson & Hennessy) is the
  nearest thing in this repo to a hardware description, and a natural first piece to
  port.

## Options to cover (at least)

Verilog and SystemVerilog (simulated with Verilator or Icarus Verilog), VHDL (GHDL),
Chisel (Scala), SpinalHDL (Scala), Amaranth (Python), Clash (Haskell), Bluespec, and
MyHDL (Python). Leave one out only with a reason.

## Criteria

Learning curve for a C and Python programmer; whether a free, open-source toolchain
simulates it (and runs in this repo's container on Fedora); whether it can target a real
FPGA board with an open toolchain (Yosys, nextpnr) and which boards; how tests are
written; how close its code looks to textbook diagrams; teaching material that uses it
for MIPS (Patterson & Hennessy, Harris & Harris); licences; how active the project is.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-11)

1. **Simulation first**, with a note for each option on its route to a real FPGA board.
2. **Try the top two or three**: install their toolchains and build a one-bit full adder
   in each. **Install them permanently in both sandboxes**, whether or not spimulator
   ends up using them: add each Fedora package to
   github.com/billsix/runClaudeInContainer `entrypoint/01-install-base.sh` and
   github.com/billsix/runCrushInContainer `client/entrypoint/01-install-base.sh` (each
   an alphabetical `dnf install` list), as a change on a branch in each of those repos.
   In spimulator's own image they are a temporary `Dockerfile` addition, removed when
   the survey is done.
