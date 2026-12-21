"""The simulated memory (the C engine's memory.c).

Five segments, each a Python object covering a range of addresses:

* text and kernel text hold :class:`Instruction` objects, one per word;
* data, stack and kernel data are ``bytearray`` s of little-endian bytes.

The read and write functions take a 32-bit unsigned address.  An access
outside every segment, or misaligned, goes to the "bad" path, which raises
the MIPS exception the hardware would (AdEL/AdES for misalignment, DBE/IBE
for a bad address), grows the stack when the address is just below it, or
reaches the memory-mapped console registers.

The segments and their bounds are module globals that :func:`make_memory`
rebinds, so other modules read them as ``memory.data_top``, never
``from .memory import data_top``.

Example:
    A word is stored little-endian, and reads back signed:

    >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
    >>> write_word(layout.DATA_BOTTOM, 0xdeadbeef)
    >>> read_word(layout.DATA_BOTTOM), read_byte(layout.DATA_BOTTOM)
    (-559038737, -17)
    >>> hex(machine.u32(read_half(layout.DATA_BOTTOM + 2)))
    '0xffffdead'
"""

import struct

from . import console, machine, traps
from . import instruction as instruction_module
from . import memory_layout as layout
from . import registers as regs
from .inst import Instruction
from .traps import ExceptionCode

_WORD: struct.Struct = struct.Struct("<i")
_HALF: struct.Struct = struct.Struct("<h")

text_segment: list[Instruction | None] = []
text_top: int = layout.TEXT_BOTTOM
kernel_text_segment: list[Instruction | None] = []
kernel_text_top: int = layout.KERNEL_TEXT_BOTTOM

data_segment: bytearray = bytearray()
data_top: int = layout.DATA_BOTTOM
global_pointer_midpoint: int = 0
stack_segment: bytearray = bytearray()
stack_bottom: int = layout.STACK_TOP
kernel_data_segment: bytearray = bytearray()
kernel_data_top: int = layout.KERNEL_DATA_BOTTOM

text_modified: bool = False
data_modified: bool = False

_data_size_limit: int = 0
_stack_size_limit: int = 0
_kernel_data_size_limit: int = 0


def _round_up(value: int, boundary: int) -> int:
    """value rounded up to a multiple of boundary (a power of two).

    Example:
        >>> _round_up(5, 4), _round_up(8, 4), _round_up(4097, 4096)
        (8, 8, 8192)
    """
    return (value + boundary - 1) & ~(boundary - 1)


