"""Labels and forward references (the C engine's symbol-table.c).

A label is created the first time it is mentioned.  Its address is 0 until it
is defined; an instruction or datum that uses it before then is recorded as a
"use" and patched when the definition arrives (resolve_label_uses).

The table is a hash table with the C engine's own hash function and chain
order, because ``print_symbols`` and the "undefined symbols" message list
labels in bucket order.  A Python ``dict`` gives the fast lookup; the
buckets keep the order.

Example:
    A ``.word later`` stored before ``later`` is defined is patched by the
    definition:

    >>> from spimulator_py import spim_utils
    >>> spim_utils.initialize_world(None, False)
    >>> later: Label = lookup_label("later")
    >>> record_data_uses_symbol(layout.DATA_BOTTOM, later, 0, 4)
    >>> defined: Label = record_label("later", 0x10000020, True)
    >>> hex(memory.read_word(layout.DATA_BOTTOM)), defined is later, later.uses
    ('0x10000020', True, [])
"""

from dataclasses import dataclass, field

from . import (
    assembler_event,
    console,
    data,
    machine,
    memory,
    options,
    parser,
    pseudo_op,
)
from . import (
    instruction as instruction_module,
)
from . import memory_layout as layout
from .inst import ImmediateExpression, Instruction

HASH_BITS: int = 30
LABEL_HASH_TABLE_SIZE: int = 8191


@dataclass(eq=False)
class LabelUse:
    """An instruction or datum that used a label before it was defined.

    Attributes:
        instruction_module: the instruction to patch, or None for data.
        address: where the instruction or datum is.
        offset: data only, the constant added to the label (``lab+4``).
        width: data only, the bytes stored (1, 2 or 4).

    Example:
        A ``.half lab+4`` at 0x10000000:

        >>> use: LabelUse = LabelUse(None, 0x10000000, offset=4, width=2)
        >>> use.instruction_module is None, use.offset, use.width
        (True, 4, 2)
    """

    instruction_module: Instruction | None
    address: int
    offset: int = 0
    width: int = 0


@dataclass(eq=False)
class Label:
    """A symbol (C ``label``).

    Attributes:
        name: the label's name.
        address: its address, 0 while undefined.  For a constant
            (``X = 5``) the constant's value (as an unsigned word), which
            may be 0.
        global_flag: declared ``.globl``.
        global_pointer_flag: addressed off $gp.
        constant_flag: a constant, not an address.
        uses: forward references waiting for the definition (newest first).

    Example:
        Two labels are equal only when they are the same object:

        >>> label: Label = Label("loop")
        >>> label.address, label.global_flag, label.uses
        (0, False, [])
        >>> label == Label("loop")
        False
    """

    name: str
    address: int = 0
    global_flag: bool = False
    global_pointer_flag: bool = False
    constant_flag: bool = False
    uses: list[LabelUse] = field(default_factory=list)

    def is_defined(self) -> bool:
        """Whether the symbol has its value (C ``SYMBOL_IS_DEFINED``).

        A label is defined once it has an address, and no address is 0.  A
        constant is defined whatever its value: ``ZERO = 0`` defines ZERO.

        Example:
            >>> Label("loop").is_defined(), Label("loop", 0x00400000).is_defined()
            (False, True)
            >>> Label("ZERO", 0, constant_flag=True).is_defined()
            True
        """
        return self.address != 0 or self.constant_flag


_buckets: list[list[Label]] = [[] for _ in range(LABEL_HASH_TABLE_SIZE)]
_by_name: dict[str, Label] = {}
_local_labels: list[Label] = []  # newest first, as C's linked list


def initialize_symbol_table() -> None:
    """Forget every label.

    Example:
        >>> _: Label = lookup_label("loop")
        >>> initialize_symbol_table()
        >>> label_is_defined("loop") is None, all_labels()
        (True, [])
    """
    for bucket in _buckets:
        bucket.clear()
    _by_name.clear()
    _local_labels.clear()


