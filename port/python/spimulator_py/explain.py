r"""Teaching mode: the machine's account of each instruction (the C engine's explain.c).

:func:`explain_before` runs just before an instruction executes and records
the state the narration needs afterwards (the registers, HI and LO, the PC,
and the memory a store is about to replace).  The rest of the module is what
the views (explain_views.py) read from it: the per-opcode machine prose, the
field box and the step-by-step decode, the instruction's category and the
letter modifiers of its mnemonic, the pseudo-instruction descriptions, and the
tab-completion suggestions.

The C engine's string literals are UTF-8 (an em dash, the box characters), and
text in this port is one character per byte, so each literal that holds a
non-ASCII character goes through :func:`utf8`.  A width in a format then
counts bytes, as C's does.

Example:
    >>> utf8("a — b") == "a \xe2\x80\x94 b"
    True
"""

import enum
from dataclasses import dataclass, field

from . import console, memory, opcodes, options
from . import instruction as instruction_module
from .explain_c import register_name
from .inst import Instruction
from .machine import M32
from .opcode_table import Tok
from .registers import GENERAL_PURPOSE_REGISTER_COUNT, VALUE_REGISTER_0, cpu


class Format(enum.Enum):
    """The layout an instruction's encoding has (C ``explain_format``)."""

    R = enum.auto()
    I = enum.auto()  # noqa: E741 (the MIPS manual's name for the layout)
    J = enum.auto()
    NONE = enum.auto()  # a nop, which has no drawing


def utf8(text: str) -> str:
    """Text as its UTF-8 bytes, one character per byte (the port's text form).

    Example:
        >>> len(utf8("→")), len("→")
        (3, 1)
    """
    return text.encode("utf-8").decode("latin-1")


# --- the snapshot ------------------------------------------------------------


@dataclass
class Snapshot:
    """The state explain_before records for explain_after (C ``explain_snapshot``).

    With delayed branches the delay-slot instruction runs (and is narrated)
    between a branch's explain_before and explain_after, so the executor
    saves the branch's snapshot around it and restores it before the branch
    is narrated.

    Attributes:
        registers: the general-purpose registers before the instruction.
        multiply_divide_high: HI before it.
        multiply_divide_low: LO before it.
        program_counter: the instruction's address.
        has_memory: a store recorded the memory it replaces.
        memory_address: that memory's address.
        memory_value: its value before the store.
    """

    registers: list[int] = field(
        default_factory=lambda: [0] * GENERAL_PURPOSE_REGISTER_COUNT,
    )
    multiply_divide_high: int = 0
    multiply_divide_low: int = 0
    program_counter: int = 0
    has_memory: bool = False
    memory_address: int = 0
    memory_value: int = 0


_snapshot: Snapshot = Snapshot()


def save_snapshot() -> Snapshot:
    """A copy of the state explain_before recorded."""
    return Snapshot(
        list(_snapshot.registers),
        _snapshot.multiply_divide_high,
        _snapshot.multiply_divide_low,
        _snapshot.program_counter,
        _snapshot.has_memory,
        _snapshot.memory_address,
        _snapshot.memory_value,
    )


def restore_snapshot(snapshot: Snapshot) -> None:
    """Make snapshot the recorded state again."""
    global _snapshot
    _snapshot = Snapshot(
        list(snapshot.registers),
        snapshot.multiply_divide_high,
        snapshot.multiply_divide_low,
        snapshot.program_counter,
        snapshot.has_memory,
        snapshot.memory_address,
        snapshot.memory_value,
    )


# --- tab-completion suggestions ----------------------------------------------

_MAX_SUGGESTIONS: int = 16
_suggestions: list[str] = []


def clear_suggestions() -> None:
    """Forget the commands the last step offered."""
    _suggestions.clear()


def add_suggestion(command: str) -> None:
    """Offer command to the REPL's tab completion for the step just shown."""
    if len(_suggestions) < _MAX_SUGGESTIONS:
        _suggestions.append(command)


def suggestions() -> list[str]:
    """The commands the most recent step's ``try`` section offered."""
    return list(_suggestions)


# --- memory as the narration reads it ----------------------------------------


def peek(address: int, width: int) -> int:
    """Memory as the narration reads it: width is 1, 2 or 4 bytes.

    Raises no exception and grows no segment; a location outside every
    segment reads as 0.  A byte or half is zero-extended.

    Raises:
        SystemExit: width is not 1, 2 or 4 (C's fatal_error).
    """
    match width:
        case 1:
            return memory.peek(address, 0x0) & 0xFF
        case 2:
            return memory.peek(address, 0x1) & 0xFFFF
        case 4:
            return memory.peek(address, 0x3)
        case _:
            raise console.fatal_error(f"explain_peek: width {width} is not 1, 2 or 4\n")


def explain_before(instruction: Instruction, address: int) -> None:
    """Record the state instruction is about to change.

    Nothing is printed here: every line the narration prints describes
    something that has already happened.

    Args:
        instruction: the instruction about to execute.
        address: its address.
    """
    global _snapshot
    clear_suggestions()
    registers: list[int] = cpu.general_purpose_registers
    snapshot: Snapshot = Snapshot(
        list(registers),
        cpu.multiply_divide_high,
        cpu.multiply_divide_low,
        address,
    )
    opcode: int = instruction.opcode
    if opcode in (Tok.SW_OPCODE, Tok.SH_OPCODE, Tok.SB_OPCODE, Tok.SC_OPCODE):
        snapshot.memory_address = (
            registers[instruction.source_register] + instruction.immediate
        ) & M32
        # Read what the store is about to replace, at the store's width.
        snapshot.memory_value = peek(
            snapshot.memory_address,
            1 if opcode == Tok.SB_OPCODE else 2 if opcode == Tok.SH_OPCODE else 4,
        )
        snapshot.has_memory = True
    elif opcode in (Tok.SWL_OPCODE, Tok.SWR_OPCODE):
        # These merge bytes into the aligned word holding the address, so that
        # word is the one to show before and after.
        snapshot.memory_address = (
            (registers[instruction.source_register] + instruction.immediate) & M32
        ) & ~0x3
        snapshot.memory_value = memory.peek(snapshot.memory_address, 0x3)
        snapshot.has_memory = True
    else:
        pass  # no other opcode's narration shows the memory it overwrote
    _snapshot = snapshot


# --- the per-opcode machine prose --------------------------------------------


def _substitute_field_registers(
    text: str,
    source_register: int,
    target_register: int,
    destination_register: int,
) -> str:
    """Text with ``$rs``, ``$rt`` and ``$rd`` replaced by the registers they are.

    A field passed as -1 is left as written.

    Example:
        >>> _substitute_field_registers("$rs + $rt, $rd, $rsx", 8, 9, -1)
        '$t0 + $t1, $rd, $rsx'
    """
    out: list[str] = []
    at: int = 0
    while at < len(text):
        follower: str = text[at + 3 : at + 4]
        if (
            text[at : at + 2] == "$r"
            and text[at + 2 : at + 3] in ("s", "t", "d")
            and text[at + 2 : at + 3] != ""
            and not (follower.isascii() and follower.isalnum())
            and follower != "_"
        ):
            number: int = {
                "s": source_register,
                "t": target_register,
                "d": destination_register,
            }[text[at + 2]]
            if 0 <= number < 32:
                out.append(f"${register_name(number)}")
                at += 3
                continue
        out.append(text[at])
        at += 1
    return "".join(out)[:511]


_WHAT_IT_DID: str = "  What it did:\n"


def _r3_arithmetic(instruction: Instruction, label: str, text: str) -> str:
    """Add, Subtract, ...: an R-type with three registers."""
    operation: str = _substitute_field_registers(
        text,
        instruction.source_register,
        instruction.target_register,
        instruction.destination_register,
    )
    return _WHAT_IT_DID + utf8(
        f"    {label} — {operation}; the result was placed in "
        f"${register_name(instruction.destination_register)}.\n",
    )


def _i2_arithmetic(instruction: Instruction, label: str, text: str) -> str:
    """Add Immediate, ...: an I-type with two registers and an immediate."""
    operation: str = _substitute_field_registers(
        text,
        instruction.source_register,
        instruction.target_register,
        -1,
    )
    return _WHAT_IT_DID + utf8(
        f"    {label} — {operation}; the result was placed in "
        f"${register_name(instruction.target_register)}.\n",
    )


def _shift(instruction: Instruction, label: str, text: str) -> str:
    """A shift by the shamt field."""
    operation: str = _substitute_field_registers(
        text,
        -1,
        instruction.target_register,
        instruction.destination_register,
    )
    amount: int = instruction.shift_amount
    return _WHAT_IT_DID + utf8(
        f"    {label} — {operation} by {amount} bit{'' if amount == 1 else 's'}; "
        f"the result was placed in ${register_name(instruction.destination_register)}.\n",
    )