def make_memory(
    text_size: int,
    data_size: int,
    data_limit: int,
    stack_size: int,
    stack_limit: int,
    kernel_text_size: int,
    kernel_data_size: int,
    kernel_data_limit: int,
) -> None:
    """Allocate (or clear) every segment with the given sizes and limits.

    Sizes are in bytes.  The data segment is at least 64 KB, and the data,
    stack and kernel data sizes are rounded up to a word.

    Args:
        text_size: the user text segment.
        data_size: the user data segment.
        data_limit: how far ``sbrk`` may grow the data segment.
        stack_size: the stack.
        stack_limit: how far the stack may grow.
        kernel_text_size: the kernel text segment.
        kernel_data_size: the kernel data segment.
        kernel_data_limit: how far the kernel data segment may grow.

    Raises:
        SystemExit: the text segment cannot hold one instruction, or the
            kernel text segment stops short of the exception handler.

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 100, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> len(memory.text_segment), hex(memory.text_top)
        (1024, '0x401000')
        >>> len(memory.data_segment), hex(memory.data_top)
        (65536, '0x10010000')
        >>> len(memory.stack_segment), hex(memory.stack_bottom)
        (4096, '0x7ffff000')
    """
    global text_segment, text_top, data_segment, data_top, stack_segment, stack_bottom
    global kernel_text_segment, kernel_text_top, kernel_data_segment, kernel_data_top
    global _data_size_limit, _stack_size_limit, _kernel_data_size_limit
    global text_modified, data_modified
    # A text segment that can hold no instruction, or a kernel text segment
    # that stops short of the exception vector, would make every exception
    # jump outside its segment, and the run would loop.
    if text_size < 4:
        raise console.fatal_error(
            f"-stext {text_size}: the text segment needs at least one word (4 bytes)\n"
        )
    if kernel_text_size < 0x180 + 4:
        raise console.fatal_error(
            f"-sktext {kernel_text_size}: the kernel text segment must hold the exception"
            " handler at 0x80000180 (at least 388 bytes)\n"
        )
    data_size = _round_up(max(data_size, 65536), 4)
    text_segment = [None] * ((text_size + 3) // 4)
    text_top = layout.TEXT_BOTTOM + text_size
    data_segment = bytearray(data_size)
    data_top = layout.DATA_BOTTOM + data_size
    _data_size_limit = data_limit
    stack_size = _round_up(stack_size, 4)
    stack_segment = bytearray(stack_size)
    stack_bottom = layout.STACK_TOP - stack_size
    _stack_size_limit = stack_limit
    kernel_text_segment = [None] * ((kernel_text_size + 3) // 4)
    kernel_text_top = layout.KERNEL_TEXT_BOTTOM + kernel_text_size
    kernel_data_size = _round_up(kernel_data_size, 4)
    kernel_data_segment = bytearray(kernel_data_size)
    kernel_data_top = layout.KERNEL_DATA_BOTTOM + kernel_data_size
    _kernel_data_size_limit = kernel_data_limit
    text_modified = True
    data_modified = True


def expand_data(additional_bytes: int) -> None:
    """Grow the data segment by additional_bytes (``sbrk``).

    The sizes are C ints: a growth that wraps negative passes the limit check, and
    C's ``realloc`` of that size then fails.

    Args:
        additional_bytes: the growth, rounded up to a word.

    Raises:
        RunError: the growth is negative or passes the data limit.
        SystemExit: the new size wrapped negative (C: realloc fails).

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 131072, 4096, 8192, 4096, 4096, 4096)
        >>> expand_data(10)
        >>> memory.data_top - layout.DATA_BOTTOM, len(memory.data_segment)
        (65548, 65548)
    """
    global data_top
    delta: int = machine.s32(_round_up(additional_bytes, 4))
    old_size: int = data_top - layout.DATA_BOTTOM
    new_size: int = machine.s32(old_size + delta)
    if additional_bytes < 0 or new_size > _data_size_limit:
        console.error(
            f"Can't expand data segment by {additional_bytes} bytes to {new_size} bytes\n"
        )
        raise console.run_error(f"Use -ldata # with # > {new_size}\n")
    elif new_size < 0:
        raise console.fatal_error("realloc failed in expand_data\n")
    else:
        data_segment.extend(bytes(new_size - old_size))
    data_top += delta


def expand_stack(additional_bytes: int) -> None:
    """Grow the stack downward: at least double it, or by additional_bytes.

    The sizes are C ints: a growth that wraps negative passes the limit check, and
    C's ``xmalloc`` of that size (as a ``size_t``) then fails.

    Args:
        additional_bytes: the least growth, rounded up to a word.

    Raises:
        RunError: the growth passes the stack limit.
        SystemExit: the new size wrapped negative (C: xmalloc fails).

    Example:
        The stack keeps its contents at the same addresses:

        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 65536, 4096, 16384, 4096, 4096, 4096)
        >>> write_word(layout.STACK_TOP - 4, 7)
        >>> expand_stack(100)
        >>> len(memory.stack_segment), hex(memory.stack_bottom)
        (8192, '0x7fffe000')
        >>> read_word(layout.STACK_TOP - 4)
        7
    """
    global stack_segment, stack_bottom
    delta: int = machine.s32(_round_up(additional_bytes, 4))
    old_size: int = layout.STACK_TOP - stack_bottom
    new_size: int = machine.s32(old_size + max(delta, old_size))
    if additional_bytes < 0 or new_size > _stack_size_limit:
        raise console.run_error(
            f"Can't expand stack segment by {additional_bytes} bytes to {new_size}"
            f" bytes.\nUse -lstack # with # > {new_size}\n"
        )
    elif new_size < 0:
        # C passes the negative int to xmalloc as a size_t.
        raise console.fatal_error(
            f"Out of memory at request for {new_size % (1 << 64)} bytes.\n"
        )
    else:
        stack_segment = bytearray(new_size - old_size) + stack_segment
    stack_bottom -= new_size - old_size


def expand_kernel_data(additional_bytes: int) -> None:
    """Grow the kernel data segment by additional_bytes.

    The sizes are C ints, as in `expand_data`.

    Args:
        additional_bytes: the growth, rounded up to a word.

    Raises:
        RunError: the growth passes the kernel data limit.
        SystemExit: the new size wrapped negative (C: realloc fails).

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 8192)
        >>> expand_kernel_data(6)
        >>> memory.kernel_data_top - layout.KERNEL_DATA_BOTTOM
        4104
    """
    global kernel_data_top
    delta: int = machine.s32(_round_up(additional_bytes, 4))
    old_size: int = kernel_data_top - layout.KERNEL_DATA_BOTTOM
    new_size: int = machine.s32(old_size + delta)
    if additional_bytes < 0 or new_size > _kernel_data_size_limit:
        raise console.run_error(
            f"Can't expand kernel data segment by {additional_bytes} bytes to {new_size}"
            f" bytes.\nUse -lkdata # with # > {new_size}\n"
        )
    elif new_size < 0:
        raise console.fatal_error("realloc failed in expand_k_data\n")
    else:
        kernel_data_segment.extend(bytes(new_size - old_size))
    kernel_data_top += delta


def reference(address: int) -> tuple[bytearray | None, int]:
    """The segment holding address and the offset in it (C ``mem_reference``).

    Used by the syscalls that pass a buffer address (print_string, read,
    write).  A text address yields (None, offset): the C engine would hand
    out a pointer into its instruction array.

    Args:
        address: an unsigned 32-bit address.

    Returns:
        tuple[bytearray | None, int]: the segment's bytes and the byte offset
        of address in them.

    Raises:
        RunError: address is in no segment.

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> segment: bytearray | None
        >>> offset: int
        >>> segment, offset = reference(layout.DATA_BOTTOM + 8)
        >>> segment is memory.data_segment, offset
        (True, 8)
        >>> reference(layout.TEXT_BOTTOM + 4)
        (None, 4)
    """
    if layout.TEXT_BOTTOM <= address < text_top:
        return None, address - layout.TEXT_BOTTOM
    elif layout.DATA_BOTTOM <= address < data_top:
        return data_segment, address - layout.DATA_BOTTOM
    elif stack_bottom <= address < layout.STACK_TOP:
        return stack_segment, address - stack_bottom
    elif layout.KERNEL_TEXT_BOTTOM <= address < kernel_text_top:
        return None, address - layout.KERNEL_TEXT_BOTTOM
    elif layout.KERNEL_DATA_BOTTOM <= address < kernel_data_top:
        return kernel_data_segment, address - layout.KERNEL_DATA_BOTTOM
    else:
        raise console.run_error("Memory address out of bounds\n")


# --- reads -------------------------------------------------------------------


def read_instruction(address: int) -> Instruction | None:
    """The instruction at address (C ``mem_read_inst``).

    Args:
        address: an unsigned 32-bit address.

    Returns:
        Instruction | None: the instruction, or None for an empty word of a
        text segment.  For a misaligned address or one outside both text
        segments, the MIPS exception IBE is raised, BadVAddr is set, and
        the result is the decoding of the word 0.

    Example:
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> read_instruction(layout.TEXT_BOTTOM) is None
        True
        >>> stored: Instruction = Instruction()
        >>> write_instruction(layout.KERNEL_TEXT_BOTTOM + 8, stored)
        >>> read_instruction(layout.KERNEL_TEXT_BOTTOM + 8) is stored
        True
    """
    if not address & 3:
        if layout.TEXT_BOTTOM <= address < text_top:
            return text_segment[(address - layout.TEXT_BOTTOM) >> 2]
        elif layout.KERNEL_TEXT_BOTTOM <= address < kernel_text_top:
            return kernel_text_segment[(address - layout.KERNEL_TEXT_BOTTOM) >> 2]
    traps.raise_exception(ExceptionCode.INSTRUCTION_BUS_ERROR)
    regs.cpu.coprocessor_registers[0][regs.COPROCESSOR_0_BAD_VIRTUAL_ADDRESS] = (
        machine.s32(address)
    )
    return instruction_module.instruction_decode(0)


def peek_instruction(address: int) -> tuple[bool, Instruction | None]:
    """The instruction at address, without side effects (C ``mem_peek_inst``).

    For code that only shows memory, such as the disassembler: it raises no
    exception and touches no register.

    Args:
        address: an unsigned 32-bit address.

    Returns:
        ``(True, the instruction)`` (which may be ``None`` for an empty slot)
        when address is an aligned text-segment location, else
        ``(False, None)``.

    Example:
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> peek_instruction(layout.TEXT_BOTTOM)
        (True, None)
        >>> peek_instruction(layout.TEXT_BOTTOM + 2)
        (False, None)
        >>> peek_instruction(layout.DATA_BOTTOM)
        (False, None)
    """
    if address & 3:
        return (False, None)
    elif layout.TEXT_BOTTOM <= address < text_top:
        return (True, text_segment[(address - layout.TEXT_BOTTOM) >> 2])
    elif layout.KERNEL_TEXT_BOTTOM <= address < kernel_text_top:
        return (True, kernel_text_segment[(address - layout.KERNEL_TEXT_BOTTOM) >> 2])
    else:
        return (False, None)


def peek(address: int, mask: int) -> int:
    """The value at address, without side effects (C ``memory_peek``).

    For code that only shows memory, such as the teaching mode: it raises no
    exception and grows no segment.

    Args:
        address: an unsigned 32-bit address.
        mask: 0, 1 or 3 for a byte, a half or a word.

    Returns:
        int: the value as the matching read returns it, or 0 for a misaligned
        address or one outside every segment.

    Example:
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> write_word(layout.DATA_BOTTOM, -2)
        >>> peek(layout.DATA_BOTTOM, 3), peek(layout.DATA_BOTTOM + 1, 1), peek(0, 3)
        (-2, 0, 0)
    """
    if address & mask:
        return 0
    elif (
        layout.DATA_BOTTOM <= address < data_top
        or stack_bottom <= address < layout.STACK_TOP
        or layout.KERNEL_DATA_BOTTOM <= address < kernel_data_top
    ):
        # In range and aligned, so the reader takes its plain path.
        match mask:
            case 0:
                return read_byte(address)
            case 1:
                return read_half(address)
            case 3:
                return read_word(address)
            case _:
                return 0
    elif layout.TEXT_BOTTOM <= address < text_top:
        # The text branch of the slow read has no side effects for an aligned
        # address.
        return _bad_read(address, mask)
    else:
        return 0


def read_byte(address: int) -> int:
    """The signed byte at address (C ``mem_read_byte``).

    An address outside the data, stack and kernel data segments takes the
    slow path, :func:`_bad_read`.

    Example:
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> write_byte(layout.DATA_BOTTOM, 0x80)
        >>> read_byte(layout.DATA_BOTTOM), read_byte(layout.DATA_BOTTOM + 1)
        (-128, 0)
    """
    if layout.DATA_BOTTOM <= address < data_top:
        return machine.s8(data_segment[address - layout.DATA_BOTTOM])
    elif stack_bottom <= address < layout.STACK_TOP:
        return machine.s8(stack_segment[address - stack_bottom])
    elif layout.KERNEL_DATA_BOTTOM <= address < kernel_data_top:
        return machine.s8(kernel_data_segment[address - layout.KERNEL_DATA_BOTTOM])
    else:
        return _bad_read(address, 0)


def read_half(address: int) -> int:
    """The signed halfword at address (C ``mem_read_half``).

    An odd address, or one outside the data, stack and kernel data segments,
    takes the slow path, :func:`_bad_read`.

    Example:
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> write_byte(layout.DATA_BOTTOM, 0x34)
        >>> write_byte(layout.DATA_BOTTOM + 1, 0x12)
        >>> hex(read_half(layout.DATA_BOTTOM))
        '0x1234'
    """
    if not address & 1:
        if layout.DATA_BOTTOM <= address < data_top:
            return _HALF.unpack_from(data_segment, address - layout.DATA_BOTTOM)[0]
        elif stack_bottom <= address < layout.STACK_TOP:
            return _HALF.unpack_from(stack_segment, address - stack_bottom)[0]
        elif layout.KERNEL_DATA_BOTTOM <= address < kernel_data_top:
            return _HALF.unpack_from(
                kernel_data_segment,
                address - layout.KERNEL_DATA_BOTTOM,
            )[0]
    return _bad_read(address, 1)


def read_word(address: int) -> int:
    """The signed word at address (C ``mem_read_word``).

    An address that is not a multiple of 4, or one outside the data, stack
    and kernel data segments, takes the slow path, :func:`_bad_read`.

    Example:
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> write_word(layout.STACK_TOP - 4, -2)
        >>> read_word(layout.STACK_TOP - 4), read_word(layout.KERNEL_DATA_BOTTOM)
        (-2, 0)
    """
    if not address & 3:
        if layout.DATA_BOTTOM <= address < data_top:
            return _WORD.unpack_from(data_segment, address - layout.DATA_BOTTOM)[0]
        elif stack_bottom <= address < layout.STACK_TOP:
            return _WORD.unpack_from(stack_segment, address - stack_bottom)[0]
        elif layout.KERNEL_DATA_BOTTOM <= address < kernel_data_top:
            return _WORD.unpack_from(
                kernel_data_segment,
                address - layout.KERNEL_DATA_BOTTOM,
            )[0]
    return _bad_read(address, 3)


# --- writes ------------------------------------------------------------------


def write_instruction(address: int, instruction: Instruction | None) -> None:
    """Store instruction at address (C ``mem_write_inst``).

    A misaligned address, or one outside both text segments, raises the MIPS
    exception IBE, sets BadVAddr, and stores the encoding as a data word.

    Args:
        address: an unsigned 32-bit address.
        instruction: the instruction, or None to empty the word.

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> memory.text_modified = False
        >>> stored: Instruction = Instruction()
        >>> write_instruction(layout.TEXT_BOTTOM + 4, stored)
        >>> memory.text_segment[1] is stored, memory.text_modified
        (True, True)
    """
    global text_modified
    text_modified = True
    if not address & 3:
        if layout.TEXT_BOTTOM <= address < text_top:
            text_segment[(address - layout.TEXT_BOTTOM) >> 2] = instruction
            return
        elif layout.KERNEL_TEXT_BOTTOM <= address < kernel_text_top:
            kernel_text_segment[(address - layout.KERNEL_TEXT_BOTTOM) >> 2] = (
                instruction
            )
            return
    traps.raise_exception(ExceptionCode.INSTRUCTION_BUS_ERROR)
    regs.cpu.coprocessor_registers[0][regs.COPROCESSOR_0_BAD_VIRTUAL_ADDRESS] = (
        machine.s32(address)
    )
    write_word(address, instruction.encoding if instruction is not None else 0)


def write_byte(address: int, value: int) -> None:
    """Store the low byte of value at address (C ``mem_write_byte``).

    An address outside the data, stack and kernel data segments takes the
    slow path, :func:`_bad_write`.

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> write_byte(layout.DATA_BOTTOM + 3, 0x141)
        >>> memory.data_segment[:4].hex()
        '00000041'
    """
    global data_modified
    data_modified = True
    if layout.DATA_BOTTOM <= address < data_top:
        data_segment[address - layout.DATA_BOTTOM] = value & 0xFF
    elif stack_bottom <= address < layout.STACK_TOP:
        stack_segment[address - stack_bottom] = value & 0xFF
    elif layout.KERNEL_DATA_BOTTOM <= address < kernel_data_top:
        kernel_data_segment[address - layout.KERNEL_DATA_BOTTOM] = value & 0xFF
    else:
        _bad_write(address, value, 0)


def write_half(address: int, value: int) -> None:
    """Store the low halfword of value at address (C ``mem_write_half``).

    An odd address, or one outside the data, stack and kernel data segments,
    takes the slow path, :func:`_bad_write`.

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> write_half(layout.DATA_BOTTOM, 0x14142)
        >>> memory.data_segment[:4].hex()
        '42410000'
    """
    global data_modified
    data_modified = True
    if not address & 1:
        if layout.DATA_BOTTOM <= address < data_top:
            _HALF.pack_into(
                data_segment,
                address - layout.DATA_BOTTOM,
                machine.s16(value),
            )
            return
        elif stack_bottom <= address < layout.STACK_TOP:
            _HALF.pack_into(stack_segment, address - stack_bottom, machine.s16(value))
            return
        elif layout.KERNEL_DATA_BOTTOM <= address < kernel_data_top:
            _HALF.pack_into(
                kernel_data_segment,
                address - layout.KERNEL_DATA_BOTTOM,
                machine.s16(value),
            )
            return
    _bad_write(address, value, 1)


def write_word(address: int, value: int) -> None:
    """Store the word value at address, little-endian (C ``mem_write_word``).

    An address that is not a multiple of 4, or one outside the data, stack
    and kernel data segments, takes the slow path, :func:`_bad_write`.

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> write_word(layout.DATA_BOTTOM, 0x44434241)
        >>> bytes(memory.data_segment[:4])
        b'ABCD'
    """
    global data_modified
    data_modified = True
    if not address & 3:
        if layout.DATA_BOTTOM <= address < data_top:
            _WORD.pack_into(
                data_segment,
                address - layout.DATA_BOTTOM,
                machine.s32(value),
            )
            return
        elif stack_bottom <= address < layout.STACK_TOP:
            _WORD.pack_into(stack_segment, address - stack_bottom, machine.s32(value))
            return
        elif layout.KERNEL_DATA_BOTTOM <= address < kernel_data_top:
            _WORD.pack_into(
                kernel_data_segment,
                address - layout.KERNEL_DATA_BOTTOM,
                machine.s32(value),
            )
            return
    _bad_write(address, value, 3)


# --- the infrequent and erroneous cases --------------------------------------


def _bad_address(code: ExceptionCode, address: int) -> None:
    """Raise the MIPS exception code with BadVAddr = address.

    Example:
        >>> from spimulator_py import spim_utils
        >>> spim_utils.initialize_registers()
        >>> _bad_address(ExceptionCode.DATA_BUS_ERROR, 0x20000000)
        >>> traps.exception_occurred, regs.exception_code()
        (True, 7)
        >>> hex(regs.cpu.coprocessor_registers[0][8])
        '0x20000000'
        >>> traps.exception_occurred, traps.first_bad_exception = False, -1
        >>> spim_utils.initialize_registers()
    """
    traps.raise_exception(code)
    regs.cpu.coprocessor_registers[0][regs.COPROCESSOR_0_BAD_VIRTUAL_ADDRESS] = (
        machine.s32(address)
    )


def _is_just_below_stack(address: int) -> bool:
    """True for an address the stack should grow to reach (within 16 MB).

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> _is_just_below_stack(memory.stack_bottom - 4)
        True
        >>> _is_just_below_stack(memory.stack_bottom)
        False
        >>> _is_just_below_stack(memory.stack_bottom - 17 * layout.MEGA)
        False
    """
    return (
        data_top < address < stack_bottom and address > stack_bottom - 16 * layout.MEGA
    )


def _text_word(address: int) -> int:
    """The encoding of the instruction in the user text word holding address.

    An empty word reads as 0.

    Example:
        >>> make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> stored: Instruction = Instruction()
        >>> stored.set_encoding(0x0000000c)
        >>> write_instruction(layout.TEXT_BOTTOM + 4, stored)
        >>> _text_word(layout.TEXT_BOTTOM + 6), _text_word(layout.TEXT_BOTTOM)
        (12, 0)
    """
    instruction: Instruction | None = text_segment[(address - layout.TEXT_BOTTOM) >> 2]
    return instruction.encoding if instruction is not None else 0


def _bad_read(address: int, mask: int) -> int:
    """A read that missed the fast path: fault, text, stack growth, or MMIO.

    Reading text as data returns the instruction's encoding; a byte or half
    read from text is zero-extended, unlike from data (the C engine's quirk).

    Args:
        address: the address read.
        mask: the alignment mask of the read's width: 0 for a byte, 1 for a
            halfword, 3 for a word.

    Returns:
        int: the value read; 0 after a fault or a stack growth.

    Raises:
        RunError: the stack cannot grow, or the address is an unused
            memory-mapped register.

    Example:
        >>> from spimulator_py import memory
        >>> make_memory(4096, 65536, 65536, 4096, 16384, 4096, 4096, 4096)
        >>> stored: Instruction = Instruction()
        >>> stored.set_encoding(0x8fa40000)
        >>> write_instruction(layout.TEXT_BOTTOM, stored)
        >>> hex(_bad_read(layout.TEXT_BOTTOM + 3, 0))
        '0x8f'
        >>> _bad_read(layout.TEXT_BOTTOM, 3) == machine.s32(0x8fa40000)
        True
        >>> _bad_read(memory.stack_bottom - 4, 3), len(memory.stack_segment)
        (0, 8192)
    """
    if address & mask:
        _bad_address(ExceptionCode.ADDRESS_ERROR_LOAD, address)
    elif layout.TEXT_BOTTOM <= address < text_top:
        word: int = machine.u32(_text_word(address))
        if mask == 0:
            return (word >> (8 * (address & 3))) & 0xFF
        elif mask == 1:
            return (word >> (8 * (address & 2))) & 0xFFFF
        else:
            return machine.s32(word)
    elif _is_just_below_stack(address):
        expand_stack(stack_bottom - address + 4)
        return 0
    elif layout.MEMORY_MAPPED_IO_BOTTOM <= address <= layout.MEMORY_MAPPED_IO_TOP:
        return _read_memory_mapped_io(address)
    else:
        _bad_address(ExceptionCode.DATA_BUS_ERROR, address)
    return 0


def _bad_write(address: int, value: int, mask: int) -> None:
    """A write that missed the fast path: fault, text, stack growth, or MMIO.

    A write into the text segment rebuilds the instruction there from the
    modified encoding, so a program can patch its own code.

    Args:
        address: the address written.
        value: the value to store.
        mask: the alignment mask of the write's width: 0 for a byte, 1 for a
            halfword, 3 for a word.

    Raises:
        RunError: the stack cannot grow, or the address is an unused
            memory-mapped register.

    Example:
        A word written into the text segment becomes an instruction (here
        ``syscall``, whose encoding is 0x0000000c):

        >>> make_memory(4096, 65536, 65536, 4096, 16384, 4096, 4096, 4096)
        >>> _bad_write(layout.TEXT_BOTTOM, 0x0000000c, 3)
        >>> patched: Instruction | None = read_instruction(layout.TEXT_BOTTOM)
        >>> syscall: int = instruction_module.Tok.SYSCALL_OPCODE
        >>> patched is not None and patched.opcode == syscall
        True
    """
    global data_modified, text_modified
    if address & mask:
        _bad_address(ExceptionCode.ADDRESS_ERROR_STORE, address)
    elif layout.TEXT_BOTTOM <= address < text_top:
        slot: int = (address - layout.TEXT_BOTTOM) >> 2
        word: int
        if text_segment[slot] is None:
            word = value if mask == 3 else 0  # only a full word makes code
        else:
            old: int = machine.u32(_text_word(address))
            if mask == 0:
                shift: int = 8 * (address & 3)
                word = (old & ~(0xFF << shift)) | ((value & 0xFF) << shift)
            elif mask == 1:
                shift = 8 * (address & 2)
                word = (old & ~(0xFFFF << shift)) | ((value & 0xFFFF) << shift)
            else:
                word = value
        text_segment[slot] = instruction_module.instruction_decode(machine.s32(word))
        text_modified = True
    elif _is_just_below_stack(address):
        expand_stack(stack_bottom - address + 4)
        if address >= stack_bottom:
            if mask == 0:
                stack_segment[address - stack_bottom] = value & 0xFF
            elif mask == 1:
                _HALF.pack_into(
                    stack_segment,
                    address - stack_bottom,
                    machine.s16(value),
                )
            else:
                _WORD.pack_into(
                    stack_segment,
                    address - stack_bottom,
                    machine.s32(value),
                )
        else:
            _bad_address(ExceptionCode.DATA_BUS_ERROR, address)
        data_modified = True
    elif layout.MEMORY_MAPPED_IO_BOTTOM <= address <= layout.MEMORY_MAPPED_IO_TOP:
        _write_memory_mapped_io(address, value)
    else:
        _bad_address(ExceptionCode.DATA_BUS_ERROR, address)


# --- the memory-mapped console -----------------------------------------------

_receiver_control: int = 0  # no input
_receiver_buffer: int = 0
_receiver_buffer_full_timer: int = 0
_transmitter_control: int = layout.TRANSMITTER_READY
_transmitter_buffer: int = 0
_transmitter_buffer_full_timer: int = 0


def _raise_interrupt(level: int) -> None:
    """Set the Cause register's pending bit for hardware interrupt level.

    Example:
        >>> _raise_interrupt(3)
        >>> hex(regs.cpu.coprocessor_registers[0][regs.COPROCESSOR_0_CAUSE])
        '0x800'
        >>> _clear_interrupt(3)
    """
    coprocessor_0: list[int] = regs.cpu.coprocessor_registers[0]
    coprocessor_0[regs.COPROCESSOR_0_CAUSE] = machine.s32(
        coprocessor_0[regs.COPROCESSOR_0_CAUSE] | (1 << (level + 8))
    )


def _clear_interrupt(level: int) -> None:
    """Clear the Cause register's pending bit for interrupt level.

    Example:
        >>> _raise_interrupt(2)
        >>> _raise_interrupt(3)
        >>> _clear_interrupt(2)
        >>> hex(regs.cpu.coprocessor_registers[0][regs.COPROCESSOR_0_CAUSE])
        '0x800'
        >>> _clear_interrupt(3)
    """
    coprocessor_0: list[int] = regs.cpu.coprocessor_registers[0]
    coprocessor_0[regs.COPROCESSOR_0_CAUSE] = machine.s32(
        coprocessor_0[regs.COPROCESSOR_0_CAUSE] & ~(1 << (level + 8))
    )


def check_memory_mapped_io() -> None:
    """Move a typed byte into the receiver, finish a transmission (each 100 steps).

    The receiver takes a waiting byte from stdin once its timer has run out,
    and the transmitter becomes ready again once its timer has run out; each
    raises its interrupt when the program enabled it.

    Raises:
        RunError: the byte typed is Control-C.
    """
    global _receiver_buffer, _receiver_control, _receiver_buffer_full_timer
    global _transmitter_control, _transmitter_buffer_full_timer
    if _receiver_buffer_full_timer > 0:
        _receiver_buffer_full_timer -= 1
    elif console.console_input_available():
        byte: bytes = console.read_byte()
        _receiver_buffer = byte[0] if byte else 0
        if _receiver_buffer == 3:  # ^C
            console.message("\nExecution interrupted\n")
            raise console.RunError("interrupted")
        _receiver_control |= layout.RECEIVER_READY
        _receiver_buffer_full_timer = layout.RECEIVER_INTERVAL
        if _receiver_control & layout.RECEIVER_INTERRUPT_ENABLE:
            _raise_interrupt(layout.RECEIVER_INTERRUPT_LEVEL)
    else:
        pass  # no console input is waiting: nothing to receive
    if _transmitter_buffer_full_timer > 0:
        _transmitter_buffer_full_timer -= 1
    elif not _transmitter_control & layout.TRANSMITTER_READY:
        _transmitter_control |= layout.TRANSMITTER_READY
        if _transmitter_control & layout.TRANSMITTER_INTERRUPT_ENABLE:
            _raise_interrupt(layout.TRANSMITTER_INTERRUPT_LEVEL)
    else:
        pass  # the transmitter is already ready: nothing to finish


def _write_memory_mapped_io(address: int, value: int) -> None:
    """A store to a console register.

    The control registers take only their interrupt-enable bit.  A byte
    stored in the transmitter buffer is written to stdout, unless the
    transmitter is busy.  A store to the receiver buffer is ignored.

    Raises:
        RunError: address is not one of the four registers.

    Example:
        >>> _write_memory_mapped_io(layout.RECEIVER_CONTROL_ADDRESS, 0xff)
        >>> _read_memory_mapped_io(layout.RECEIVER_CONTROL_ADDRESS)
        2
        >>> _write_memory_mapped_io(layout.RECEIVER_CONTROL_ADDRESS, 0)
        >>> _read_memory_mapped_io(layout.RECEIVER_CONTROL_ADDRESS)
        0
    """
    global \
        _receiver_control, \
        _transmitter_control, \
        _transmitter_buffer, \
        _transmitter_buffer_full_timer
    match address:
        case layout.TRANSMITTER_CONTROL_ADDRESS:
            if value & layout.TRANSMITTER_INTERRUPT_ENABLE:
                _transmitter_control |= layout.TRANSMITTER_INTERRUPT_ENABLE
                if _transmitter_control & layout.TRANSMITTER_READY:
                    _raise_interrupt(layout.TRANSMITTER_INTERRUPT_LEVEL)
            else:
                _transmitter_control &= ~layout.TRANSMITTER_INTERRUPT_ENABLE
                _clear_interrupt(layout.TRANSMITTER_INTERRUPT_LEVEL)
        case layout.TRANSMITTER_BUFFER_ADDRESS:
            if _transmitter_control & layout.TRANSMITTER_READY:  # ignored while busy
                _transmitter_buffer = value & 0xFF
                console.put_console_char(_transmitter_buffer)
                _transmitter_control &= ~layout.TRANSMITTER_READY
                _transmitter_buffer_full_timer = layout.TRANSMITTER_LATENCY
                _clear_interrupt(layout.TRANSMITTER_INTERRUPT_LEVEL)
        case layout.RECEIVER_CONTROL_ADDRESS:
            if value & layout.RECEIVER_INTERRUPT_ENABLE:
                _receiver_control |= layout.RECEIVER_INTERRUPT_ENABLE
                if _receiver_control & layout.RECEIVER_READY:
                    _raise_interrupt(layout.RECEIVER_INTERRUPT_LEVEL)
            else:
                _receiver_control &= ~layout.RECEIVER_INTERRUPT_ENABLE
                _clear_interrupt(layout.RECEIVER_INTERRUPT_LEVEL)
        case layout.RECEIVER_BUFFER_ADDRESS:
            pass  # the program cannot change the receiver buffer
        case _:
            raise console.run_error(
                f"Write to unused memory-mapped IO address (0x{address:x})\n"
            )


def _read_memory_mapped_io(address: int) -> int:
    """A load from a console register.

    Reading the receiver buffer clears the receiver's ready bit and its
    interrupt.

    Raises:
        RunError: address is not one of the four registers.

    Example:
        The transmitter starts out ready:

        >>> _read_memory_mapped_io(layout.TRANSMITTER_CONTROL_ADDRESS)
        1
    """
    global _receiver_control, _receiver_buffer_full_timer
    match address:
        case layout.TRANSMITTER_CONTROL_ADDRESS:
            return _transmitter_control
        case layout.TRANSMITTER_BUFFER_ADDRESS:
            return _transmitter_buffer & 0xFF
        case layout.RECEIVER_CONTROL_ADDRESS:
            return _receiver_control
        case layout.RECEIVER_BUFFER_ADDRESS:
            _receiver_control &= ~layout.RECEIVER_READY
            _receiver_buffer_full_timer = 0
            _clear_interrupt(layout.RECEIVER_INTERRUPT_LEVEL)
            return _receiver_buffer & 0xFF
        case _:
            raise console.run_error(
                f"Read from unused memory-mapped IO address (0x{address:x})\n"
            )


def print_memory(address: int) -> None:
    """Print the word at address on stderr (the REPL's ``print ADDR``).

    A text address prints the instruction there; an address in no segment
    prints an error.

    Args:
        address: an unsigned 32-bit address; its low two bits are dropped.
    """
    address &= ~3
    value: int
    if (
        layout.TEXT_BOTTOM <= address < text_top
        or layout.KERNEL_TEXT_BOTTOM <= address < kernel_text_top
    ):
        instruction_module.print_instruction(address)
        return
    segment: str
    if layout.DATA_BOTTOM <= address < data_top:
        segment = "Data seg"
    elif stack_bottom <= address < layout.STACK_TOP:
        segment = "Stack seg"
    elif layout.KERNEL_DATA_BOTTOM <= address < kernel_data_top:
        segment = "Kernel Data seg"
    else:
        console.error(
            f"Address 0x{address:08x} ({machine.s32(address)}) to print_mem is out of bounds\n"
        )
        return
    value = read_word(address)
    console.message(
        f"{segment} @ 0x{address:08x} ({machine.s32(address)}) ="
        f" 0x{machine.u32(value):08x} ({value})\n"
    )