def hash_slot(name: str) -> int:
    """The bucket of name, computed as the C engine computes it.

    C adds each ``char`` as ``(unsigned)``, and ``char`` is signed on x86,
    so a byte >= 0x80 adds ``0xffffff80 + ...``: hence the sign fix below.

    Example:
        >>> hash_slot("main")
        6536
    """
    h: int = len(name)
    for char in name:
        code: int = ord(char)
        h = (h * 613 + (code - 256 if code >= 128 else code)) & 0xFFFFFFFF
    return (h & ((1 << HASH_BITS) - 1)) % LABEL_HASH_TABLE_SIZE


def label_is_defined(name: str) -> Label | None:
    """The label called name, or None if it has never been mentioned.

    A label that was used but has no address yet is returned too.

    Example:
        >>> initialize_symbol_table()
        >>> label_is_defined("loop") is None
        True
        >>> mentioned: Label = lookup_label("loop")
        >>> label_is_defined("loop") is mentioned
        True
    """
    return _by_name.get(name)


def lookup_label(name: str) -> Label:
    """The label called name, created (undefined) if it is new.

    Example:
        >>> initialize_symbol_table()
        >>> created: Label = lookup_label("loop")
        >>> created.name, created.address
        ('loop', 0)
        >>> lookup_label("loop") is created
        True
    """
    found: Label | None = _by_name.get(name)
    if found is not None:
        return found
    created: Label = Label(name)
    _buckets[hash_slot(name)].insert(0, created)  # new labels go first
    _by_name[name] = created
    return created


def record_label(name: str, address: int, resolve_uses: bool) -> Label:
    """Define name at address; with resolve_uses, patch its forward uses.

    A label that already has an address is reported as a parse error and
    left alone.  A label that is not global joins the file's local labels.

    Args:
        name: the label.
        address: its address (or a constant's value).
        resolve_uses: patch the instructions and data that used the label
            before this definition.

    Returns:
        Label: the label.

    Example:
        >>> initialize_symbol_table()
        >>> label: Label = record_label("main", 0x00400000, False)
        >>> label.name, hex(label.address), hex(find_symbol_address("main"))
        ('main', '0x400000', '0x400000')
    """
    label: Label = lookup_label(name)
    if not label.global_pointer_flag:
        if label.is_defined():
            pseudo_op.parse_error("Label is defined for the second time")
            return label
        label.address = address
    return _finish_definition(label, address, resolve_uses)


def record_constant(name: str, value: int) -> Label:
    """Define name as a constant (``NAME = VALUE``) and patch its uses.

    The value may be 0.  A name that already has a value is reported as a
    parse error and left alone.

    Args:
        name: the constant's name.
        value: its value, as an unsigned word.

    Returns:
        Label: the label.

    Example:
        >>> initialize_symbol_table()
        >>> zero: Label = record_constant("ZERO", 0)
        >>> zero.address, zero.constant_flag, zero.is_defined()
        (0, True, True)
    """
    label: Label = lookup_label(name)
    if not label.global_pointer_flag:
        if label.is_defined():
            pseudo_op.parse_error("Label is defined for the second time")
            return label
        label.address = value
    # before the uses are resolved: resolving asks whether the symbol is
    # defined, and for a constant equal to 0 only this flag says so
    label.constant_flag = True
    return _finish_definition(label, value, True)


def _finish_definition(label: Label, address: int, resolve_uses: bool) -> Label:
    """What follows giving a label its value.

    Tells the listeners, patches the forward uses if asked, and puts a label
    that is not global among the file's local labels.

    Args:
        label: the label that has just received its value.
        address: that value.
        resolve_uses: patch the instructions and data that used the label
            before this definition.

    Returns:
        Label: the label.
    """
    assembler_event.label_definition(address, label.name, label.global_flag)
    if resolve_uses:
        resolve_label_uses(label)
    if not label.global_flag:
        _local_labels.insert(0, label)
    return label


def make_label_global(name: str) -> Label:
    """Mark name as global (``.globl``), creating the label if it is new.

    Example:
        >>> initialize_symbol_table()
        >>> make_label_global("main").global_flag
        True
        >>> record_label("main", 0x00400000, False).global_flag
        True
    """
    label: Label = lookup_label(name)
    label.global_flag = True
    return label


