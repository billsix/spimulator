"""The data-segment directives: where data goes and how it is stored (data.c).

The first 64 KB of the user data segment are the "small data" area that
$gp points into (its middle); ordinary data starts after it, at
DATA_BOTTOM + 64K.  A ``.word``, ``.half``, ``.float`` or ``.double`` is
aligned to its size unless ``.align 0`` turned automatic alignment off; a
misaligned store is split into smaller stores, little-endian.

The module keeps one data PC for the user segment and one for the kernel
segment, and a switch that says which the next datum goes to.

Example:
    ``.byte 1`` then ``.word 2``, as the parser stores them: the word is
    aligned first, so three bytes are skipped.

    >>> memory.make_memory(4096, 65536, 131072, 4096, 8192, 4096, 4096, 4096)
    >>> set_data_location(layout.DATA_BOTTOM)
    >>> store_byte(1)
    >>> set_data_alignment(2)
    >>> store_word(2)
    >>> memory.data_segment[:8].hex(), current_data_location() - layout.DATA_BOTTOM
    ('0100000002000000', 8)
"""

from . import assembler_event, machine, memory, options, parser
from . import memory_layout as layout
from . import registers as regs

_next_data_location: int = 0
_next_kernel_data_location: int = 0
_in_kernel: bool = False
_enable_data_auto_alignment: bool = True

# One directive fires one assembler event, even when a misaligned .word is
# stored as two halves: the depth counts the nested store calls.
_data_store_depth: int = 0


def _data_location() -> int:
    """The address of the next datum in the current data segment.

    Example:
        >>> set_data_location(0x10000010)
        >>> hex(_data_location())
        '0x10000010'
    """
    return _next_kernel_data_location if _in_kernel else _next_data_location


def user_kernel_data_segment(to_kernel: bool) -> None:
    """Send the next data to the kernel (True) or the user data segment.

    Example:
        >>> kernel_data_begins_at_point(layout.KERNEL_DATA_BOTTOM)
        >>> set_data_location(layout.DATA_BOTTOM)
        >>> user_kernel_data_segment(True)
        >>> hex(current_data_location())
        '0x90000000'
        >>> user_kernel_data_segment(False)
        >>> hex(current_data_location())
        '0x10000000'
    """
    global _in_kernel
    _in_kernel = to_kernel


def end_of_assembly_file() -> None:
    """Reset the per-file state: back to user data, auto-alignment on.

    Example:
        >>> set_data_location(layout.DATA_BOTTOM + 1)
        >>> align_data(0)
        >>> end_of_assembly_file()
        >>> set_data_alignment(2)
        >>> current_data_location() - layout.DATA_BOTTOM
        4
    """
    global _in_kernel, _enable_data_auto_alignment
    _in_kernel = False
    _enable_data_auto_alignment = True


def data_begins_at_point(address: int) -> None:
    """Start the user data at address (after the 64 KB $gp area when not bare).

    On the extended machine $gp is set to the middle of the 64 KB area.

    Example:
        >>> data_begins_at_point(layout.DATA_BOTTOM)
        >>> hex(current_data_location()), hex(memory.global_pointer_midpoint)
        ('0x10010000', '0x10008000')
        >>> regs.cpu.general_purpose_registers[regs.GLOBAL_POINTER_REGISTER] = 0
    """
    global _next_data_location
    if options.bare_machine:
        _next_data_location = address
    else:
        memory.global_pointer_midpoint = address + 32 * layout.KILO
        regs.cpu.general_purpose_registers[regs.GLOBAL_POINTER_REGISTER] = machine.s32(
            memory.global_pointer_midpoint
        )
        _next_data_location = address + 64 * layout.KILO


def kernel_data_begins_at_point(address: int) -> None:
    """Start the kernel data at address.

    Example:
        >>> kernel_data_begins_at_point(layout.KERNEL_DATA_BOTTOM + 16)
        >>> user_kernel_data_segment(True)
        >>> hex(current_data_location())
        '0x90000010'
        >>> user_kernel_data_segment(False)
    """
    global _next_kernel_data_location
    _next_kernel_data_location = address