def _effective_address(instruction: Instruction) -> tuple[int, int, int]:
    """A load or store's base register, offset, and effective address.

    The base is read from the snapshot: the value the instruction used.
    """
    base: int = instruction.source_register
    offset: int = instruction.immediate
    return base, offset, (_snapshot.registers[base] + offset) & M32


def _say_effective_address(instruction: Instruction) -> str:
    """The sum that gives a load or store's address, as one line."""
    base: int
    offset: int
    address: int
    base, offset, address = _effective_address(instruction)
    sign: str = "-" if offset < 0 else "+"
    return (
        f"    Effective address = ${register_name(base)} {sign} {abs(offset)}  =  "
        f"0x{_snapshot.registers[base] & M32:08x} {sign} {abs(offset)}  =  "
        f"0x{address:08x}.\n"
    )


def _load(instruction: Instruction, label: str, text: str) -> str:
    """A load of a word, half or byte."""
    return (
        _WHAT_IT_DID
        + utf8(
            f"    {label} — read {text} from memory at the effective address; "
            f"placed the result in ${register_name(instruction.target_register)}.\n",
        )
        + _say_effective_address(instruction)
    )


def _store(instruction: Instruction, label: str, text: str) -> str:
    """A store of a word, half or byte."""
    return (
        _WHAT_IT_DID
        + utf8(
            f"    {label} — wrote {text} from "
            f"${register_name(instruction.target_register)} into memory at the "
            "effective address.\n",
        )
        + _say_effective_address(instruction)
    )


def _load_unaligned(instruction: Instruction, label: str, text: str) -> str:
    """lwl, lwr: merge some bytes of a word into a register."""
    return (
        _WHAT_IT_DID
        + utf8(
            f"    {label} — merged {text} into "
            f"${register_name(instruction.target_register)}; preserved the other "
            "bytes already there.\n",
        )
        + _say_effective_address(instruction)
        + "    Typically paired with the matching opcode to assemble a full word "
        "from a potentially-misaligned address.\n"
    )


def _store_unaligned(instruction: Instruction, label: str, text: str) -> str:
    """swl, swr: write some bytes of a register into a word."""
    return (
        _WHAT_IT_DID
        + utf8(
            f"    {label} — wrote {text} from "
            f"${register_name(instruction.target_register)} into the word containing "
            "the effective address; preserved the other bytes of that word.\n",
        )
        + _say_effective_address(instruction)
        + "    Typically paired with the matching opcode to store a full word to a "
        "potentially-misaligned address.\n"
    )


def _load_linked(instruction: Instruction) -> str:
    """ll: a plain word load in single-threaded spim."""
    return (
        _WHAT_IT_DID
        + utf8(
            "    Load Linked — read a 32-bit word from memory at the effective "
            f"address; placed the result in ${register_name(instruction.target_register)}.\n",
        )
        + _say_effective_address(instruction)
        + "    On real multiprocessor MIPS, ll also tags a link register so a "
        "subsequent sc can detect intervening writes.  In spim's single-threaded "
        "model, ll is just a plain word load.\n"
    )


def _store_conditional(instruction: Instruction) -> str:
    """sc: always stores, and leaves $rt alone, in spim."""
    target: str = register_name(instruction.target_register)
    return (
        _WHAT_IT_DID
        + utf8(
            f"    Store Conditional — wrote the 32-bit value from ${target} into "
            "memory at the effective address.\n",
        )
        + _say_effective_address(instruction)
        + "    On real multiprocessor MIPS, sc only succeeds if no intervening "
        "write happened since the matching ll, and writes 1 (success) or 0 "
        f"(failure) to ${target}.  In spim, sc always succeeds and does NOT update "
        f"${target}.\n"
    )


def _load_floating_point(instruction: Instruction, label: str, width: int) -> str:
    """lwc1, ldc1: coprocessor-1 loads."""
    target: int = instruction.target_register
    text: str = _WHAT_IT_DID
    if width == 4:
        text += utf8(
            f"    {label} — read 4 bytes from memory at the effective address; "
            f"placed the result in FP register $f{target}.\n",
        )
    else:
        text += utf8(
            f"    {label} — read 8 bytes from memory at the effective address; "
            f"placed them in the FP register pair $f{target} / $f{target + 1}.\n",
        )
    text += _say_effective_address(instruction)
    if width == 8:
        text += (
            "    ldc1 in spim requires 4-byte alignment; real MIPS requires 8-byte "
            "alignment.\n"
        )
    return text


def _store_floating_point(instruction: Instruction, label: str, width: int) -> str:
    """swc1, sdc1: coprocessor-1 stores."""
    target: int = instruction.target_register
    text: str = _WHAT_IT_DID
    if width == 4:
        text += utf8(
            f"    {label} — wrote 4 bytes from FP register $f{target} into memory "
            "at the effective address.\n",
        )
    else:
        text += utf8(
            f"    {label} — wrote 8 bytes from the FP register pair $f{target} / "
            f"$f{target + 1} into memory at the effective address.\n",
        )
    text += _say_effective_address(instruction)
    if width == 8:
        text += (
            "    sdc1 in spim requires 4-byte alignment; real MIPS requires 8-byte "
            "alignment.\n"
        )
    return text


def _branch_target(instruction: Instruction) -> int:
    """The address a taken branch goes to, as the executor computes it."""
    target: int = (_snapshot.program_counter + (instruction.immediate << 2)) & M32
    return (target + 4) & M32 if options.delayed_branches else target


def _jump_target(instruction: Instruction) -> int:
    """The address a j or jal goes to: the PC's top four bits, then target << 2."""
    return ((_snapshot.program_counter & 0xF0000000) | (instruction.target << 2)) & M32


def _branch_two_registers(
    instruction: Instruction,
    label: str,
    symbol: str,
    taken: bool,
) -> str:
    """beq, bne: compare two registers."""
    source: int = instruction.source_register
    target: int = instruction.target_register
    return utf8(
        "  What it did:\n"
        f"    {label} — would transfer to 0x{_branch_target(instruction):08x} if "
        f"(${register_name(source)} {symbol} ${register_name(target)}).\n"
        "  Comparison:\n"
        f"    {_snapshot.registers[source]} {symbol} {_snapshot.registers[target]}  →  "
        f"{'true' if taken else 'false'}  →  branch was "
        f"{'taken' if taken else 'NOT taken'}\n",
    )


def _branch_one_register(
    instruction: Instruction,
    label: str,
    symbol: str,
    taken: bool,
) -> str:
    """bgez, bgtz, blez, bltz: compare a register with 0."""
    source: int = instruction.source_register
    return utf8(
        "  What it did:\n"
        f"    {label} — would transfer to 0x{_branch_target(instruction):08x} if "
        f"(${register_name(source)} {symbol} 0).\n"
        "  Comparison:\n"
        f"    {_snapshot.registers[source]} {symbol} 0  →  "
        f"{'true' if taken else 'false'}  →  branch was "
        f"{'taken' if taken else 'NOT taken'}\n",
    )


def _syscall() -> str:
    """The system call: the call number is the $v0 the step began with."""
    text: str = (
        "  What it did:\n"
        "    System Call — invoked the kernel.  The call number was in $v0;\n"
        "    arguments were in $a0..$a3 (and $f12 for floats).\n"
    )
    v0: int = _snapshot.registers[VALUE_REGISTER_0]
    match v0:
        case 1:
            text += (
                "    $v0 = 1  →  print_int: printed the integer in $a0.\n"
                "  Output:\n"
                "    Wrote the integer to the console.\n"
            )
        case 4:
            text += (
                "    $v0 = 4  →  print_string: printed the null-terminated\n"
                "    string whose address was in $a0.\n"
                "  Output:\n"
                "    Wrote the string to the console.\n"
            )
        case 5:
            text += (
                "    $v0 = 5  →  read_int: read an integer from the console\n"
                "    and returned it in $v0.\n"
            )
        case 8:
            text += (
                "    $v0 = 8  →  read_string: read a string into the buffer\n"
                "    at $a0, up to $a1 bytes.\n"
            )
        case 10:
            text += "    $v0 = 10 →  exit: halted the program.\n"
        case 11:
            text += (
                "    $v0 = 11 →  print_char: printed the byte in $a0 as a character.\n"
                "  Output:\n"
                "    Wrote one character to the console.\n"
            )
        case _:
            text += f"    $v0 = {v0} (no detailed explanation for this syscall yet).\n"
    return utf8(text)


_HAZARD_BARRIER: str = (
    "    The `.hb` (hazard barrier) form also waits until earlier\n"
    "    changes to processor state have taken effect; spim has no\n"
    "    such hazards, so it runs this as the plain jump.\n"
)