def record_instruction_uses_symbol(instruction: Instruction, symbol: Label) -> None:
    """Remember that instruction uses the still-undefined symbol.

    The use records the current text address, or, inside a data directive,
    the current data address and a copy of the instruction.

    Example:
        >>> from spimulator_py import spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> jump: Instruction = Instruction()
        >>> later: Label = lookup_label("later")
        >>> record_instruction_uses_symbol(jump, later)
        >>> later.uses[0].instruction_module is jump, hex(later.uses[0].address)
        (True, '0x400000')
    """
    use: LabelUse
    if parser.data_directive:
        use = LabelUse(instruction.copy(), data.current_data_location())
    else:
        use = LabelUse(instruction, instruction_module.current_text_location())
    symbol.uses.insert(0, use)
    assembler_event.forward_ref(use.address, symbol.name)


def record_data_uses_symbol(
    location: int,
    symbol: Label,
    offset: int,
    width: int,
) -> None:
    """Remember that the width-byte datum at location holds symbol + offset.

    Example:
        >>> later: Label = Label("later")
        >>> record_data_uses_symbol(0x10000000, later, 8, 4)
        >>> use: LabelUse = later.uses[0]
        >>> use.instruction_module, hex(use.address), use.offset, use.width
        (None, '0x10000000', 8, 4)
    """
    symbol.uses.insert(0, LabelUse(None, location, offset, width))
    assembler_event.forward_ref(location, symbol.name)


def _write_data_value(at: int, value: int, width: int) -> None:
    """Store the low width bytes of value at at, little-endian, bytewise.

    Example:
        >>> memory.make_memory(4096, 65536, 65536, 4096, 8192, 4096, 4096, 4096)
        >>> _write_data_value(layout.DATA_BOTTOM + 1, 0x12345678, 2)
        >>> memory.data_segment[:4].hex()
        '00785600'
    """
    for i in range(width):
        memory.write_byte(machine.u32(at + i), (machine.u32(value) >> (8 * i)) & 0xFF)


def resolve_label_uses(symbol: Label) -> None:
    """Patch every recorded use of the now-defined symbol, then forget them.

    A datum gets the symbol's address plus the use's offset; an instruction
    gets its immediate or target from its expression.

    Example:
        A ``.half later+2`` and a ``j later``, both before the definition:

        >>> from spimulator_py import spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> later: Label = lookup_label("later")
        >>> record_data_uses_symbol(layout.DATA_BOTTOM, later, 2, 2)
        >>> jump: Instruction = Instruction(instruction_module.Tok.J_OPCODE)
        >>> jump.expression = ImmediateExpression(symbol=later)
        >>> record_instruction_uses_symbol(jump, later)
        >>> later.address = 0x00400020
        >>> resolve_label_uses(later)
        >>> hex(memory.read_half(layout.DATA_BOTTOM)), hex(jump.encoding)
        ('0x22', '0x8100008')
        >>> later.uses
        []
    """
    for use in symbol.uses:
        if use.instruction_module is None:
            _write_data_value(
                use.address,
                machine.s32(symbol.address) + use.offset,
                use.width,
            )
        else:
            _resolve_a_label_subtract(symbol, use.instruction_module, use.address)
        if (
            use.instruction_module is not None
            and layout.DATA_BOTTOM <= use.address < memory.stack_bottom
        ):
            memory.write_word(
                use.address,
                instruction_module.instruction_encode(use.instruction_module),
            )
        assembler_event.forward_resolved(
            use.address,
            symbol.name,
            machine.s32(symbol.address),
        )
    symbol.uses = []


def resolve_a_label(symbol: Label | None, instruction: Instruction) -> None:
    """Resolve instruction's expression now, at the current text or data PC.

    Example:
        >>> from spimulator_py import spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> target: Label = record_label("target", 0x00400020, False)
        >>> jump: Instruction = Instruction(instruction_module.Tok.J_OPCODE)
        >>> jump.expression = ImmediateExpression(symbol=target)
        >>> resolve_a_label(target, jump)
        >>> hex(jump.target), hex(jump.encoding)
        ('0x100008', '0x8100008')
    """
    program_counter: int = (
        data.current_data_location()
        if parser.data_directive
        else instruction_module.current_text_location()
    )
    _resolve_a_label_subtract(symbol, instruction, program_counter)