def align_data(alignment: int) -> None:
    """Round the data PC up to a 2**alignment boundary; 0 disables auto-align.

    A label on the same line moves with the PC
    (``parser.fix_current_label_address``).

    Args:
        alignment: the operand of ``.align``.

    Example:
        >>> set_data_location(layout.DATA_BOTTOM + 5)
        >>> align_data(3)
        >>> current_data_location() - layout.DATA_BOTTOM
        8
        >>> align_data(3)
        >>> current_data_location() - layout.DATA_BOTTOM
        8
    """
    global _enable_data_auto_alignment, _next_data_location, _next_kernel_data_location
    if alignment == 0:
        _enable_data_auto_alignment = False
        return
    mask: int = (0xFFFFFFFF << alignment) & 0xFFFFFFFF
    if _in_kernel:
        _next_kernel_data_location = (
            _next_kernel_data_location + (1 << alignment) - 1
        ) & mask
        parser.fix_current_label_address(_next_kernel_data_location)
    else:
        _next_data_location = (_next_data_location + (1 << alignment) - 1) & mask
        parser.fix_current_label_address(_next_data_location)


def set_data_alignment(alignment: int) -> None:
    """Align the data PC, unless ``.align 0`` turned auto-alignment off.

    Args:
        alignment: the PC is rounded up to a multiple of ``2**alignment``.

    Example:
        >>> set_data_location(layout.DATA_BOTTOM + 1)
        >>> align_data(0)
        >>> set_data_alignment(2)
        >>> current_data_location() - layout.DATA_BOTTOM
        1
        >>> enable_data_alignment()
        >>> set_data_alignment(2)
        >>> current_data_location() - layout.DATA_BOTTOM
        4
    """
    if _enable_data_auto_alignment:
        align_data(alignment)


def enable_data_alignment() -> None:
    """Turn automatic alignment back on (``.data``/``.kdata``).

    Example:
        >>> set_data_location(layout.DATA_BOTTOM + 2)
        >>> align_data(0)
        >>> enable_data_alignment()
        >>> set_data_alignment(1)
        >>> set_data_alignment(2)
        >>> current_data_location() - layout.DATA_BOTTOM
        4
    """
    global _enable_data_auto_alignment
    _enable_data_auto_alignment = True


def set_data_location(address: int) -> None:
    """Put the next datum of the current segment at address (``.data ADDR``).

    Example:
        >>> set_data_location(0x10000100)
        >>> hex(current_data_location())
        '0x10000100'
    """
    global _next_data_location, _next_kernel_data_location
    if _in_kernel:
        _next_kernel_data_location = address
    else:
        _next_data_location = address


def current_data_location() -> int:
    """The address the next datum will be stored at.

    Example:
        >>> memory.make_memory(4096, 65536, 131072, 4096, 8192, 4096, 4096, 4096)
        >>> set_data_location(layout.DATA_BOTTOM)
        >>> store_half(7)
        >>> current_data_location() - layout.DATA_BOTTOM
        2
    """
    return _data_location()


def increment_data_location(delta: int) -> None:
    """Advance the data PC by delta bytes, growing the segment if needed.

    The segment grows in steps of 64 KB.

    Raises:
        RunError: the segment cannot grow past its limit.

    Example:
        >>> memory.make_memory(4096, 65536, 262144, 4096, 8192, 4096, 4096, 4096)
        >>> set_data_location(layout.DATA_BOTTOM + 65532)
        >>> increment_data_location(4)
        >>> current_data_location() - layout.DATA_BOTTOM, len(memory.data_segment)
        (65536, 131072)
    """
    global _next_data_location, _next_kernel_data_location
    if _in_kernel:
        _next_kernel_data_location = (_next_kernel_data_location + delta) & 0xFFFFFFFF
        if memory.kernel_data_top <= _next_kernel_data_location:
            memory.expand_kernel_data(
                _round_up_64k(_next_kernel_data_location - memory.kernel_data_top + 1)
            )
    else:
        _next_data_location = (_next_data_location + delta) & 0xFFFFFFFF
        if memory.data_top <= _next_data_location:
            memory.expand_data(_round_up_64k(_next_data_location - memory.data_top + 1))


def _round_up_64k(value: int) -> int:
    """value rounded up to a multiple of 64 KB, as a signed int (C ``(int)``).

    Example:
        >>> _round_up_64k(1), _round_up_64k(0x10000), _round_up_64k(0x10001)
        (65536, 65536, 131072)
        >>> _round_up_64k(0x7fffffff)
        -2147483648
    """
    return machine.s32((value + 0xFFFF) & ~0xFFFF)