# The R-type and I-type opcodes with a fixed label and operation text.
_R3: dict[int, tuple[str, str]] = {
    Tok.ADD_OPCODE: ("Add", "computed $rs + $rt as a signed sum; trapped on overflow"),
    Tok.ADDU_OPCODE: ("Add Unsigned", "computed $rs + $rt with no overflow trap"),
    Tok.SUB_OPCODE: (
        "Subtract",
        "computed $rs - $rt as a signed difference; trapped on overflow",
    ),
    Tok.SUBU_OPCODE: ("Subtract Unsigned", "computed $rs - $rt with no overflow trap"),
    Tok.AND_OPCODE: ("Bitwise AND", "computed the bitwise AND of $rs and $rt"),
    Tok.OR_OPCODE: ("Bitwise OR", "computed the bitwise OR of $rs and $rt"),
    Tok.XOR_OPCODE: ("Bitwise XOR", "computed the bitwise XOR of $rs and $rt"),
    Tok.NOR_OPCODE: ("Bitwise NOR", "computed NOT($rs OR $rt)"),
    Tok.SLT_OPCODE: (
        "Set on Less Than (signed)",
        "set the destination to 1 if $rs < $rt (signed), else 0",
    ),
    Tok.SLTU_OPCODE: (
        "Set on Less Than (unsigned)",
        "set the destination to 1 if $rs < $rt (unsigned), else 0",
    ),
    Tok.MUL_OPCODE: ("Multiply (MIPS32)", "computed the low 32 bits of $rs * $rt"),
}
_I2: dict[int, tuple[str, str]] = {
    Tok.ADDI_OPCODE: ("Add Immediate", "computed $rs + immediate; trapped on overflow"),
    Tok.ADDIU_OPCODE: (
        "Add Immediate Unsigned",
        "computed $rs + sign-extended immediate, no overflow trap",
    ),
    Tok.ANDI_OPCODE: ("AND Immediate", "computed $rs AND zero-extended immediate"),
    Tok.ORI_OPCODE: ("OR Immediate", "computed $rs OR zero-extended immediate"),
    Tok.XORI_OPCODE: ("XOR Immediate", "computed $rs XOR zero-extended immediate"),
    Tok.SLTI_OPCODE: (
        "Set Less Than Immediate (signed)",
        "set destination to 1 if $rs < imm (signed)",
    ),
    Tok.SLTIU_OPCODE: (
        "Set Less Than Immediate (unsigned)",
        "set destination to 1 if $rs < imm (unsigned)",
    ),
}
_LOADS: dict[int, tuple[str, str]] = {
    Tok.LW_OPCODE: ("Load Word", "a 32-bit word"),
    Tok.LB_OPCODE: ("Load Byte (signed)", "one byte, sign-extended"),
    Tok.LBU_OPCODE: ("Load Byte Unsigned", "one byte, zero-extended"),
    Tok.LH_OPCODE: ("Load Halfword (signed)", "16 bits, sign-extended"),
    Tok.LHU_OPCODE: ("Load Halfword Unsigned", "16 bits, zero-extended"),
}
_STORES: dict[int, tuple[str, str]] = {
    Tok.SW_OPCODE: ("Store Word", "the 32-bit value"),
    Tok.SB_OPCODE: ("Store Byte", "the low 8 bits"),
    Tok.SH_OPCODE: ("Store Halfword", "the low 16 bits"),
}


def machine_prose(instruction: Instruction) -> str:
    """The per-opcode prose for the instruction just run.

    The ``What it did:`` heading and the sentences under it, as the C engine
    writes them to message_out (the machine view shows them in its
    ``machine`` section).  Inputs are read from the snapshot.

    Args:
        instruction: the instruction just run.

    Returns:
        str: the prose, one character per byte.
    """
    opcode: int = instruction.opcode
    source: int = instruction.source_register
    target: int = instruction.target_register
    destination: int = instruction.destination_register
    before: list[int] = _snapshot.registers
    if opcode in _R3:
        return _r3_arithmetic(instruction, *_R3[opcode])
    elif opcode in _I2:
        return _i2_arithmetic(instruction, *_I2[opcode])
    elif opcode in _LOADS:
        return _load(instruction, *_LOADS[opcode])
    elif opcode in _STORES:
        return _store(instruction, *_STORES[opcode])
    match opcode:
        case Tok.LUI_OPCODE:
            return _WHAT_IT_DID + utf8(
                "    Load Upper Immediate — placed the 16-bit immediate into the\n"
                f"    upper 16 bits of ${register_name(target)}, zeroing the lower 16. "
                "Often paired with\n"
                "    `ori` to construct a full 32-bit constant.\n",
            )
        case Tok.SLL_OPCODE:
            if destination == 0 and target == 0 and instruction.shift_amount == 0:
                return _WHAT_IT_DID + utf8(
                    "    No Operation. The processor took one cycle and did nothing.\n"
                    "    (Encoded as `sll $0, $0, 0` — a shift of $zero with no "
                    "destination.)\n",
                )
            return _shift(
                instruction,
                "Shift Left Logical",
                "shifted $rt left, filling with 0",
            )
        case Tok.SRL_OPCODE:
            return _shift(
                instruction,
                "Shift Right Logical",
                "shifted $rt right, filling with 0",
            )
        case Tok.SRA_OPCODE:
            return _shift(
                instruction,
                "Shift Right Arithmetic",
                "shifted $rt right, filling with the sign bit",
            )
        case Tok.LWL_OPCODE:
            return _load_unaligned(
                instruction,
                "Load Word Left",
                "the high bytes of the addressed word",
            )
        case Tok.LWR_OPCODE:
            return _load_unaligned(
                instruction,
                "Load Word Right",
                "the low bytes of the addressed word",
            )
        case Tok.SWL_OPCODE:
            return _store_unaligned(
                instruction, "Store Word Left", "the high bytes of $rt"
            )
        case Tok.SWR_OPCODE:
            return _store_unaligned(
                instruction, "Store Word Right", "the low bytes of $rt"
            )
        case Tok.LL_OPCODE:
            return _load_linked(instruction)
        case Tok.SC_OPCODE:
            return _store_conditional(instruction)
        case Tok.LWC1_OPCODE:
            return _load_floating_point(instruction, "Load Word Coprocessor 1", 4)
        case Tok.LDC1_OPCODE:
            return _load_floating_point(instruction, "Load Double Coprocessor 1", 8)
        case Tok.SWC1_OPCODE:
            return _store_floating_point(instruction, "Store Word Coprocessor 1", 4)
        case Tok.SDC1_OPCODE:
            return _store_floating_point(instruction, "Store Double Coprocessor 1", 8)
        case Tok.BEQ_OPCODE:
            return _branch_two_registers(
                instruction,
                "Branch if Equal",
                "==",
                before[source] == before[target],
            )
        case Tok.BNE_OPCODE:
            return _branch_two_registers(
                instruction,
                "Branch if Not Equal",
                "!=",
                before[source] != before[target],
            )
        case Tok.BGEZ_OPCODE:
            return _branch_one_register(
                instruction,
                "Branch if Greater or Equal Zero",
                ">=",
                before[source] >= 0,
            )
        case Tok.BGTZ_OPCODE:
            return _branch_one_register(
                instruction,
                "Branch if Greater Than Zero",
                ">",
                before[source] > 0,
            )
        case Tok.BLEZ_OPCODE:
            return _branch_one_register(
                instruction,
                "Branch if Less or Equal Zero",
                "<=",
                before[source] <= 0,
            )
        case Tok.BLTZ_OPCODE:
            return _branch_one_register(
                instruction,
                "Branch if Less Than Zero",
                "<",
                before[source] < 0,
            )
        case Tok.J_OPCODE:
            return _WHAT_IT_DID + utf8(
                "    Jump — jumped unconditionally to "
                f"0x{_jump_target(instruction):08x}.\n",
            )
        case Tok.JAL_OPCODE:
            return _WHAT_IT_DID + utf8(
                "    Jump and Link — saved the return address into $ra,\n"
                f"    then jumped to 0x{_jump_target(instruction):08x}.\n"
                "    (Standard subroutine call: $ra holds the return address.)\n",
            )
        case Tok.JR_OPCODE | Tok.JR_HB_OPCODE:
            return (
                _WHAT_IT_DID
                + utf8(
                    "    Jump Register — jumped to the address held in "
                    f"${register_name(source)}.\n"
                    "    (Used to return from a subroutine when $rs == $ra.)\n"
                    f"    Destination = 0x{before[source] & M32:08x}.\n",
                )
                + (_HAZARD_BARRIER if opcode == Tok.JR_HB_OPCODE else "")
            )
        case Tok.JALR_OPCODE | Tok.JALR_HB_OPCODE:
            return (
                _WHAT_IT_DID
                + utf8(
                    "    Jump and Link Register — saved the return address into "
                    f"${register_name(destination)},\n    then jumped to the address "
                    f"in ${register_name(source)} (0x{before[source] & M32:08x}).\n",
                )
                + (_HAZARD_BARRIER if opcode == Tok.JALR_HB_OPCODE else "")
            )
        case Tok.MFHI_OPCODE:
            return _WHAT_IT_DID + utf8(
                "    Move From HI — copied the special HI register into "
                f"${register_name(destination)}.\n"
                "    HI holds the high half of a multiplication, or the remainder "
                "of a division.\n",
            )
        case Tok.MFLO_OPCODE:
            return _WHAT_IT_DID + utf8(
                "    Move From LO — copied the special LO register into "
                f"${register_name(destination)}.\n"
                "    LO holds the low half of a multiplication, or the quotient of "
                "a division.\n",
            )
        case Tok.MULT_OPCODE:
            return _WHAT_IT_DID + utf8(
                f"    Multiply (signed) — computed ${register_name(source)} * "
                f"${register_name(target)} as a 64-bit result.\n"
                "    The high 32 bits went to HI; the low 32 bits went to LO.\n"
                "    Use mfhi / mflo to retrieve them.\n",
            )
        case Tok.DIV_OPCODE:
            return _WHAT_IT_DID + utf8(
                f"    Divide (signed) — computed ${register_name(source)} / "
                f"${register_name(target)}.\n"
                "    Quotient went to LO; remainder went to HI.\n",
            )
        case Tok.MULTU_OPCODE:
            return _WHAT_IT_DID + utf8(
                f"    Multiply Unsigned — computed ${register_name(source)} * "
                f"${register_name(target)} as a 64-bit unsigned result.\n"
                "    The high 32 bits went to HI; the low 32 bits went to LO.\n"
                "    Use mfhi / mflo to retrieve them. No overflow trap.\n",
            )
        case Tok.DIVU_OPCODE:
            return _WHAT_IT_DID + utf8(
                f"    Divide Unsigned — computed ${register_name(source)} / "
                f"${register_name(target)}, treating both operands as unsigned.\n"
                "    Quotient went to LO; remainder went to HI.\n",
            )
        case Tok.SYSCALL_OPCODE:
            return _syscall()
        case _:
            return utf8(
                "  (no detailed explanation for this opcode yet — see the "
                "disassembly above)\n",
            )


