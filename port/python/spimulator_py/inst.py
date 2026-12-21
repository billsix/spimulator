"""The data structures of one assembled instruction (instruction.h).

An :class:`Instruction` is what one word of the text segment holds: the
opcode token, the register fields, the immediate, its 32-bit encoding, the
symbolic expression it was assembled from (if any), and the source line.

C stores the fields in overlapping unions, in this byte order::

    byte  0    1    2      3
          rs   rt   rd     shamt       (R-type)
          rs   rt   imm (16 bits)      (I-type: imm overlaps rd and shamt)
          target (all 32 bits)         (J-type: overlaps everything)

and the engine depends on the overlap (for example, an FP compare stores its
condition in the rs byte and reads FS from the rd byte).  So this class
keeps the four bytes and recomputes the overlapping views whenever one is
set.  Reading ``inst.source_register`` or ``inst.immediate`` is a plain
attribute read, which keeps the executor fast; writing goes through the
``set_*`` methods.

Example:
    The immediate is the rd and shamt bytes, so setting it changes both:

    >>> inst: Instruction = Instruction()
    >>> inst.set_immediate(-2)
    >>> inst.immediate, inst.destination_register, inst.shift_amount
    (-2, 254, 255)
"""

from collections.abc import Callable
from dataclasses import dataclass
from typing import TYPE_CHECKING

from . import machine

if TYPE_CHECKING:
    from .symbol_table import Label


@dataclass
class ImmediateExpression:
    """An immediate written as ``symbol +/- offset`` (C ``imm_expr``).

    Attributes:
        offset: the constant part.
        symbol: the label, or None for a plain constant.
        bits: 0 for the whole value, > 0 for its upper 16 bits (``lui``),
            < 0 for its lower 16 bits.
        program_counter_relative: the value is a branch displacement from the PC.

    Example:
        >>> ImmediateExpression(offset=8)
        ImmediateExpression(offset=8, symbol=None, bits=0, program_counter_relative=False)
    """

    offset: int = 0
    symbol: "Label | None" = None
    bits: int = 0
    program_counter_relative: bool = False

    def copy(self) -> "ImmediateExpression":
        """A shallow copy (the label is shared, as in C).

        Returns:
            ImmediateExpression: a new expression with the same four fields.

        Example:
            >>> original: ImmediateExpression = ImmediateExpression(4, None, 1)
            >>> duplicate: ImmediateExpression = original.copy()
            >>> duplicate == original, duplicate is original
            (True, False)
        """
        return ImmediateExpression(
            self.offset,
            self.symbol,
            self.bits,
            self.program_counter_relative,
        )


@dataclass
class AddressExpression:
    """An address written as ``imm(register)`` (C ``addr_expr``).

    Attributes:
        register_no: the base register's number.
        immediate: the displacement.

    Example:
        ``8($sp)``:

        >>> address: AddressExpression = AddressExpression(29, ImmediateExpression(8))
        >>> address.register_no, address.immediate.offset
        (29, 8)
    """

    register_no: int
    immediate: ImmediateExpression


