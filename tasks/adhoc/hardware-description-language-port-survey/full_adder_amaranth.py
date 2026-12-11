"""The one-bit full adder in Amaranth, tested on every input combination."""

from amaranth import Elaboratable, Module, Signal
from amaranth.sim import Simulator


class FullAdder(Elaboratable):
    """The one-bit full adder of Patterson & Hennessy, as gates."""

    def __init__(self) -> None:
        """Make the ports."""
        self.a: Signal = Signal()
        self.b: Signal = Signal()
        self.carry_in: Signal = Signal()
        self.sum: Signal = Signal()
        self.carry_out: Signal = Signal()

    def elaborate(self, platform: object) -> Module:  # noqa: ARG002 (Amaranth calls elaborate with a platform)
        """Wire the gates."""
        module: Module = Module()
        a_xor_b: Signal = Signal()
        module.d.comb += a_xor_b.eq(self.a ^ self.b)
        module.d.comb += self.sum.eq(a_xor_b ^ self.carry_in)
        module.d.comb += self.carry_out.eq(
            (self.a & self.b) | (self.a & self.carry_in) | (self.b & self.carry_in),
        )
        return module


def main() -> None:
    """Simulate every input combination."""
    adder: FullAdder = FullAdder()
    failures: list[int] = []

    async def bench(context) -> None:  # noqa: ANN001 (Amaranth's context type)
        inputs: int
        for inputs in range(8):
            context.set(adder.a, inputs >> 2 & 1)
            context.set(adder.b, inputs >> 1 & 1)
            context.set(adder.carry_in, inputs & 1)
            total: int = context.get(adder.carry_out) * 2 + context.get(adder.sum)
            if total != (inputs >> 2 & 1) + (inputs >> 1 & 1) + (inputs & 1):
                failures.append(inputs)

    simulator: Simulator = Simulator(adder)
    simulator.add_testbench(bench)
    simulator.run()
    print(f"full_adder: {len(failures)} failures")


if __name__ == "__main__":
    main()