# --- the field box and the decode frames -------------------------------------


def _bits(value: int, high: int, low: int) -> str:
    """The bits high down to low of value, most significant first.

    Example:
        >>> _bits(0b1011, 3, 0), _bits(0x80000000, 31, 30)
        ('1011', '10')
    """
    return "".join(
        "1" if value & (1 << bit) else "0" for bit in range(high, low - 1, -1)
    )


def _immediate_not_sign_extended(primary: int) -> bool:
    """True for andi, ori, xori and lui, whose immediate is not sign-extended."""
    return primary in (0x0C, 0x0D, 0x0E, 0x0F)


def _hex_binary_table(encoding: int) -> str:
    """The encoding as eight nibbles: a hex row over a binary row."""
    nibbles: list[int] = [(encoding >> (28 - 4 * i)) & 0xF for i in range(8)]
    return utf8(
        "    ┌─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┐\n"
        "    │ hex │" + "".join(f"  {nibble:x}  │" for nibble in nibbles) + "\n"
        "    ├─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┤\n"
        "    │ bin │" + "".join(f"{nibble:04b} │" for nibble in nibbles) + "\n"
        "    └─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┘\n",
    )


def _group_name(opcode: int) -> str:
    """The name of the R-type group whose primary opcode is opcode."""
    match opcode:
        case 0x00:
            return "SPECIAL"
        case 0x1C:
            return "SPECIAL2"
        case 0x1F:
            return "SPECIAL3"
        case _:
            return "?"


def _r_layout(encoding: int, mnemonic: str) -> str:
    """The field box of an R-type instruction."""
    opcode: int = (encoding >> 26) & 0x3F
    function_field: int = encoding & 0x3F
    return (
        f"  Bit layout (R-type, encoding 0x{encoding:08x}):\n"
        + _hex_binary_table(encoding)
        + utf8(
            "     31    26 25  21 20  16 15  11 10   6 5     0\n"
            "    ┌────────┬───────┬───────┬───────┬───────┬────────┐\n"
            "    │ %s │ %s │ %s │ %s │ %s │ %s │\n"
            "    └────────┴───────┴───────┴───────┴───────┴────────┘\n"
            "      opcode    rs      rt      rd     shamt    funct\n"
            "       = %-2d   = $%-4s = $%-4s = $%-4s   = %-2d    = 0x%02x\n"
            "    -> opcode=0x%02x (%s) tells the CPU to look at funct;\n"
            "       funct=0x%02x selects the `%s` instruction.\n",
        )
        % (
            _bits(encoding, 31, 26),
            _bits(encoding, 25, 21),
            _bits(encoding, 20, 16),
            _bits(encoding, 15, 11),
            _bits(encoding, 10, 6),
            _bits(encoding, 5, 0),
            opcode,
            register_name((encoding >> 21) & 0x1F),
            register_name((encoding >> 16) & 0x1F),
            register_name((encoding >> 11) & 0x1F),
            (encoding >> 6) & 0x1F,
            function_field,
            opcode,
            _group_name(opcode),
            function_field,
            mnemonic,
        )
    )


def _immediate_value(encoding: int, opcode: int) -> int:
    """The 16-bit immediate as the instruction reads it: zero- or sign-extended."""
    unsigned: int = encoding & 0xFFFF
    if _immediate_not_sign_extended(opcode):
        return unsigned
    return unsigned - 0x10000 if unsigned & 0x8000 else unsigned


def _i_layout(encoding: int, mnemonic: str) -> str:
    """The field box of an I-type instruction."""
    opcode: int = (encoding >> 26) & 0x3F
    return (
        f"  Bit layout (I-type, encoding 0x{encoding:08x}):\n"
        + _hex_binary_table(encoding)
        + utf8(
            "     31    26 25  21 20  16 15                 0\n"
            "    ┌────────┬───────┬───────┬──────────────────┐\n"
            "    │ %s │ %s │ %s │ %s │\n"
            "    └────────┴───────┴───────┴──────────────────┘\n"
            "      opcode    rs      rt        immediate (16-bit)\n"
            "      = 0x%02x  = $%-4s = $%-4s   = %d  (%s) / 0x%04x\n"
            "    -> opcode=0x%02x selects the `%s` instruction.\n",
        )
        % (
            _bits(encoding, 31, 26),
            _bits(encoding, 25, 21),
            _bits(encoding, 20, 16),
            _bits(encoding, 15, 0),
            opcode,
            register_name((encoding >> 21) & 0x1F),
            register_name((encoding >> 16) & 0x1F),
            _immediate_value(encoding, opcode),
            "unsigned" if _immediate_not_sign_extended(opcode) else "signed",
            encoding & 0xFFFF,
            opcode,
            mnemonic,
        )
    )


def _j_layout(encoding: int, mnemonic: str) -> str:
    """The field box of a J-type instruction."""
    opcode: int = (encoding >> 26) & 0x3F
    target: int = encoding & 0x03FFFFFF
    return (
        f"  Bit layout (J-type, encoding 0x{encoding:08x}):\n"
        + _hex_binary_table(encoding)
        + utf8(
            "     31    26 25                          0\n"
            "    ┌────────┬────────────────────────────┐\n"
            "    │ %s │ %s │\n"
            "    └────────┴────────────────────────────┘\n"
            "      opcode         target (26-bit word index)\n"
            "      = 0x%02x  = 0x%07x  ->  jump addr = (PC[31:28] | target<<2) = 0x%08x\n"
            "    -> opcode=0x%02x selects the `%s` instruction.\n",
        )
        % (
            _bits(encoding, 31, 26),
            _bits(encoding, 25, 0),
            opcode,
            target,
            ((_snapshot.program_counter & 0xF0000000) | (target << 2)) & M32,
            opcode,
            mnemonic,
        )
    )


def _encoding_of(instruction: Instruction) -> int:
    """The instruction's 32-bit word, unsigned."""
    return instruction_module.instruction_encode(instruction) & M32


def write_bit_layout(instruction: Instruction | None) -> None:
    """Write the field box of instruction to stderr (C ``explain_write_bit_layout``).

    A nop encodes as 0, which carries no signal of its own, so it has none.
    """
    if instruction is None:
        return
    encoding: int = _encoding_of(instruction)
    if encoding == 0:
        return
    mnemonic: str = opcodes.name_of(instruction.opcode)
    match (encoding >> 26) & 0x3F:
        case 0x00 | 0x1C | 0x1F:
            console.message(_r_layout(encoding, mnemonic))
        case 0x02 | 0x03:
            console.message(_j_layout(encoding, mnemonic))
        case _:
            # Every other primary opcode is I-type.
            console.message(_i_layout(encoding, mnemonic))


