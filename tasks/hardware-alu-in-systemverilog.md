# The software ALU in SystemVerilog, as the first step of a hardware port

**Status:** proposed — needs go-ahead

**Priority:** 6

**Difficulty:** 5

**Created:** 2026-12-11, by the agent, from the recommendation in
`tasks/reference/hardware-description-language-options.md`.

## BLUF

Write the 32-bit ALU of `src/alu.c` in SystemVerilog, one module per box (full adder,
one-bit ALU slice, ripple-carry ALU, shifter, multiplier, divider), simulated with
Icarus Verilog and Verilator, and tested against the cases in `tests/alu-check.c`. Done
= the modules pass those cases in both simulators, run from a `make` target in this
repo's image.

## Context

- Read first: `tasks/reference/hardware-description-language-options.md` (why
  SystemVerilog, how the tools are run) and
  `tasks/software-alu-closer-to-book-diagrams.md` (its answers decide how the C ALU is
  cut into boxes; the HDL should follow the same cut).
- The survey's full adder and testbench are in git history
  (`git log --all -- tasks/adhoc/hardware-description-language-port-survey`).
- The toolchains are in the sandboxes; this repo's image would need `iverilog` and
  `verilator` added to its `Dockerfile`, a permanent change that needs the maintainer's
  yes.

## Open questions

1. Add `iverilog` and `verilator` to this repo's image permanently, and an HDL test to
   the image build? The agent recommends yes, once the first module exists.
2. Where should the HDL live: a new top-level `hardware/` directory, or `port/verilog/`
   next to the other ports? The agent recommends `hardware/`: it is not a port of the C
   engine's behaviour in the sense `port/README.md` defines.
