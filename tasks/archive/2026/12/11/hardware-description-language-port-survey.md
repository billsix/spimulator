# Survey: hardware description languages for a MIPS port

**Created and completed:** 2026-12-11 (William Emerison Six <billsix@gmail.com> asked
for it and answered its questions; the agent did it in the overnight batch on branch
`software-alu-followups`).

## What was done

- **`tasks/reference/hardware-description-language-options.md`** compares eight options
  (Verilog/SystemVerilog, VHDL, Amaranth, MyHDL, Clash, Chisel, SpinalHDL, Bluespec) on
  simulator, Fedora packaging, route to an FPGA, how tests are written, closeness to the
  textbook diagrams, and learning curve. It recommends SystemVerilog with Icarus Verilog
  and Verilator, with Amaranth as the runner-up for Python tests and Clash for a Haskell
  reader, and sketches how a port would handle the system calls.
- **The top options were tried**: a one-bit full adder in SystemVerilog (run on Icarus
  Verilog 13.0 and Verilator 5.046), VHDL (GHDL 6.0) and Amaranth 0.5.10 (pip, in a
  scratch venv), each tested on all eight inputs; all passed, and Yosys 0.67 synthesized
  the SystemVerilog adder to five cells. The files were in
  `tasks/adhoc/hardware-description-language-port-survey/`, removed at archive.
- **Both sandboxes now install `ghdl`, `iverilog`, `verilator` and `yosys`**
  (github.com/billsix/runClaudeInContainer `entrypoint/01-install-base.sh` and
  github.com/billsix/runCrushInContainer `client/entrypoint/01-install-base.sh`, on each
  repo's `shadowing-and-ifdef-rules` branch). Amaranth is pip-only and is in neither.
- **Follow-on:** `tasks/hardware-alu-in-systemverilog.md` (proposed, two open
  questions).

## Decisions

- (William Emerison Six <billsix@gmail.com>, 2026-12-11) Simulation first; try the top
  two or three; install them permanently in both sandboxes.
- (The agent) Which to try: SystemVerilog and VHDL, the two languages of Harris &
  Harris's MIPS edition, plus Amaranth for the Python route. Clash, Chisel, SpinalHDL
  and Bluespec need a host-language toolchain Fedora does not package; MyHDL is packaged
  but overlaps Amaranth and has slowed.
- (The agent) The trial ran in the sandbox, with the packages installed there, not in
  this repo's image: the full adders are not spimulator code, and the decision's
  temporary `Dockerfile` addition would have been added and removed inside the task with
  no effect on the committed tree.