def _r_field_roles(encoding: int) -> str:
    """What an R-type instruction's register fields do, with ``$rs`` and so on."""
    opcode: int = (encoding >> 26) & 0x3F
    if opcode == 0x1C:  # SPECIAL2
        return _special2_field_roles(encoding)
    elif opcode != 0x00:
        return ""
    match encoding & 0x3F:
        case 0x00 | 0x02 | 0x03:  # sll, srl, sra; a 1 in rs makes srl a rotate
            return (
                "rt ($rt) is read, rd ($rd) is the destination, and shamt is how many places to shift. rs is not used."
                if (encoding >> 21) & 0x1F == 0
                else "rt ($rt) is read, rd ($rd) is the destination, and shamt is how many places to rotate."
            )
        case 0x04 | 0x06 | 0x07:  # sllv, srlv, srav
            return "rt ($rt) is the value to shift, rs ($rs) is how many places, and rd ($rd) is the destination."
        case 0x08:  # jr
            return "rs ($rs) holds the address to jump to. rt and rd are not used."
        case 0x09:  # jalr
            return "rs ($rs) holds the address to jump to, and rd ($rd) receives the return address."
        case 0x0C | 0x0D | 0x0F:  # syscall, break, sync
            return "rs, rt and rd are not used: this instruction names no register."
        case 0x10 | 0x12:  # mfhi, mflo
            return "rd ($rd) is the destination. rs and rt are not used."
        case 0x11 | 0x13:  # mthi, mtlo
            return "rs ($rs) is read. rt and rd are not used."
        case 0x18 | 0x19 | 0x1A | 0x1B:  # mult, multu, div, divu
            return "rs ($rs) and rt ($rt) are read. rd is not used: the result goes to HI and LO."
        case (
            0x0A
            | 0x0B
            | 0x20
            | 0x21
            | 0x22
            | 0x23
            | 0x24
            | 0x25
            | 0x26
            | 0x27
            | 0x2A
            | 0x2B
        ):  # movz, movn, add to nor, slt, sltu
            return "rs ($rs) and rt ($rt) are read, and rd ($rd) is the destination."
        case 0x30 | 0x31 | 0x32 | 0x33 | 0x34 | 0x36:  # the register traps, tge to tne
            return "rs ($rs) and rt ($rt) are compared. rd is not used."
        case _:
            return ""


def _special2_field_roles(encoding: int) -> str:
    """The same for the SPECIAL2 group."""
    match encoding & 0x3F:
        case 0x02:  # mul
            return "rs ($rs) and rt ($rt) are read, and rd ($rd) is the destination."
        case 0x00 | 0x01 | 0x04 | 0x05:  # madd, maddu, msub, msubu
            return "rs ($rs) and rt ($rt) are read. rd is not used: the result goes to HI and LO."
        case 0x20 | 0x21:  # clz, clo
            return "rs ($rs) is read, and rd ($rd) is the destination."
        case _:
            return ""


def _i_field_roles(encoding: int) -> str:
    """The same for an I-type instruction."""
    match (encoding >> 26) & 0x3F:
        case 0x01:  # REGIMM: a branch, or with bit 3 of rt set a trap
            return (
                "rs ($rs) is compared with 0. rt does not name a register here: it says which branch this is."
                if (encoding >> 16) & 0x08 == 0
                else "rs ($rs) is compared with the immediate. rt does not name a register here: it says which trap this is."
            )
        case 0x04 | 0x05 | 0x14 | 0x15:  # beq, bne, beql, bnel
            return "rs ($rs) and rt ($rt) are compared, so both are read. The immediate is the distance to the label, in instructions."
        case 0x06 | 0x07 | 0x16 | 0x17:  # blez, bgtz, blezl, bgtzl
            return "rs ($rs) is compared with 0. rt is not used. The immediate is the distance to the label, in instructions."
        case 0x08 | 0x09 | 0x0A | 0x0B | 0x0C | 0x0D | 0x0E:  # addi to xori
            return "rs ($rs) is read, and rt ($rt) is the destination."
        case 0x0F:  # lui
            return "rt ($rt) is the destination. rs is not used."
        case 0x10 | 0x11 | 0x12:  # the coprocessors
            return "rs does not name a register here: it says which coprocessor operation this is."
        case 0x20 | 0x21 | 0x22 | 0x23 | 0x24 | 0x25 | 0x26 | 0x30:  # lb to lwr, ll
            return "rs ($rs) holds the base address, and rt ($rt) is the destination: the register loaded."
        case 0x28 | 0x29 | 0x2A | 0x2B | 0x2E:  # sb to swr
            return "rs ($rs) holds the base address, and rt ($rt) is read: the register stored."
        case 0x38:  # sc
            return "rs ($rs) holds the base address. rt ($rt) is stored, then receives 1 or 0 for whether the store happened."
        case 0x31 | 0x35:  # lwc1, ldc1
            return "rs ($rs) holds the base address. rt is the number of a floating-point register here: the one loaded."
        case 0x39 | 0x3D:  # swc1, sdc1
            return "rs ($rs) holds the base address. rt is the number of a floating-point register here: the one stored."
        case _:
            return ""


def field_roles(instruction: Instruction) -> tuple[Format, str]:
    """The layout of instruction's encoding, and what its register fields do.

    A nop, which has no drawing, has the format NONE (C ``explain_field_roles``).
    """
    encoding: int = _encoding_of(instruction)
    if encoding == 0:
        return Format.NONE, ""
    layout: Format = Format.I
    text: str
    match (encoding >> 26) & 0x3F:
        case 0x00 | 0x1C | 0x1F:
            layout = Format.R
            text = _r_field_roles(encoding)
        case 0x02 | 0x03:
            layout = Format.J
            text = ""
        case _:
            text = _i_field_roles(encoding)
    return layout, _substitute_field_registers(
        text,
        (encoding >> 21) & 0x1F,
        (encoding >> 16) & 0x1F,
        (encoding >> 11) & 0x1F,
    )[:255]


# Placeholders for an undecoded field, as wide as the field's bits.
_UNKNOWN5: str = "  ?  "
_UNKNOWN6: str = "  ?   "
_UNKNOWN16: str = "       ?        "
_UNKNOWN26: str = "            ?             "

# The SPECIAL group's funct values, and the REGIMM group's rt values.
_SPECIAL_FUNCTION_NAMES: dict[int, str] = {
    0x00: "sll",
    0x02: "srl",
    0x03: "sra",
    0x04: "sllv",
    0x06: "srlv",
    0x07: "srav",
    0x08: "jr",
    0x09: "jalr",
    0x0A: "movz",
    0x0B: "movn",
    0x0C: "syscall",
    0x0D: "break",
    0x10: "mfhi",
    0x11: "mthi",
    0x12: "mflo",
    0x13: "mtlo",
    0x18: "mult",
    0x19: "multu",
    0x1A: "div",
    0x1B: "divu",
    0x20: "add",
    0x21: "addu",
    0x22: "sub",
    0x23: "subu",
    0x24: "and",
    0x25: "or",
    0x26: "xor",
    0x27: "nor",
    0x2A: "slt",
    0x2B: "sltu",
}
_REGISTER_IMMEDIATE_NAMES: dict[int, str] = {
    0x00: "bltz",
    0x01: "bgez",
    0x10: "bltzal",
    0x11: "bgezal",
}


def _r_decode_step(encoding: int, step: int, mnemonic: str, group: str) -> str:
    """One frame of an R-type instruction's decode."""
    opcode: int = (encoding >> 26) & 0x3F
    function_field: int = encoding & 0x3F
    known: bool = step >= 3
    text: str = utf8(
        {
            1: "  Step 1 — start with the opcode.\n",
            2: "  Step 2 — read funct (bits [5:0]).\n",
            3: "  Step 3 — read the remaining R-type fields.\n",
        }[step],
    )
    text += utf8(
        "  ┌────────┬───────┬───────┬───────┬───────┬────────┐\n"
        "  │ %s │ %s │ %s │ %s │ %s │ %s │\n"
        "  └────────┴───────┴───────┴───────┴───────┴────────┘\n",
    ) % (
        _bits(encoding, 31, 26),
        _bits(encoding, 25, 21) if known else _UNKNOWN5,
        _bits(encoding, 20, 16) if known else _UNKNOWN5,
        _bits(encoding, 15, 11) if known else _UNKNOWN5,
        _bits(encoding, 10, 6) if known else _UNKNOWN5,
        _bits(encoding, 5, 0) if step >= 2 else _UNKNOWN6,
    )
    text += "   opcode    {:<7s} {:<7s} {:<7s} {:<7s} {}\n".format(
        "rs" if known else "?",
        "rt" if known else "?",
        "rd" if known else "?",
        "shamt" if known else "?",
        "funct" if step >= 2 else "?",
    )
    if step == 1:
        text += f"   = 0x{opcode:02x}\n"
    elif step == 2:
        text += (
            f"   = 0x{opcode:02x}                                       "
            f"= 0x{function_field:02x}\n"
        )
    else:
        text += f"   = 0x{opcode:02x}    = ${register_name((encoding >> 21) & 0x1F):<5s} = ${register_name((encoding >> 16) & 0x1F):<5s} = ${register_name((encoding >> 11) & 0x1F):<5s} = {(encoding >> 6) & 0x1F:<5d} = 0x{function_field:02x}\n"
        if mnemonic not in ("sll", "srl", "sra"):
            text += f"                                     (unused for {mnemonic})\n"
    if step == 1:
        text += utf8(
            f"  Opcode 0x{opcode:02x} is the {group} group. The CPU can't decide the\n"
            "  operation from the opcode alone — read the funct field next.\n",
        )
    elif step == 2:
        name: str = (
            _SPECIAL_FUNCTION_NAMES.get(function_field, mnemonic)
            if opcode == 0x00
            else mnemonic
        )
        text += utf8(
            f"  In the {group} table, funct=0x{function_field:02x} is `{name}`. "
            "Now we know\n"
            f"  this is R-type {name}, so the remaining fields are rs, rt, rd,\n"
            "  shamt — read them in turn.\n",
        )
    else:
        pass  # step 3 has no paragraph after its field table
    return text


