# Hardware description languages for a MIPS port of spimulator

**Reference document**, from
`tasks/archive/2026/12/11/hardware-description-language-port-survey.md` (2026-12-11).
For a reader new to hardware design: which language could describe a MIPS processor that
runs spimulator's programs, what each costs to learn and run here, and which to start
with. Versions and packaging are as of 2026-12-11 on Fedora 45.

## Compared with what you know

A hardware description language (HDL) looks like a program but describes wires and gates
that all run at once. A simulator runs the description on a computer, the way spimulator
runs MIPS code; a synthesis tool turns it into a netlist of gates, and a place-and-route
tool fits that onto an FPGA board. `src/alu.c` is already close in spirit: each `alu_*`
function is a box of gates. The difference is that in C the gates run one after another,
and in an HDL they are all connected at once.

## Recommendation

**SystemVerilog, simulated with Icarus Verilog while learning and Verilator once the
design is large, tested with SystemVerilog testbenches.** Reasons:

- The textbooks: Harris & Harris, *Digital Design and Computer Architecture*, 2nd
  edition (2012, the MIPS edition) builds a MIPS single-cycle, multicycle and pipelined
  processor in SystemVerilog and VHDL side by side; Patterson & Hennessy's appendices
  use Verilog. A student can put the book's code next to this repo's.
- Everything runs from Fedora packages (`iverilog`, `verilator`), with no extra language
  runtime, and the same file goes to an FPGA through `yosys` and `nextpnr`, also
  packaged.
- It is the language most other material, tools and boards assume.

**Runner-up: Amaranth (Python)**, if the tests should be Python and the port should sit
next to spimulator's Python port; it is not in Fedora (pip), and its documentation and
textbook material are thinner. **For a Haskell reader: Clash**, the closest to "a
circuit is a function", but not in Fedora and not tried here.

## The options

| Option | Language it is | Simulator here | Fedora package | Route to an FPGA | Tests written in | Tried |
| -- | -- | -- | -- | -- | -- | -- |
| Verilog / SystemVerilog | its own | Icarus Verilog 13.0, Verilator 5.046 | `iverilog`, `verilator` | Yosys 0.67 + nextpnr (iCE40 via `icestorm`, ECP5 via Trellis) | SystemVerilog testbenches; Verilator also C++ | yes, both |
| VHDL | its own, Ada-like | GHDL 6.0 | `ghdl` | Yosys through its GHDL plugin (not packaged), or vendor tools | VHDL testbenches | yes |
| Amaranth | Python library | its own Python simulator | no (pip `amaranth` 0.5.10) | built-in build flow to Yosys + nextpnr for many boards | Python | yes |
| MyHDL | Python library | its own; converts to Verilog/VHDL | `python3-myhdl` 0.11 | through the converted Verilog | Python | no: Amaranth covers the Python route, and MyHDL's development has slowed |
| Clash | Haskell, compiled to Verilog/VHDL | GHC itself, then any Verilog simulator | no (Hackage `clash-ghc` 1.10.x) | through the generated Verilog | Haskell (QuickCheck) | no: needs a Haskell toolchain set up by hand |
| Chisel | Scala library | Verilator via its generated Verilog | no (needs a JVM and sbt/mill) | through the generated Verilog | Scala | no: the JVM toolchain is the heaviest here |
| SpinalHDL | Scala library | Verilator via its generated Verilog | no | through the generated Verilog | Scala | no, same reason as Chisel |
| Bluespec (BSV / BH) | its own, Haskell-derived | `bsc`'s Bluesim, or Verilator | no (open-source `bsc` from GitHub) | through the generated Verilog | Bluespec | no: not packaged, and little teaching material for MIPS |

Learning curve, roughly from a C and Python programmer's side: Amaranth (plain Python,
but its rules for what runs in hardware take getting used to) and Verilog are the
easiest starts; SystemVerilog adds types and testbench features on top of Verilog; VHDL
is more verbose and strictly typed; Clash, Chisel, SpinalHDL and Bluespec first need
their host language.

Closeness to textbook diagrams: Verilog, SystemVerilog and VHDL can be written one
module per box with named wires, as the books do (`full_adder.sv` reads like figure
A.5.2). The library languages build the same netlist from code that generates it, one
step further from the picture.

## What the trial found (2026-12-11)

The survey wrote a one-bit full adder in SystemVerilog, VHDL and Amaranth, each with a
test of all eight input combinations, and a `run.sh` that builds and runs them, in
`tasks/adhoc/hardware-description-language-port-survey/` (removed when the survey was
archived; `git log --all -- tasks/adhoc/hardware-description-language-port-survey` finds
them). All four simulators (Icarus, Verilator, GHDL, Amaranth) passed. Yosys synthesized
the SystemVerilog adder to five gate cells.

- Icarus Verilog needs `-g2012` for SystemVerilog; it compiles in a moment and is the
  friendliest first simulator.
- Verilator 5 builds a standalone simulator with `--binary`; `-Wall` lints the design
  (it wants one module per file named after it).
- GHDL needs three steps: analyse (`-a`), elaborate (`-e`), run (`-r`).
- Amaranth's testbench is an `async` Python function; the test reads like a pytest.

The sandboxes (github.com/billsix/runClaudeInContainer and
github.com/billsix/runCrushInContainer) now install `ghdl`, `iverilog`, `verilator` and
`yosys`, so these runs need no setup. Amaranth is a pip package and is not in either
image.

## How a port would handle the system calls

A processor in an HDL has no operating system to print or read files. The usual answer
in simulation is a testbench that watches for the `syscall` instruction (or a write to a
reserved memory address), does the I/O itself with `$write` / `$fgetc`, and writes the
result back into the registers, the way spimulator's `syscall.c` does. On an FPGA board
the same addresses would go to a UART. Either way, programs could come from spimulator's
own assembler, dumped as a memory image.

## The first step of a port

The 32-bit ALU in SystemVerilog, one module per box as in `src/alu.c`, tested against
the same cases as `tests/alu-check.c` (its hand-written edge cases, exported as a vector
file). After that, Harris & Harris's single-cycle MIPS datapath for the integer subset.
Proposed as `tasks/hardware-alu-in-systemverilog.md`.