def _resolve_a_label_subtract(
    symbol: Label | None,
    instruction: Instruction,
    program_counter: int,
) -> None:
    """Fill instruction's immediate or target from its expression.

    A branch gets the word offset from program_counter, a jump the target's
    word number, anything else the expression's value; the instruction is
    then encoded.  An undefined symbol, a branch too far away, a jump to
    another 256 MB region and a value too large for the field are reported
    on stderr.

    Args:
        symbol: the label being resolved (the expression holds it too).
        instruction: the instruction to fill in.
        program_counter: the instruction's address.

    Raises:
        AssertionError: the instruction has no expression.

    Example:
        ``beq $0, $0, later`` at 0x00400010, with ``later`` four words on:

        >>> later: Label = Label("later", 0x00400020)
        >>> branch: Instruction = Instruction(instruction_module.Tok.BEQ_OPCODE)
        >>> branch.expression = ImmediateExpression(
        ...     symbol=later,
        ...     bits=-1,
        ...     program_counter_relative=True,
        ... )
        >>> _resolve_a_label_subtract(later, branch, 0x00400010)
        >>> branch.immediate, hex(branch.encoding)
        (4, '0x10000004')
    """
    expression: ImmediateExpression | None = instruction.expression
    if expression is None:
        raise AssertionError("_resolve_a_label_sub: expr is None")
    if expression.program_counter_relative:
        expression.offset = machine.s32(
            -program_counter
        )  # the instruction may have moved
    if expression.symbol is not None and not expression.symbol.is_defined():
        console.error(f"Resolving undefined symbol: {expression.symbol.name}\n")
        return
    value: int
    field_mask: int
    if instruction_module.opcode_is_branch(instruction.opcode):
        # The whole byte offset: the expression asks for its low 16 bits,
        # which would truncate a branch more than 32 KB away.
        whole: ImmediateExpression = expression.copy()
        whole.bits = 0
        word_offset: int = machine.c_divide(
            instruction_module.evaluate_immediate_expression(whole),
            4,
        )
        if options.delayed_branches:
            word_offset -= 1
        if not -32768 <= word_offset <= 32767:
            console.error(
                "Branch target is out of range (more than 128 KB away) at pc"
                f" 0x{program_counter:x}\n"
            )
        value = word_offset & 0xFFFF
        field_mask = 0xFFFF
    elif instruction_module.opcode_is_jump(instruction.opcode):
        value = instruction_module.evaluate_immediate_expression(expression)
        if machine.u32(value) & 0xF0000000 != program_counter & 0xF0000000:
            console.error(
                "Target of jump differs in high-order 4 bits from instruction pc"
                f" 0x{program_counter:x}\n"
            )
        value = (value & 0x0FFFFFFF) >> 2
        field_mask = -1
    elif instruction_module.opcode_is_load_store(instruction.opcode):
        value = instruction_module.evaluate_immediate_expression(expression)
        field_mask = 0xFFFF
        if value & 0x8000:
            # The load sign-extends its offset: add 1 to the lui's upper half.
            _compensate_lui(instruction, program_counter)
    else:
        value = instruction_module.evaluate_immediate_expression(expression)
        field_mask = 0xFFFF
    # The bits above the field: all clear or all set when the value fits.
    if machine.s32(value & ~field_mask) not in (0, machine.s32(0xFFFF0000)):
        console.error("Immediate value is too large for field: ")
        instruction_module.print_instruction(program_counter)
    if instruction_module.opcode_is_jump(instruction.opcode):
        instruction.set_target(value)
    else:
        instruction.set_immediate(value)
    instruction.set_encoding(instruction_module.instruction_encode(instruction))