def _i_decode_step(encoding: int, step: int, mnemonic: str) -> str:
    """One frame of an I-type instruction's decode."""
    opcode: int = (encoding >> 26) & 0x3F
    unsigned_immediate: bool = _immediate_not_sign_extended(opcode)
    known: bool = step >= 2
    text: str = utf8(
        {
            1: "  Step 1 — start with the opcode.\n",
            2: "  Step 2 — read the remaining I-type fields.\n",
        }[step],
    )
    text += utf8(
        "  ┌────────┬───────┬───────┬──────────────────┐\n"
        "  │ %s │ %s │ %s │ %s │\n"
        "  └────────┴───────┴───────┴──────────────────┘\n",
    ) % (
        _bits(encoding, 31, 26),
        _bits(encoding, 25, 21) if known else _UNKNOWN5,
        _bits(encoding, 20, 16) if known else _UNKNOWN5,
        _bits(encoding, 15, 0) if known else _UNKNOWN16,
    )
    immediate_label: str = (
        "imm (16-bit, unsigned)" if unsigned_immediate else "imm (16-bit, signed)"
    )
    text += "   opcode    {:<7s} {:<7s} {}\n".format(
        "rs" if known else "?",
        "rt" if known else "?",
        immediate_label if known else "?",
    )
    if step == 1:
        text += f"   = 0x{opcode:02x}\n"
        text += (
            f"  Opcode 0x{opcode:02x} in the primary table is `{mnemonic}`. This is an\n"
            "  I-type instruction; the rest of the word is rs, rt, and\n"
            f"  a 16-bit {'unsigned' if unsigned_immediate else 'signed'} immediate.\n"
        )
    else:
        text += f"   = 0x{opcode:02x}    = ${register_name((encoding >> 21) & 0x1F):<5s} = ${register_name((encoding >> 16) & 0x1F):<5s} = {_immediate_value(encoding, opcode):d}  (0x{encoding & 0xFFFF:04x})\n"
    return text


def _j_decode_step(encoding: int, step: int, mnemonic: str) -> str:
    """One frame of a J-type instruction's decode."""
    opcode: int = (encoding >> 26) & 0x3F
    target: int = encoding & 0x03FFFFFF
    text: str = utf8(
        {
            1: "  Step 1 — start with the opcode.\n",
            2: "  Step 2 — read the target field.\n",
        }[step],
    )
    text += utf8(
        "  ┌────────┬────────────────────────────┐\n"
        "  │ %s │ %s │\n"
        "  └────────┴────────────────────────────┘\n",
    ) % (
        _bits(encoding, 31, 26),
        _bits(encoding, 25, 0) if step >= 2 else _UNKNOWN26,
    )
    text += "   opcode    %s\n" % ("target (26-bit word index)" if step >= 2 else "?")
    if step == 1:
        text += f"   = 0x{opcode:02x}\n"
        text += utf8(
            f"  Opcode 0x{opcode:02x} in the primary table is `{mnemonic}`. J-type —\n"
            "  one big target field below.\n",
        )
    else:
        address: int = ((_snapshot.program_counter & 0xF0000000) | (target << 2)) & M32
        text += (
            f"   = 0x{opcode:02x}    = 0x{target:07x}\n"
            "             -> actual address = (PC[31:28] | target<<2)\n"
            f"                                = 0x{address:08x}\n"
        )
    return text


def _register_immediate_decode_step(encoding: int, step: int, mnemonic: str) -> str:
    """One frame of a REGIMM instruction's decode (bltz, bgez, ...)."""
    opcode: int = (encoding >> 26) & 0x3F
    target_register: int = (encoding >> 16) & 0x1F
    selector_name: str = _REGISTER_IMMEDIATE_NAMES.get(target_register, mnemonic)
    text: str = utf8(
        {
            1: "  Step 1 — start with the opcode.\n",
            2: "  Step 2 — read rt-as-selector (bits [20:16]).\n",
            3: "  Step 3 — read the rs and offset fields.\n",
        }[step],
    )
    text += utf8(
        "  ┌────────┬───────┬───────┬──────────────────┐\n"
        "  │ %s │ %s │ %s │ %s │\n"
        "  └────────┴───────┴───────┴──────────────────┘\n",
    ) % (
        _bits(encoding, 31, 26),
        _bits(encoding, 25, 21) if step >= 3 else _UNKNOWN5,
        _bits(encoding, 20, 16) if step >= 2 else _UNKNOWN5,
        _bits(encoding, 15, 0) if step >= 3 else _UNKNOWN16,
    )
    text += "   opcode    {:<7s} {:<7s} {}\n".format(
        "rs" if step >= 3 else "?",
        "rt-sel" if step >= 2 else "?",
        "offset (signed)" if step >= 3 else "?",
    )
    if step == 1:
        text += f"   = 0x{opcode:02x}\n"
        text += utf8(
            f"  Opcode 0x{opcode:02x} is the REGIMM group. Like SPECIAL, but the\n"
            "  selector is in the rt field — not funct. Read rt next.\n",
        )
    elif step == 2:
        text += f"   = 0x{opcode:02x}            = {selector_name}\n"
        text += (
            f"  In the REGIMM table, rt=0x{target_register:02x} is `{selector_name}`. "
            "This is I-type\n"
            "  with a register tested against zero and a 16-bit branch\n"
            "  displacement.\n"
        )
    else:
        unsigned: int = encoding & 0xFFFF
        text += (
            "   = 0x{:02x}    = ${:<5s} = {:<6s} = {:d}  (target = {} + (offset<<2))\n"
        ).format(
            opcode,
            register_name((encoding >> 21) & 0x1F),
            selector_name,
            unsigned - 0x10000 if unsigned & 0x8000 else unsigned,
            "PC+4" if options.delayed_branches else "PC",
        )
    return text


def write_decoding_steps(instruction: Instruction | None) -> None:
    """Write the step-by-step decode of instruction to stderr.

    The field box redrawn frame by frame as the decoder resolves the word.
    A nop encodes as 0 and has none.
    """
    if instruction is None:
        return
    encoding: int = _encoding_of(instruction)
    if encoding == 0:
        return
    mnemonic: str = opcodes.name_of(instruction.opcode)
    opcode: int = (encoding >> 26) & 0x3F
    frames: list[str]
    match opcode:
        case 0x00 | 0x1C | 0x1F:
            frames = [
                _r_decode_step(encoding, step, mnemonic, _group_name(opcode))
                for step in (1, 2, 3)
            ]
        case 0x01:
            frames = [
                _register_immediate_decode_step(encoding, step, mnemonic)
                for step in (1, 2, 3)
            ]
        case 0x02 | 0x03:
            frames = [_j_decode_step(encoding, step, mnemonic) for step in (1, 2)]
        case _:
            # Every other primary opcode is I-type.
            frames = [_i_decode_step(encoding, step, mnemonic) for step in (1, 2)]
    console.message(
        f"  Decoding 0x{encoding:08x} step by step:\n"
        + _hex_binary_table(encoding)
        + "\n"
        + "\n".join(frames),
    )


# --- categories and modifiers ------------------------------------------------

_ARITHMETIC: str = "Arithmetic"
_LOGICAL: str = "Logical"
_DATA_TRANSFER: str = "Data transfer"
_CONDITION_BRANCH: str = "Conditional branch"
_UNCONDITIONAL_JUMP: str = "Unconditional jump"
_COMPARISON: str = "Comparison"
_CONSTANT: str = "Constant"
_SYSTEM: str = "System / coprocessor"