def store_string(string: bytes, null_terminate: bool) -> None:
    """Store a ``.ascii``/``.asciiz`` string, byte by byte.

    Args:
        string: the string's bytes, escapes already decoded.
        null_terminate: store a NUL after them (``.asciiz``).

    Example:
        >>> memory.make_memory(4096, 65536, 131072, 4096, 8192, 4096, 4096, 4096)
        >>> set_data_location(layout.DATA_BOTTOM)
        >>> store_string(b"Hi", True)
        >>> store_string(b"!", False)
        >>> memory.data_segment[:5].hex()
        '4869002100'
        >>> current_data_location() - layout.DATA_BOTTOM
        4
    """
    global _data_store_depth
    at: int = _data_location()
    _data_store_depth += 1
    for byte in string:
        store_byte(machine.s8(byte))
    if null_terminate:
        store_byte(0)
    _data_store_depth -= 1
    if _data_store_depth == 0:
        assembler_event.data_string(at, len(string), null_terminate)


def store_byte(value: int) -> None:
    """Store a ``.byte``: the low 8 bits of value, at the data PC.

    Example:
        >>> memory.make_memory(4096, 65536, 131072, 4096, 8192, 4096, 4096, 4096)
        >>> set_data_location(layout.DATA_BOTTOM)
        >>> store_byte(-1)
        >>> store_byte(0x102)
        >>> memory.data_segment[:2].hex()
        'ff02'
    """
    at: int = _data_location()
    memory.write_byte(at, value)
    increment_data_location(1)
    if _data_store_depth == 0:
        assembler_event.data_byte(at, value)


def store_half(value: int) -> None:
    """Store a ``.half``, as two bytes if the PC is odd.

    Example:
        >>> memory.make_memory(4096, 65536, 131072, 4096, 8192, 4096, 4096, 4096)
        >>> set_data_location(layout.DATA_BOTTOM + 1)
        >>> store_half(0x1234)
        >>> memory.data_segment[:4].hex()
        '00341200'
    """
    global _data_store_depth
    at: int = _data_location()
    outer: bool = _data_store_depth == 0
    _data_store_depth += 1
    if _data_location() & 1:
        store_byte(value & 0xFF)
        store_byte((value >> 8) & 0xFF)
    else:
        memory.write_half(at, value)
        increment_data_location(2)
    _data_store_depth -= 1
    if outer:
        assembler_event.data_half(at, value)


def store_word(value: int) -> None:
    """Store a ``.word``, as two halves if the PC is not word-aligned.

    Example:
        >>> memory.make_memory(4096, 65536, 131072, 4096, 8192, 4096, 4096, 4096)
        >>> set_data_location(layout.DATA_BOTTOM + 2)
        >>> store_word(0x12345678)
        >>> memory.data_segment[:8].hex()
        '0000785634120000'
    """
    global _data_store_depth
    at: int = _data_location()
    outer: bool = _data_store_depth == 0
    _data_store_depth += 1
    if _data_location() & 3:
        store_half(value & 0xFFFF)
        store_half((value >> 16) & 0xFFFF)
    else:
        memory.write_word(at, value)
        increment_data_location(4)
    _data_store_depth -= 1
    if outer:
        assembler_event.data_word(at, value)


def store_double(value: float) -> None:
    """Store a ``.double`` as its two little-endian words, low word first.

    Example:
        >>> memory.make_memory(4096, 65536, 131072, 4096, 8192, 4096, 4096, 4096)
        >>> set_data_location(layout.DATA_BOTTOM)
        >>> store_double(1.0)
        >>> memory.data_segment[:8].hex()
        '000000000000f03f'
    """
    global _data_store_depth
    at: int = _data_location()
    outer: bool = _data_store_depth == 0
    _data_store_depth += 1
    low: int
    high: int
    low, high = machine.double_words(value)
    if _data_location() & 7:
        store_word(low)
        store_word(high)
    else:
        memory.write_word(_data_location(), low)
        increment_data_location(4)
        memory.write_word(_data_location(), high)
        increment_data_location(4)
    _data_store_depth -= 1
    if outer:
        assembler_event.data_double(at, value)


def store_float(value: float) -> None:
    """Store a ``.float`` (the double rounded to single precision).

    Example:
        >>> memory.make_memory(4096, 65536, 131072, 4096, 8192, 4096, 4096, 4096)
        >>> set_data_location(layout.DATA_BOTTOM)
        >>> store_float(1.0)
        >>> memory.data_segment[:4].hex()
        '0000803f'
    """
    bits: int = machine.float_bits(value)
    if _data_location() & 3:
        store_half(bits & 0xFFFF)
        store_half((bits >> 16) & 0xFFFF)
    else:
        memory.write_word(_data_location(), bits)
        increment_data_location(4)
