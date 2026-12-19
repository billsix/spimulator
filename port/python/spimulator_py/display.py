r"""Printing the machine: registers, memory and disassembly (display-utils.c).

These produce the REPL's ``print_all_regs`` and ``disasm`` output and the
``-dump`` files (text.asm, data.asm).

Example:
    The listing of a one-instruction program (the columns are separated by
    a tab, shown here as a space):

    >>> import io
    >>> from spimulator_py import spim_utils
    >>> spim_utils.initialize_world(None, False)
    >>> spim_utils._assemble(io.BytesIO(b"li $t0, 5\n"), "example.s")
    >>> listing: str = format_instructions(layout.TEXT_BOTTOM, memory.text_top)
    >>> print(listing.replace("\t", " "), end="")
    [0x00400000] 0x34080005  ori $t0, $r0, 5                 ; 1: li $t0, 5
"""

from . import console, machine, memory
from . import instruction as instruction_module
from . import memory_layout as layout
from . import registers as regs
from .cformat import c_format
from .registers import cpu

BYTES_PER_LINE: int = 16


def _hex(value: int) -> str:
    """value as eight hex digits (C ``%08x`` of a signed word).

    Example:
        >>> _hex(-1), _hex(0x400000)
        ('ffffffff', '00400000')
    """
    return f"{machine.u32(value):08x}"


def format_registers(
    general_purpose_registers_hex: bool,
    floating_point_register_hex: bool,
) -> str:
    """Every register, laid out as the C engine's print_all_regs does.

    Args:
        general_purpose_registers_hex: print the general registers in hex
            instead of decimal.
        floating_point_register_hex: print the FP registers as raw words
            instead of as numbers.

    Returns:
        str: 26 lines: the PC and CP0 registers, HI and LO, the 32 general
        registers in four columns, FIR and FCSR, the 16 doubles, and the 32
        singles.

    Example:
        >>> from spimulator_py import spim_utils
        >>> spim_utils.initialize_registers()
        >>> cpu.general_purpose_registers[8] = 4
        >>> lines: list[str] = format_registers(False, False).splitlines()
        >>> len(lines), lines[1]
        (26, ' Status  = 3000ff10   HI      = 00000000   LO      = 00000000')
        >>> lines[3][:34]
        'R0  (r0) = 0          R8  (t0) = 4'
        >>> format_registers(True, True).splitlines()[13][:45]
        'FP0 =00000000,00000000 FP8 =00000000,00000000'
        >>> cpu.general_purpose_registers[8] = 0
    """
    coprocessor_0: list[int] = cpu.coprocessor_registers[0]
    text: str = (
        f" PC      = {_hex(cpu.program_counter)}   EPC     = {_hex(coprocessor_0[regs.COPROCESSOR_0_EXCEPTION_PROGRAM_COUNTER])}  "
        f" Cause   = {_hex(coprocessor_0[regs.COPROCESSOR_0_CAUSE])}  "
        f" BadVAddr= {_hex(coprocessor_0[regs.COPROCESSOR_0_BAD_VIRTUAL_ADDRESS])}\n"
        f" Status  = {_hex(coprocessor_0[regs.COPROCESSOR_0_STATUS])}   HI      = {_hex(cpu.multiply_divide_high)}  "
        f" LO      = {_hex(cpu.multiply_divide_low)}\n"
        "\t\t\t\t General Registers\n"
    )

    def general(i: int) -> str:
        """One general register, decimal or hex."""
        name: str = regs.INTEGER_REGISTER_NAMES[i]
        value: str = (
            _hex(cpu.general_purpose_registers[i])
            if general_purpose_registers_hex
            else f"{cpu.general_purpose_registers[i]:<10d}"
        )
        return f"R{i:<2d} ({name:>2s}) = {value}"

    fill: str = "  " if general_purpose_registers_hex else " "
    for i in range(8):
        text += fill.join(general(i + 8 * column) for column in range(4)) + "\n"
    floating_point_control_registers: list[int] = cpu.coprocessor_registers[1]
    text += (
        f"\n FIR    = {_hex(floating_point_control_registers[regs.FLOATING_POINT_IMPLEMENTATION_REGISTER_NUMBER])}    FCSR    = {_hex(floating_point_control_registers[regs.FLOATING_POINT_CONTROL_STATUS_REGISTER_NUMBER])}   "
        "\t\t\t      Double Floating Point Registers\n"
    )

    def double(pair: int) -> str:
        """The double in FP register pair number pair (registers 2*pair, +1)."""
        low: int = cpu.floating_point_registers[2 * pair]
        high: int = cpu.floating_point_registers[2 * pair + 1]
        if floating_point_register_hex:
            return f"FP{2 * pair:<2d}={_hex(low)},{_hex(high)}"
        return f"FP{2 * pair:<2d} = " + c_format(
            "%#-13.6g",
            machine.words_double(low, high),
        )

    for i in range(4):
        text += " ".join(double(i + 4 * column) for column in range(4)) + "\n"
    text += "\t\t\t      Single Floating Point Registers\n"

    def single(register_number: int) -> str:
        """FP register reg as a float."""
        if floating_point_register_hex:
            return f"FP{register_number:<2d}={_hex(cpu.floating_point_registers[register_number])}"
        return f"FP{register_number:<2d} = " + c_format(
            "%#-13.6g",
            regs.floating_point_register_single(register_number),
        )

    for i in range(8):
        text += " ".join(single(i + 8 * column) for column in range(4)) + "\n"
    return text