# What defines each family, in one conceptual sentence.
_CATEGORY_DESCRIPTIONS: dict[str, str] = {
    _ARITHMETIC: utf8("Integer math on registers. (COD §2.2.)"),
    _LOGICAL: utf8("Bitwise operations and shifts. (COD §2.6.)"),
    _DATA_TRANSFER: utf8(
        "Move data between registers and memory.  MIPS is\n"
        "    load/store — math never operates on memory directly.\n"
        "    (COD §2.3, §2.9.)",
    ),
    _CONDITION_BRANCH: utf8(
        "Test a condition; if true, transfer PC to a labeled target.\n    (COD §2.7.)",
    ),
    _UNCONDITIONAL_JUMP: utf8(
        "Transfer PC unconditionally — no condition test. (COD §2.8.)",
    ),
    _COMPARISON: utf8(
        "Compare two values and set a register to 1 or 0; a following\n"
        "    beq/bne branches on the result. (COD §2.7.)",
    ),
    _CONSTANT: utf8(
        "Build a constant in a register, with no memory access: `lui`\n"
        "    sets the upper 16 bits, `ori` the lower 16. (COD §2.10.)",
    ),
    _SYSTEM: "Operating-system services and miscellaneous control.",
}

# The modifiers: (letter, description).
_UNSIGNED_ARITHMETIC: tuple[str, str] = (
    "`u`",
    "no overflow trap: the `u` form wraps around on overflow,\n"
    "          where the plain (no-`u`) form traps.  Despite the\n"
    "          name the operands are not treated as unsigned.",
)
_ZERO_EXTEND: tuple[str, str] = (
    "`u`",
    "unsigned: zero-extend the loaded value to 32 bits. The\n"
    "          plain (no-`u`) load sign-extends instead.",
)
_UNSIGNED_COMPARE: tuple[str, str] = (
    "`u`",
    "unsigned: compare the operands as unsigned numbers.  The\n"
    "          plain (no-`u`) form compares them as signed.",
)
_IMMEDIATE: tuple[str, str] = (
    "`i`",
    "immediate form: one operand is a 16-bit constant baked\n"
    "          into the instruction word, not a register. Lets\n"
    "          small constants be supplied without a separate\n"
    "          load.",
)
_VARIABLE_SHIFT: tuple[str, str] = (
    "`v`",
    "variable shift: the shift count comes from a register\n"
    "          (rs), not the 5-bit `shamt` field. Allows the\n"
    "          count to be computed at runtime.",
)
_AND_LINK: tuple[str, str] = (
    "`al`",
    "and link: save the return address (PC+4, or PC+8 with\n"
    "          delayed branches) into $ra. Turns the\n"
    "          branch/jump into a subroutine call.",
)
_LIKELY: tuple[str, str] = (
    "`l`",
    "likely: if the branch is not taken, the instruction in the\n"
    '          delay slot is NOT executed ("nullified").  The\n'
    "          plain (no-`l`) branch always executes the delay\n"
    "          slot regardless of the branch outcome.  Used by\n"
    "          compilers to fill the delay slot more aggressively.",
)
_WORD: tuple[str, str] = (
    "`w`",
    utf8(
        "word width: the load/store transfers 32 bits — one full\n"
        "          register's worth.  MIPS is word-aligned, so the\n"
        "          effective address must be a multiple of 4.",
    ),
)
_HALFWORD: tuple[str, str] = (
    "`h`",
    "halfword width: the load/store transfers 16 bits.  The\n"
    "          effective address must be a multiple of 2.",
)
_BYTE: tuple[str, str] = (
    "`b`",
    utf8(
        "byte width: the load/store transfers 8 bits — the smallest\n"
        "          addressable unit on MIPS.  No alignment\n"
        "          requirement.",
    ),
)

_CLASSIFICATION: dict[int, tuple[str, list[tuple[str, str]]]] = {
    Tok.ADD_OPCODE: (_ARITHMETIC, []),
    Tok.SUB_OPCODE: (_ARITHMETIC, []),
    Tok.MUL_OPCODE: (_ARITHMETIC, []),
    Tok.MULT_OPCODE: (_ARITHMETIC, []),
    Tok.DIV_OPCODE: (_ARITHMETIC, []),
    Tok.MFHI_OPCODE: (_ARITHMETIC, []),
    Tok.MFLO_OPCODE: (_ARITHMETIC, []),
    Tok.ADDU_OPCODE: (_ARITHMETIC, [_UNSIGNED_ARITHMETIC]),
    Tok.SUBU_OPCODE: (_ARITHMETIC, [_UNSIGNED_ARITHMETIC]),
    Tok.MULTU_OPCODE: (_ARITHMETIC, [_UNSIGNED_ARITHMETIC]),
    Tok.DIVU_OPCODE: (_ARITHMETIC, [_UNSIGNED_ARITHMETIC]),
    Tok.ADDI_OPCODE: (_ARITHMETIC, [_IMMEDIATE]),
    Tok.ADDIU_OPCODE: (_ARITHMETIC, [_IMMEDIATE, _UNSIGNED_ARITHMETIC]),
    Tok.AND_OPCODE: (_LOGICAL, []),
    Tok.OR_OPCODE: (_LOGICAL, []),
    Tok.XOR_OPCODE: (_LOGICAL, []),
    Tok.NOR_OPCODE: (_LOGICAL, []),
    Tok.SLL_OPCODE: (_LOGICAL, []),
    Tok.SRL_OPCODE: (_LOGICAL, []),
    Tok.SRA_OPCODE: (_LOGICAL, []),
    Tok.ANDI_OPCODE: (_LOGICAL, [_IMMEDIATE]),
    Tok.ORI_OPCODE: (_LOGICAL, [_IMMEDIATE]),
    Tok.XORI_OPCODE: (_LOGICAL, [_IMMEDIATE]),
    Tok.SLLV_OPCODE: (_LOGICAL, [_VARIABLE_SHIFT]),
    Tok.SRLV_OPCODE: (_LOGICAL, [_VARIABLE_SHIFT]),
    Tok.SRAV_OPCODE: (_LOGICAL, [_VARIABLE_SHIFT]),
    Tok.LW_OPCODE: (_DATA_TRANSFER, [_WORD]),
    Tok.LH_OPCODE: (_DATA_TRANSFER, [_HALFWORD]),
    Tok.LHU_OPCODE: (_DATA_TRANSFER, [_HALFWORD, _ZERO_EXTEND]),
    Tok.LB_OPCODE: (_DATA_TRANSFER, [_BYTE]),
    Tok.LBU_OPCODE: (_DATA_TRANSFER, [_BYTE, _ZERO_EXTEND]),
    Tok.SW_OPCODE: (_DATA_TRANSFER, [_WORD]),
    Tok.SH_OPCODE: (_DATA_TRANSFER, [_HALFWORD]),
    Tok.SB_OPCODE: (_DATA_TRANSFER, [_BYTE]),
    Tok.LUI_OPCODE: (_CONSTANT, []),
    Tok.BEQ_OPCODE: (_CONDITION_BRANCH, []),
    Tok.BNE_OPCODE: (_CONDITION_BRANCH, []),
    Tok.BGEZ_OPCODE: (_CONDITION_BRANCH, []),
    Tok.BGTZ_OPCODE: (_CONDITION_BRANCH, []),
    Tok.BLEZ_OPCODE: (_CONDITION_BRANCH, []),
    Tok.BLTZ_OPCODE: (_CONDITION_BRANCH, []),
    Tok.SLT_OPCODE: (_COMPARISON, []),
    Tok.SLTU_OPCODE: (_COMPARISON, [_UNSIGNED_COMPARE]),
    Tok.SLTI_OPCODE: (_COMPARISON, [_IMMEDIATE]),
    Tok.SLTIU_OPCODE: (_COMPARISON, [_IMMEDIATE, _UNSIGNED_COMPARE]),
    Tok.BGEZAL_OPCODE: (_CONDITION_BRANCH, [_AND_LINK]),
    Tok.BLTZAL_OPCODE: (_CONDITION_BRANCH, [_AND_LINK]),
    Tok.BEQL_OPCODE: (_CONDITION_BRANCH, [_LIKELY]),
    Tok.BNEL_OPCODE: (_CONDITION_BRANCH, [_LIKELY]),
    Tok.BGEZL_OPCODE: (_CONDITION_BRANCH, [_LIKELY]),
    Tok.BGTZL_OPCODE: (_CONDITION_BRANCH, [_LIKELY]),
    Tok.BLEZL_OPCODE: (_CONDITION_BRANCH, [_LIKELY]),
    Tok.BLTZL_OPCODE: (_CONDITION_BRANCH, [_LIKELY]),
    Tok.BGEZALL_OPCODE: (_CONDITION_BRANCH, [_AND_LINK, _LIKELY]),
    Tok.BLTZALL_OPCODE: (_CONDITION_BRANCH, [_AND_LINK, _LIKELY]),
    Tok.J_OPCODE: (_UNCONDITIONAL_JUMP, []),
    Tok.JR_OPCODE: (_UNCONDITIONAL_JUMP, []),
    Tok.JR_HB_OPCODE: (_UNCONDITIONAL_JUMP, []),
    Tok.JAL_OPCODE: (_UNCONDITIONAL_JUMP, [_AND_LINK]),
    Tok.JALR_OPCODE: (_UNCONDITIONAL_JUMP, [_AND_LINK]),
    Tok.JALR_HB_OPCODE: (_UNCONDITIONAL_JUMP, [_AND_LINK]),
    Tok.SYSCALL_OPCODE: (_SYSTEM, []),
}