class Instruction:
    """One instruction (C ``mips_instruction``).

    Attributes:
        opcode: the opcode token (a ``Tok`` member, or its int value).
        source_register: the rs byte (0..255, as C's uint8_t).
        target_register: the rt byte.
        destination_register: the rd byte.
        shift_amount: the shamt byte.
        immediate: the signed 16-bit immediate (bytes rd and shamt).
        target: the 32-bit J-type target (all four bytes).
        encoding: the 32-bit machine word (0 until it is encoded).
        expression: the immediate's symbolic expression, if any.
        source: the source line ("NNN: text") it was assembled from, if any.
        exec_cache: the executor's decoded form, built on first execution.
        expansion_of: the mnemonic written in the source, when the assembler
            emitted this instruction for a pseudo-op or for a real instruction
            it had to expand into more than one; else None.
        expansion_of_pseudo: that mnemonic is a pseudo-op.
        source_file: which registered source file (explain_source.py) it came
            from; 0 for none.
        source_line_number: the line in that file; 0 for none.

    Example:
        >>> inst: Instruction = Instruction(7)
        >>> inst.set_source_register(4)
        >>> inst.set_target_register(5)
        >>> inst.opcode, inst.source_register, inst.target_register, inst.target
        (7, 4, 5, 1284)
    """

    __slots__ = (
        "opcode",
        "source_register",
        "target_register",
        "destination_register",
        "shift_amount",
        "immediate",
        "target",
        "encoding",
        "expression",
        "source",
        "exec_cache",
        "expansion_of",
        "expansion_of_pseudo",
        "source_file",
        "source_line_number",
    )

    def __init__(self, opcode: int = 0) -> None:
        """Create an instruction with every field zero.

        Args:
            opcode: the opcode token.
        """
        self.opcode: int = opcode
        self.source_register: int = 0
        self.target_register: int = 0
        self.destination_register: int = 0
        self.shift_amount: int = 0
        self.immediate: int = 0
        self.target: int = 0
        self.encoding: int = 0
        self.expression: ImmediateExpression | None = None
        self.source: str | None = None
        self.exec_cache: Callable[[], bool | None] | None = None
        self.expansion_of: str | None = None
        self.expansion_of_pseudo: bool = False
        self.source_file: int = 0
        self.source_line_number: int = 0

    def _bytes_changed(self) -> None:
        """Recompute the overlapping views from the four bytes.

        Sets ``immediate`` and ``target``, and drops the executor's decoded
        form, which was built from the old fields.

        Example:
            >>> inst: Instruction = Instruction()
            >>> inst.destination_register, inst.shift_amount = 0x34, 0x12
            >>> inst._bytes_changed()
            >>> hex(inst.immediate), hex(inst.target)
            ('0x1234', '0x12340000')
        """
        self.immediate = machine.s16(self.destination_register | self.shift_amount << 8)
        self.target = (
            self.source_register
            | self.target_register << 8
            | self.destination_register << 16
            | self.shift_amount << 24
        )
        self.exec_cache = None

    def set_source_register(self, value: int) -> None:
        """Set the rs byte (also the FP condition, ``COND``).

        Args:
            value: the register number; only its low 8 bits are kept.

        Example:
            >>> inst: Instruction = Instruction()
            >>> inst.set_source_register(0x11f)
            >>> inst.source_register, inst.target
            (31, 31)
        """
        self.source_register = value & 0xFF
        self._bytes_changed()

    def set_target_register(self, value: int) -> None:
        """Set the rt byte (also FT).

        Args:
            value: the register number; only its low 8 bits are kept.

        Example:
            >>> inst: Instruction = Instruction()
            >>> inst.set_target_register(9)
            >>> inst.target_register, hex(inst.target)
            (9, '0x900')
        """
        self.target_register = value & 0xFF
        self._bytes_changed()

    def set_destination_register(self, value: int) -> None:
        """Set the rd byte (also FS), which is the immediate's low byte.

        Args:
            value: the register number; only its low 8 bits are kept.

        Example:
            >>> inst: Instruction = Instruction()
            >>> inst.set_destination_register(8)
            >>> inst.destination_register, inst.immediate, hex(inst.target)
            (8, 8, '0x80000')
        """
        self.destination_register = value & 0xFF
        self._bytes_changed()

    def set_shift_amount(self, value: int) -> None:
        """Set the shamt byte (also FD), which is the immediate's high byte.

        Args:
            value: the shift amount; only its low 8 bits are kept.

        Example:
            >>> inst: Instruction = Instruction()
            >>> inst.set_shift_amount(0x80)
            >>> inst.shift_amount, inst.immediate
            (128, -32768)
        """
        self.shift_amount = value & 0xFF
        self._bytes_changed()

    def set_immediate(self, value: int) -> None:
        """Set the 16-bit immediate (bytes rd and shamt).

        Args:
            value: the immediate; only its low 16 bits are kept, and they
                read back signed.

        Example:
            >>> inst: Instruction = Instruction()
            >>> inst.set_immediate(0xffff)
            >>> inst.immediate
            -1
            >>> inst.set_immediate(0x12345)
            >>> hex(inst.immediate)
            '0x2345'
        """
        value &= 0xFFFF
        self.destination_register = value & 0xFF
        self.shift_amount = value >> 8
        self._bytes_changed()

    def set_target(self, value: int) -> None:
        """Set the 32-bit J-type target (all four bytes).

        Args:
            value: the target; only its low 32 bits are kept.

        Example:
            >>> inst: Instruction = Instruction()
            >>> inst.set_target(0x00100004)
            >>> inst.source_register, inst.destination_register, inst.target
            (4, 16, 1048580)
        """
        value &= 0xFFFFFFFF
        self.source_register = value & 0xFF
        self.target_register = (value >> 8) & 0xFF
        self.destination_register = (value >> 16) & 0xFF
        self.shift_amount = value >> 24
        self._bytes_changed()

    def set_encoding(self, value: int) -> None:
        """Set the machine word (stored signed, as C's int32_t).

        Example:
            >>> inst: Instruction = Instruction()
            >>> inst.set_encoding(0xffffffff)
            >>> inst.encoding
            -1
        """
        self.encoding = machine.s32(value)

    def copy(self) -> "Instruction":
        """A copy with its own expression (C ``copy_inst``).

        Returns:
            Instruction: the same opcode, bytes, encoding and source line; a
            copy of the expression; no decoded form.

        Example:
            >>> inst: Instruction = Instruction(7)
            >>> inst.set_immediate(12)
            >>> inst.expression = ImmediateExpression(12)
            >>> duplicate: Instruction = inst.copy()
            >>> duplicate.opcode, duplicate.immediate
            (7, 12)
            >>> duplicate.expression == inst.expression
            True
            >>> duplicate.expression is inst.expression
            False
        """
        other: Instruction = Instruction(self.opcode)
        (
            other.source_register,
            other.target_register,
            other.destination_register,
            other.shift_amount,
        ) = (
            self.source_register,
            self.target_register,
            self.destination_register,
            self.shift_amount,
        )
        other._bytes_changed()
        other.encoding = self.encoding
        other.expression = (
            self.expression.copy() if self.expression is not None else None
        )
        other.source = self.source
        other.expansion_of = self.expansion_of
        other.expansion_of_pseudo = self.expansion_of_pseudo
        other.source_file = self.source_file
        other.source_line_number = self.source_line_number
        return other