def _compensate_lui(instruction: Instruction, program_counter: int) -> None:
    """Bump the matching ``lui`` before a load/store whose offset is negative.

    ``lw $t0, label`` assembles to a ``lui`` of the label's upper half and a
    load with its lower half as the offset.  The load sign-extends that
    offset, so when its bit 15 is set the ``lui`` must load one more.  The
    ``lui`` is the instruction before the load, or the one before that when
    an ``addu`` of an index register sits between them.

    Args:
        instruction: the load or store being resolved.
        program_counter: its address.

    Raises:
        AssertionError: the instruction has no expression.
    """
    if instruction.expression is None:
        raise AssertionError("_compensate_lui: inst.expr is None")
    previous: Instruction | None = memory.read_instruction(
        machine.u32(program_counter - 4)
    )
    previous_previous: Instruction | None = memory.read_instruction(
        machine.u32(program_counter - 8)
    )
    lui: int = instruction_module.Tok.LUI_OPCODE
    if (
        previous is not None
        and previous.opcode == lui
        and previous.expression is not None
        and instruction.expression.symbol is previous.expression.symbol
        and previous.immediate == 0
    ):
        previous.expression.offset += 0x10000
    elif (
        previous_previous is not None
        and previous_previous.opcode == lui
        and previous_previous.expression is not None
        and instruction.expression.symbol is previous_previous.expression.symbol
        and previous_previous.immediate == 0
    ):
        # An addu of the index register sits between the lui and the load.
        previous_previous.expression.offset += 0x10000
    else:
        pass  # no matching lui: the offset needs no compensation


def flush_local_labels(issue_undefined_warnings: bool) -> None:
    """Drop the file's non-global labels, so the next file cannot see them.

    Args:
        issue_undefined_warnings: warn on stderr about each dropped label
            that was never defined.

    Example:
        >>> initialize_symbol_table()
        >>> _: Label = make_label_global("main")
        >>> _ = record_label("main", 0x00400000, False)
        >>> _ = record_label("loop", 0x00400008, False)
        >>> flush_local_labels(False)
        >>> [label.name for label in all_labels()]
        ['main']
    """
    for label in _local_labels:
        entry: Label | None = _by_name.get(label.name)
        if entry is None:
            continue
        _buckets[hash_slot(label.name)].remove(entry)
        del _by_name[label.name]
        if issue_undefined_warnings and not entry.is_defined():
            console.error(f"Warning: local symbol {entry.name} was not defined\n")
    _local_labels.clear()


def find_symbol_address(name: str) -> int:
    """The address of the label name, or 0 if it is undefined.

    A name never seen before becomes an undefined label.

    Example:
        >>> initialize_symbol_table()
        >>> find_symbol_address("__start")
        0
        >>> label_is_defined("__start") is not None
        True
    """
    return lookup_label(name).address


def all_labels() -> list[Label]:
    """Every label, in the C engine's bucket order.

    Example:
        ``a`` hashes to bucket 710 and ``main`` to bucket 6536:

        >>> initialize_symbol_table()
        >>> _: Label = lookup_label("main")
        >>> _ = lookup_label("a")
        >>> [label.name for label in all_labels()]
        ['a', 'main']
    """
    return [label for bucket in _buckets for label in bucket]


def print_symbols() -> None:
    """List every label on stderr (the REPL's print_symbols).

    One line per label, in bucket order: ``g`` for a global label, a tab,
    the name and the address.
    """
    for label in all_labels():
        console.message(
            f"{'g\t' if label.global_flag else '\t'}{label.name}"
            f" at 0x{machine.u32(label.address):08x}\n"
        )


def undefined_symbol_string() -> str | None:
    r"""The names of the undefined labels, one per line, or None if none.

    Example:
        >>> initialize_symbol_table()
        >>> undefined_symbol_string() is None
        True
        >>> _: Label = lookup_label("printf")
        >>> _ = record_label("main", 0x00400000, False)
        >>> undefined_symbol_string()
        'printf\n'
    """
    names: str = "".join(
        f"{label.name}\n" for label in all_labels() if not label.is_defined()
    )
    return names or None