def _classification(
    instruction: Instruction,
    expansion_of: str | None,
) -> tuple[str | None, list[tuple[str, str]]]:
    """Instruction's category and the modifiers of its mnemonic.

    Args:
        instruction: the instruction.
        expansion_of: the mnemonic of the source line it was expanded from.
    """
    if expansion_of == "nop":
        # A nop does nothing; the shift it is encoded as is not the point.
        return None, []
    elif expansion_of in ("li", "la") and instruction.opcode in (
        Tok.LUI_OPCODE,
        Tok.ORI_OPCODE,
    ):
        # The lui/ori of an li or la builds a constant (an address is one).
        return _CONSTANT, []
    else:
        found: tuple[str, list[tuple[str, str]]] | None = _CLASSIFICATION.get(
            instruction.opcode,
        )
        return (found[0], found[1]) if found is not None else (None, [])


def category(
    instruction: Instruction, expansion_of: str | None
) -> tuple[str, str] | None:
    """Instruction's category and its one-paragraph description, or None.

    Args:
        instruction: the instruction.
        expansion_of: the mnemonic of the source line it was expanded from.
    """
    name: str | None = _classification(instruction, expansion_of)[0]
    return (name, _CATEGORY_DESCRIPTIONS[name]) if name is not None else None


def modifiers(
    instruction: Instruction, expansion_of: str | None
) -> list[tuple[str, str]]:
    """The letter modifiers of instruction's mnemonic: (letter, description).

    Args:
        instruction: the instruction.
        expansion_of: the mnemonic of the source line it was expanded from.
    """
    return _classification(instruction, expansion_of)[1]


# --- the pseudo-instructions -------------------------------------------------

_PSEUDO_DESCRIPTIONS: dict[str, str] = {
    name: utf8(text)
    for name, text in {
        "abs": "Absolute Value — set $rd to |$rs|. Multi-instruction expansion using\n"
        "    arithmetic-shift / xor / sub to avoid a conditional branch.",
        "b": "Branch — unconditional jump to a label. Encoded as `bgez $0, label`\n"
        "    ($0 is never negative, so the branch is always taken).",
        "bal": "Branch-and-Link — unconditional call to a label, saving the return\n"
        "    address in $ra. Encoded as `bgezal $0, label`.",
        "beqz": "Branch if Equal to Zero — branch if $rs == 0. Encoded as\n"
        "    `beq $rs, $0, label`.",
        "bnez": "Branch if Not Equal to Zero — branch if $rs != 0. Encoded as\n"
        "    `bne $rs, $0, label`.",
        "bge": "Branch if Greater or Equal (signed) — branch if $rs >= $rt. Expands\n"
        "    to `slt $at, $rs, $rt` + `beq $at, $0, label` (with an immediate,\n"
        "    `slti $at, $rs, imm` + `beq`).",
        "bgeu": "Branch if Greater or Equal (unsigned) — branch if $rs >= $rt "
        "unsigned.\n"
        "    Expands to `sltu $at, $rs, $rt` + `beq $at, $0, label`.",
        "bgt": "Branch if Greater Than (signed) — branch if $rs > $rt. Expands to\n"
        "    `slt $at, $rt, $rs` + `bne $at, $0, label` (with an immediate,\n"
        "    `slti $at, $rs, imm+1` + `beq $at, $0, label`).",
        "bgtu": "Branch if Greater Than (unsigned) — branch if $rs > $rt unsigned.\n"
        "    Expands to `sltu $at, $rt, $rs` + `bne $at, $0, label`.",
        "ble": "Branch if Less or Equal (signed) — branch if $rs <= $rt. Expands to\n"
        "    `slt $at, $rt, $rs` + `beq $at, $0, label` (with an immediate,\n"
        "    `slti $at, $rs, imm+1` + `bne $at, $0, label`).",
        "bleu": "Branch if Less or Equal (unsigned) — branch if $rs <= $rt unsigned.\n"
        "    Expands to `sltu $at, $rt, $rs` + `beq $at, $0, label`.",
        "blt": "Branch if Less Than (signed) — branch if $rs < $rt. Expands to\n"
        "    `slt $at, $rs, $rt` + `bne $at, $0, label` (with an immediate,\n"
        "    `slti $at, $rs, imm` + `bne`).",
        "bltu": "Branch if Less Than (unsigned) — branch if $rs < $rt unsigned.\n"
        "    Expands to `sltu $at, $rs, $rt` + `bne $at, $0, label`.",
        "la": "Load Address — set $rd to the 32-bit address of a label. Expands to\n"
        "    `lui $rd, hi(addr)` + `ori $rd, $rd, lo(addr)`, or just the `lui`\n"
        "    when the low 16 bits are 0; `la $rd, N($rs)` is `addi $rd, $rs, N`.",
        "ld": "Load Doubleword — load 64 bits into a register pair. Expands to two\n"
        "    `lw` instructions covering offsets 0 and 4.",
        "li": "Load Immediate — set $rd to a 32-bit constant. One that fits in 16\n"
        "    unsigned bits is one `ori $rd, $0, imm`; any other expands to `lui`\n"
        "    + `ori`, or just the `lui` when the low 16 bits are 0.",
        "move": "Move — copy $rs into $rd. Encoded as `addu $rd, $0, $rs` "
        "(adding $zero\n"
        "    is the simplest way to copy a register).",
        "mulo": "Multiply with Overflow check — signed multiply that traps on "
        "overflow.\n"
        "    Expands to `mult` plus an overflow check plus `mflo`.",
        "mulou": "Multiply Unsigned with Overflow check — unsigned variant of `mulo`.",
        "neg": "Negate (signed; traps on overflow) — set $rd = -$rs. Encoded as\n"
        "    `sub $rd, $0, $rs`.",
        "negu": "Negate Unsigned — set $rd = -$rs with no overflow trap. Encoded as\n"
        "    `subu $rd, $0, $rs`.",
        "nop": "No Operation — do nothing for one cycle. Encoded as `sll $0, $0, 0`\n"
        "    (a shift writing to $zero, which is hardwired to 0 and discards\n"
        "    the result).",
        "not": "Bitwise NOT — set $rd to the one's complement of $rs. Encoded as\n"
        "    `nor $rd, $rs, $0` (NOR with $zero is logical NOT).",
        "rem": "Signed Remainder — set $rd = $rs % $rt. Expands to a zero-divisor\n"
        "    check (`bne` + `break`), then `div $rs, $rt` + `mfhi $rd`.",
        "remu": "Unsigned Remainder — set $rd = $rs % $rt unsigned. Expands to a\n"
        "    zero-divisor check, then `divu $rs, $rt` + `mfhi $rd`.",
        "rol": "Rotate Left — multi-instruction expansion using sll, srl, and or to\n"
        "    rotate the bits of $rs left.",
        "ror": "Rotate Right — multi-instruction expansion using srl, sll, and or.",
        "sd": "Store Doubleword — store 64 bits from a register pair. Expands to two\n"
        "    `sw` instructions at offsets 0 and 4.",
        "seq": "Set if Equal — set $rd = ($rs == $rt) ? 1 : 0. Expands to `xor` +\n"
        "    `sltiu`.",
        "sne": "Set if Not Equal — set $rd = ($rs != $rt) ? 1 : 0. Expands to `xor` +\n"
        "    `sltu` against $zero.",
        "sge": "Set if Greater or Equal (signed) — $rd = ($rs >= $rt) ? 1 : 0.",
        "sgeu": "Set if Greater or Equal (unsigned).",
        "sgt": "Set if Greater Than (signed) — $rd = ($rs > $rt) ? 1 : 0.",
        "sgtu": "Set if Greater Than (unsigned).",
        "sle": "Set if Less or Equal (signed) — $rd = ($rs <= $rt) ? 1 : 0.",
        "sleu": "Set if Less or Equal (unsigned).",
        "ulh": "Unaligned Load Halfword (signed) — read 16 bits at a "
        "possibly-unaligned\n"
        "    address. Expands to byte loads + shifts.",
        "ulhu": "Unaligned Load Halfword Unsigned — zero-extending variant of `ulh`.",
        "ulw": "Unaligned Load Word — read 32 bits at a possibly-unaligned address.\n"
        "    Expands to `lwl` + `lwr` (or a sequence of byte loads).",
        "ush": "Unaligned Store Halfword — write 16 bits at a possibly-unaligned "
        "address.",
        "usw": "Unaligned Store Word — write 32 bits at a possibly-unaligned "
        "address.\n"
        "    Expands to `swl` + `swr`.",
    }.items()
}


def pseudo_description(name: str) -> str | None:
    """The description of the pseudo-instruction name, or None.

    Example:
        >>> pseudo_description("li")[:15], pseudo_description("add")
        ('Load Immediate ', None)
    """
    return _PSEUDO_DESCRIPTIONS.get(name)