def format_instructions(start: int, end: int) -> str:
    r"""The disassembly of every instruction in start..end.

    Args:
        start: the first address.
        end: the address after the last; empty words are skipped.

    Returns:
        str: one line per instruction, as
        ``instruction.format_an_instruction`` prints it.

    Example:
        >>> import io
        >>> from spimulator_py import spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> source: bytes = b"main:\taddiu $t0, $t0, -1\n\tj main\n"
        >>> spim_utils._assemble(io.BytesIO(source), "example.s")
        >>> listing: str = format_instructions(layout.TEXT_BOTTOM + 4, memory.text_top)
        >>> print(listing.replace("\t", " "), end="")
        [0x00400004] 0x08100000  j 0x00400000 [main]             ; 2:  j main
    """
    lines: list[str] = []
    for address in range(start, end, 4):
        instruction: instruction_module.Instruction | None = memory.read_instruction(
            address
        )
        if instruction is not None:
            lines.append(instruction_module.format_an_instruction(instruction, address))
    return "".join(lines)


def print_text_listing() -> None:
    """Print the user text segment's disassembly on stderr (REPL ``disasm``).

    With no instruction in the segment, prints ``No program loaded.``
    """
    text: str = format_instructions(layout.TEXT_BOTTOM, memory.text_top)
    if not text:
        console.message("No program loaded.\n")
        return
    console.message("\n\tUSER TEXT SEGMENT\n")
    console.message(text + "\n")


def format_data_segments() -> str:
    r"""The data, stack and kernel data segments (``-full_dump``).

    The stack is printed from $sp, rounded down to a word, to its top.

    Example:
        >>> from spimulator_py import spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> cpu.general_purpose_registers[29] = machine.s32(layout.STACK_TOP - 16)
        >>> memory.write_word(layout.STACK_TOP - 12, 7)
        >>> dump: list[str] = format_data_segments().replace("\t", " ").splitlines()
        >>> dump[:2]
        [' DATA', '[0x10000000]...[0x10040000] 0x00000000']
        >>> dump[3]
        ' STACK'
        >>> dump[4]
        '[0x7ffffff0]          0x00000000  0x00000007  0x00000000  0x00000000'
        >>> dump[6:]
        [' KERNEL DATA', '[0x90000000]...[0x90010000] 0x00000000']
    """
    return (
        "\tDATA\n"
        + format_memory(layout.DATA_BOTTOM, memory.data_top)
        + "\n\tSTACK\n"
        + format_memory(
            machine.u32(cpu.general_purpose_registers[29]) & ~3,
            layout.STACK_TOP,
        )
        + "\n\tKERNEL DATA\n"
        + format_memory(layout.KERNEL_DATA_BOTTOM, memory.kernel_data_top)
    )


def _partial_line(address: int) -> tuple[str, int]:
    r"""The words from address up to the next 16-byte boundary, on one line.

    Returns:
        tuple[str, int]: the line and the address after it; ``("", address)``
        when address is already on a boundary.

    Example:
        >>> memory.make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> memory.write_word(layout.DATA_BOTTOM + 8, 0x11223344)
        >>> _partial_line(layout.DATA_BOTTOM + 8)
        ('[0x10000008]\t\t        0x11223344  0x00000000\n', 268435472)
        >>> _partial_line(layout.DATA_BOTTOM + 16)
        ('', 268435472)
    """
    if address % BYTES_PER_LINE == 0:
        return "", address
    text: str = f"[0x{address:08x}]\t\t      "
    while address % BYTES_PER_LINE != 0:
        text += f"  0x{_hex(memory.read_word(address))}"
        address += 4
    return text + "\n", address


def format_memory(start: int, end: int) -> str:
    r"""Words start..end, four per line, a run of 4+ zero words as one line.

    Args:
        start: the first address, rounded up to a word.
        end: the address after the last.

    Example:
        >>> memory.make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> memory.write_word(layout.DATA_BOTTOM + 4, 0x11223344)
        >>> dump: str = format_memory(layout.DATA_BOTTOM, layout.DATA_BOTTOM + 48)
        >>> print(dump.replace("\t", " "), end="")
        [0x10000000]          0x00000000  0x11223344  0x00000000  0x00000000
        [0x10000010]...[0x10000030] 0x00000000
    """
    text: str
    address: int
    text, address = _partial_line((start + 3) & ~3)
    while address < end:
        zeros: int = 0
        while address + zeros * 4 < end and memory.read_word(address + zeros * 4) == 0:
            zeros += 1
        if zeros >= 4:
            text += f"[0x{address:08x}]...[0x{(address + zeros * 4) & 0xFFFFFFFF:08x}]\t0x00000000\n"
            address = (address + zeros * 4) & 0xFFFFFFFF
            line: str
            line, address = _partial_line(address)
            text += line
        else:
            text += f"[0x{address:08x}]\t\t      "
            while True:
                text += f"  0x{_hex(memory.read_word(address))}"
                address += 4
                if address % BYTES_PER_LINE == 0:
                    break
            text += "\n"
    return text
