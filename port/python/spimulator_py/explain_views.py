"""Teaching mode: a step's facts, and the views that render them.

The C engine's explain-views.c.  :func:`explain_after` gathers what one
instruction did into a :class:`StepFacts` (what it read and wrote, its C
rendering, its outcome in the student's terms), then prints it in the view
that is on:

    level 1   the C view: instructions grouped under the source's statement
              comments, one line each
    level 2   the instruction view: an outcome line, then fixed sections
    level 3   the machine view: level 2 plus the machine's rules
    encoding  the field box or the decode frames, after a step
    practice  a debugger's display, in place of the narration

The views say a thing once: a term is explained the first time it appears, a
repeated instruction prints its outcome line only, and startup code is
summarized in one line.  The design is
tasks/reference/teaching-mode-learner-model.md.  The narration goes to stderr,
wrapped at 80 columns counted in bytes.

Example:
    >>> _value_text(-40000, Depth.INSTRUCTION, False), _value_text(7, Depth.MACHINE, True)
    ('0xffff63c0', '7 (0x00000007)')
"""

import enum
from collections.abc import Callable
from dataclasses import dataclass, field

from . import console, explain, explain_source, memory, opcodes, options, traps
from . import memory_layout as layout
from . import registers as regs
from .explain_c import (
    OPERAND_TEXT_SIZE,
    Operand,
    OperandKind,
    Statement,
    StatementKind,
    branch_condition,
    fit,
    parse_statement,
    register_name,
    render_c,
    render_memory,
    statement_kind,
    statement_target,
)
from .explain_source import SourceName
from .inst import Instruction
from .machine import M32
from .opcode_table import OpType, Tok
from .registers import GENERAL_PURPOSE_REGISTER_COUNT, INTEGER_REGISTER_NAMES, cpu


class Encoding(enum.Enum):
    """The encoding view shown after a step at level 2 and above."""

    BY_LEVEL = enum.auto()  # none at 1 and 2, the box at 3, decode at 4
    OFF = enum.auto()
    BOX = enum.auto()
    DECODE = enum.auto()


class Practice(enum.Enum):
    """The practice view: a debugger's display after each step."""

    OFF = enum.auto()
    MARKED = enum.auto()  # what changed is marked
    UNMARKED = enum.auto()  # nothing is marked


class Depth(enum.IntEnum):
    """How far ``more`` has shown a step: three narration levels, two encodings."""

    C = 1
    INSTRUCTION = 2
    MACHINE = 3
    BOX = 4
    DECODE = 5


# The narration level, as -explain=N and the REPL's `explain N` set it: 0 off,
# 1 the C view, 2 the instruction view, 3 the machine view with the field box,
# 4 the machine view with the decode frames.
level: int = 0
encoding: Encoding = Encoding.BY_LEVEL
practice: Practice = Practice.OFF

WRAP_WIDTH: int = 80
NARRATION_TEXT_SIZE: int = 160
READ_MAX: int = 3


def explain_active() -> bool:
    """True when any view is on."""
    return (
        level > 0
        or practice != Practice.OFF
        or encoding in (Encoding.BOX, Encoding.DECODE)
    )


# --- a step's facts -----------------------------------------------------------


@dataclass
class RegisterFact:
    """A register a step read or wrote, before and after it.

    Attributes:
        number: the register.
        before: its value before the step.
        after: its value after.
    """

    number: int
    before: int
    after: int


@dataclass
class StepFacts:
    """What one instruction did (C ``step_facts``).

    Attributes:
        instruction: the instruction.
        program_counter: its address.
        next_program_counter: the PC after it.
        execution_count: how many times this instruction has now run.
        file: the registered source file it came from.
        line: its source line, or 0.
        has_source: the source line parsed.
        source_text: the instruction as the student wrote it.
        source: the source line as a statement.
        ends_line: it is the last real instruction its source line became.
        part: its 1-based place among them.
        part_count: how many real instructions the line became.
        from_pseudo: the source line is a pseudo-instruction.
        real_text: the real instruction, as text.
        real: the real instruction, as a statement.
        has_real: its operands could be rebuilt.
        reads: the registers it read.
        reads_memory: it is a load.
        writes: every register that changed, plus its destination.
        writes_memory: it is a store that finished.
        memory_address: the memory it read or wrote.
        memory_width: 1, 2 or 4; 0 when it touched no memory.
        memory_base: the base register.
        memory_offset: the offset.
        memory_before: the memory before.
        memory_after: the memory after.
        high_changed: HI changed.
        low_changed: LO changed.
        line_registers: the registers when its source line began.
        transfers: control did not fall through to the next instruction.
        in_delay_slot: it ran between a branch and the branch's effect.
        is_syscall: it is a syscall.
        syscall_number: the $v0 it began with.
        raised_exception: it raised an exception.
        exception_code: the Cause register's code.
        real_c: the real instruction in C, or "".
        source_c: the source line in C, or "".
        real_outcome: the real instruction's outcome.
        line_outcome: the source line's outcome.
    """

    instruction: Instruction
    program_counter: int = 0
    next_program_counter: int = 0
    execution_count: int = 0
    file: int = 0
    line: int = 0
    has_source: bool = False
    source_text: str = ""
    source: Statement = field(default_factory=Statement)
    ends_line: bool = True
    part: int = 1
    part_count: int = 1
    from_pseudo: bool = False
    real_text: str = ""
    real: Statement = field(default_factory=Statement)
    has_real: bool = False
    reads: list[RegisterFact] = field(default_factory=list)
    reads_memory: bool = False
    writes: list[RegisterFact] = field(default_factory=list)
    writes_memory: bool = False
    memory_address: int = 0
    memory_width: int = 0
    memory_base: int = 0
    memory_offset: int = 0
    memory_before: int = 0
    memory_after: int = 0
    high_changed: bool = False
    low_changed: bool = False
    line_registers: list[int] = field(default_factory=list)
    transfers: bool = False
    in_delay_slot: bool = False
    is_syscall: bool = False
    syscall_number: int = 0
    raised_exception: bool = False
    exception_code: int = 0
    real_c: str = ""
    source_c: str = ""
    real_outcome: str = ""
    line_outcome: str = ""


# --- session state ------------------------------------------------------------

_last_step: StepFacts | None = None
_last_depth: Depth = Depth.C

# The registers when the current source line's first instruction began.
_line_start_registers: list[int] = [0] * GENERAL_PURPOSE_REGISTER_COUNT

# How many times each instruction has run, by address (and each loop's passes,
# by its top's address with the low bit set).
_run_counts: dict[int, int] = {}

# The steps not narrated since the last narrated one.
_skipped_count: int = 0
_skipped_startup: bool = False
_skipped_kernel: bool = False
_skipped_routine: SourceName | None = None
_user_code_has_run: bool = False

# What the C view printed last, to know when a heading is due.
_shown_file: int = 0
_shown_heading_line: int = -1
_shown_statement_line: int = -1
_shown_routine: SourceName | None = None
_pass_announced: bool = False

_preamble_shown: set[Depth] = set()

# Who takes each step's facts in place of the text narration, or None.
_recorder: Callable[[StepFacts], None] | None = None


def record_steps(recorder: Callable[[StepFacts], None] | None) -> None:
    """Hand every step's facts to recorder instead of printing the narration.

    A graphical front end reads the facts this way.  The count of each
    instruction's runs starts again.  The teaching mode must be on
    (:data:`level`) for a step to be recorded.

    Args:
        recorder: called with each step's facts, its outcomes described; None
            to print the narration again.
    """
    global _recorder
    _recorder = recorder
    _run_counts.clear()


# `watch`: the register (WATCH_NONE for none) or the C variable ("" for none)
# whose steps alone are narrated.
WATCH_NONE: int = -1
_watch_register: int = WATCH_NONE
_watch_variable: str = ""

# -explain-only: the routines to narrate; none means every routine of the
# user's files.
ONLY_MAX: int = 16
_only_routines: list[str] = []


def explain_only(labels: str) -> None:
    """-explain-only=LABELS: narrate only the routines named, comma-separated.

    Example:
        >>> explain_only(",main,,total")
        >>> _only_routines
        ['main', 'total']
        >>> _only_routines.clear()
    """
    for name in labels.split(","):
        if name != "" and len(_only_routines) < ONLY_MAX:
            _only_routines.append(name)


# --- output helpers -----------------------------------------------------------


def _say(text: str) -> None:
    """Write narration to stderr, cut to C's 1024-byte buffer."""
    console.message(fit(text, 1024))


def _say_wrapped(first: str, rest: str, text: str) -> None:
    """Print text wrapped to WRAP_WIDTH columns, counted in bytes.

    Args:
        first: what goes before the first line.
        rest: what goes before the others (spaces, as wide).
        text: the text; a newline in it is a space.
    """
    width: int = WRAP_WIDTH - len(first)
    prefix: str = first
    at: int = 0
    end: int = len(text)
    while True:
        while at < end and text[at] in " \n":
            at += 1
        if at >= end:
            break
        # Take words while they fit.
        line: str = ""
        while at < end:
            word_end: int = at
            while word_end < end and text[word_end] not in " \n":
                word_end += 1
            word_length: int = word_end - at
            needed: int = word_length if line == "" else len(line) + 1 + word_length
            if needed > width and line != "":
                break
            if line != "":
                line += " "
            line += text[at : at + min(word_length, WRAP_WIDTH - len(line))]
            at = word_end
            while at < end and text[at] in " \n":
                at += 1
        _say(f"{prefix}{line}\n")
        prefix = rest


def _looks_like_address(value: int) -> bool:
    """True when value lies in a part of a segment in use.

    The text, data or stack segments' used parts, or the kernel's.
    """
    address: int = value & M32
    return (
        layout.TEXT_BOTTOM <= address <= memory.text_top
        or layout.DATA_BOTTOM <= address <= memory.data_top
        or memory.stack_bottom <= address <= layout.STACK_TOP
        or layout.KERNEL_TEXT_BOTTOM <= address <= memory.kernel_text_top
        or layout.KERNEL_DATA_BOTTOM <= address <= memory.kernel_data_top
    )


def _reads_as_bits(value: int) -> bool:
    """True when value is better read in hex: too large to be a count."""
    return value < -32768 or value > 65535


def _value_text(value: int, depth: Depth, with_hex: bool) -> str:
    """Value as the view at depth shows it.

    An address in hex (or, in the C view, by the words "an address"), a number
    in decimal, with its hex beside it when with_hex at the machine level.
    """
    if _looks_like_address(value):
        return "an address" if depth == Depth.C else f"0x{value & M32:08x}"
    elif _reads_as_bits(value):
        return f"0x{value & M32:08x}"
    elif with_hex and depth >= Depth.MACHINE:
        return f"{value} (0x{value & M32:08x})"
    else:
        return str(value)


# --- where an instruction came from --------------------------------------------


def _source_line_number(instruction: Instruction) -> int:
    """The line of its source file instruction came from, or 0."""
    return instruction.source_line_number if instruction.source_file != 0 else 0


def _locate(address: int) -> tuple[int, int] | None:
    """The file and line of the instruction at address.

    Returns:
        tuple[int, int] | None: None when there is no instruction there or it
        has no source line.
    """
    found: bool
    instruction: Instruction | None
    found, instruction = memory.peek_instruction(address & M32)
    if not found or instruction is None:
        return None
    line: int = _source_line_number(instruction)
    return (instruction.source_file, line) if line != 0 else None


def _address_name(address: int) -> str:
    """A name for address in an operand: the label defined there, else hex."""
    place: tuple[int, int] | None = _locate(address)
    name: SourceName | None = (
        explain_source.label(*place) if place is not None else None
    )
    return name if name is not None else f"0x{address & M32:08x}"


def _place_name(address: int) -> str:
    """Say "line N", or what else to call the instruction at address."""
    found: bool
    instruction: Instruction | None
    found, instruction = memory.peek_instruction(address & M32)
    place: tuple[int, int] | None = _locate(address)
    if (
        found
        and instruction is not None
        and instruction.source_file != 0
        and explain_source.is_startup(instruction.source_file)
    ):
        return "the startup code"
    elif place is None:
        return f"0x{address & M32:08x}"
    elif explain_source.is_startup(place[0]):
        return "the startup code"
    else:
        return fit(f"line {place[1]}", 48)


def _count_run(address: int) -> int:
    """Count one more run of the instruction at address; return the count."""
    count: int = _run_counts.get(address, 0) + 1
    _run_counts[address] = count
    return count


# --- the real instruction as a statement ----------------------------------------


def _register_operand(number: int) -> Operand:
    """A register operand, written ``$name``."""
    return Operand(OperandKind.REGISTER, f"${register_name(number)}", number)


def _number_operand(number: int) -> Operand:
    """A number operand, written in decimal."""
    return Operand(OperandKind.NUMBER, str(number), -1, number)


def _label_operand(address: int) -> Operand:
    """A label operand: the label at address, or the address in hex."""
    return Operand(OperandKind.LABEL, fit(_address_name(address), OPERAND_TEXT_SIZE))


def _describe_real(facts: StepFacts, before: explain.Snapshot) -> None:
    """Rebuild facts.real from the instruction's fields; note what it reads.

    Leaves has_real False for an operand shape the narration does not render
    (floating point, coprocessor).
    """
    instruction: Instruction = facts.instruction
    row: opcodes.OpcodeRow | None = opcodes.ROW_BY_TOKEN.get(instruction.opcode)
    real: Statement = Statement(row.name if row is not None else "?")
    facts.real = real
    facts.has_real = row is not None
    if row is None:
        return
    source: int = instruction.source_register
    target: int = instruction.target_register
    destination: int = instruction.destination_register
    immediate: int = (
        instruction.immediate & 0xFFFF
        if instruction.opcode
        in (Tok.ANDI_OPCODE, Tok.ORI_OPCODE, Tok.XORI_OPCODE, Tok.LUI_OPCODE)
        else instruction.immediate
    )
    # The registers the instruction reads, in operand order; -1 for none.
    reads: list[int] = [-1, -1, -1]
    # The address a branch goes to when taken, as the executor computes it.
    branch_target: int = (
        before.program_counter
        + (instruction.immediate << 2)
        + (4 if options.delayed_branches else 0)
    ) & M32
    match row.kind:
        case OpType.DESTINATION_REGISTER_SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION:
            real.operands = [
                _register_operand(destination),
                _register_operand(source),
                _register_operand(target),
            ]
            reads[0], reads[1] = source, target
        case OpType.DESTINATION_REGISTER_TARGET_REGISTER_SOURCE_REGISTER_INSTRUCTION:
            real.operands = [
                _register_operand(destination),
                _register_operand(target),
                _register_operand(source),
            ]
            reads[0], reads[1] = target, source
        case OpType.DESTINATION_REGISTER_TARGET_REGISTER_SHIFT_AMOUNT_INSTRUCTION:
            real.operands = [
                _register_operand(destination),
                _register_operand(target),
                _number_operand(instruction.shift_amount),
            ]
            reads[0] = target
        case OpType.TARGET_REGISTER_SOURCE_REGISTER_IMMEDIATE_INSTRUCTION:
            real.operands = [
                _register_operand(target),
                _register_operand(source),
                _number_operand(immediate),
            ]
            reads[0] = source
        case OpType.TARGET_REGISTER_IMMEDIATE_INSTRUCTION:
            upper: Operand = _number_operand(immediate)
            # lui's operand is half of an address or a bit pattern.
            upper.text = f"0x{immediate & M32:x}"
            real.operands = [_register_operand(target), upper]
        case OpType.TARGET_REGISTER_ADDRESS_INSTRUCTION:
            real.operands = [
                _register_operand(target),
                Operand(
                    OperandKind.MEMORY,
                    f"{instruction.immediate}(${register_name(source)})",
                    source,
                    instruction.immediate,
                ),
            ]
            reads[0] = source
        case OpType.SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION:
            real.operands = [_register_operand(source), _register_operand(target)]
            reads[0], reads[1] = source, target
        case OpType.DESTINATION_REGISTER_INSTRUCTION:
            real.operands = [_register_operand(destination)]
        case OpType.SOURCE_REGISTER_INSTRUCTION:
            real.operands = [_register_operand(source)]
            reads[0] = source
        case OpType.DESTINATION_REGISTER_SOURCE_REGISTER_INSTRUCTION:
            real.operands = [_register_operand(destination), _register_operand(source)]
            reads[0] = source
        case OpType.BRANCH_SOURCE_REGISTER_LABEL_INSTRUCTION:
            real.operands = [_register_operand(source), _label_operand(branch_target)]
            reads[0] = source
        case OpType.BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION:
            real.operands = [
                _register_operand(source),
                _register_operand(target),
                _label_operand(branch_target),
            ]
            reads[0], reads[1] = source, target
        case OpType.J_TYPE_INSTRUCTION:
            # The top four bits of the PC above the 26-bit word index.
            real.operands = [
                _label_operand(
                    (before.program_counter & 0xF0000000)
                    | ((instruction.target << 2) & M32),
                ),
            ]
        case OpType.NO_ARGUMENT_TYPE_INSTRUCTION:
            pass
        case _:
            # Floating-point and coprocessor operands: the step is narrated
            # without a C rendering or a read list.
            facts.has_real = False

    # A store reads the register it stores.
    if instruction.opcode in (Tok.SW_OPCODE, Tok.SH_OPCODE, Tok.SB_OPCODE):
        reads[1] = target

    for number in reads:
        # $zero is not worth listing.
        if number > 0 and all(fact.number != number for fact in facts.reads):
            facts.reads.append(
                RegisterFact(
                    number, before.registers[number], before.registers[number]
                ),
            )

    text: str = real.mnemonic
    for index, operand in enumerate(real.operands):
        if len(text) >= NARRATION_TEXT_SIZE:
            break
        text += (" " if index == 0 else ", ") + operand.text
    facts.real_text = fit(text, NARRATION_TEXT_SIZE)


def _nominal_destination(facts: StepFacts) -> int:
    """The register the instruction writes even when the value is unchanged.

    Returns:
        int: the register, or -1 when it has none.
    """
    if (
        not facts.has_real
        or facts.real.count == 0
        or facts.real.operands[0].kind != OperandKind.REGISTER
    ):
        return -1
    match statement_kind(facts.real):
        case StatementKind.PLAIN:
            # mult, div and mthi/mtlo write HI/LO, not their first operand.
            writes_high_low: bool = facts.instruction.opcode in (
                Tok.MULT_OPCODE,
                Tok.MULTU_OPCODE,
                Tok.DIV_OPCODE,
                Tok.DIVU_OPCODE,
                Tok.MTHI_OPCODE,
                Tok.MTLO_OPCODE,
            )
            return (
                -1
                if writes_high_low or facts.real.mnemonic == "nop"
                else facts.real.operands[0].register_number
            )
        case _:
            return -1


# --- outcomes -----------------------------------------------------------------


def _register_change(
    number: int,
    before: int,
    after: int,
    self_read: bool,
    depth: Depth,
) -> str:
    """How register number changed, as the view at depth writes it.

    Args:
        number: the register.
        before: its old value.
        after: its new value.
        self_read: the instruction also read it, so the old value matters.
        depth: the view.
    """
    old_text: str = _value_text(before, depth, False)
    new_text: str = _value_text(after, depth, False)
    if self_read and before != after and old_text != new_text:
        return f"{INTEGER_REGISTER_NAMES[number]}: {old_text} -> {new_text}"
    return f"{INTEGER_REGISTER_NAMES[number]} = {new_text}"


def _statement_uses(statement: Statement, number: int, start: int) -> bool:
    """True when statement names register number among its operands from start.

    A memory operand's base counts.
    """
    return any(
        operand.kind in (OperandKind.REGISTER, OperandKind.MEMORY)
        and operand.register_number == number
        for operand in statement.operands[start:]
    )


def _memory_operand(statement: Statement) -> Operand | None:
    """The memory operand of a load or store statement (its second), or None."""
    if statement.count == 2 and statement.operands[1].kind in (
        OperandKind.MEMORY,
        OperandKind.LABEL,
    ):
        return statement.operands[1]
    return None


def _is_print(byte: int) -> bool:
    """C ``isprint`` in the C locale."""
    return 0x20 <= byte < 0x7F


def _syscall_outcome(facts: StepFacts, before: explain.Snapshot) -> str:
    """What the system call in facts did, in a few words."""
    argument: int = before.registers[regs.ARGUMENT_REGISTER_0]
    result: int = cpu.general_purpose_registers[regs.VALUE_REGISTER_0]
    match facts.syscall_number:
        case 1:
            return f'printed "{argument}"'
        case 4:
            # The string, with what cannot be shown escaped, up to a length that
            # keeps the outcome on its line.
            shown_max: int = 32
            out: str = 'printed "'
            index: int = 0
            while index < shown_max and len(out) + 8 < NARRATION_TEXT_SIZE:
                byte: int = explain.peek((argument + index) & M32, 1)
                if byte == 0:
                    break
                if byte == 0x0A:
                    out += "\\n"
                elif byte == 0x09:
                    out += "\\t"
                elif _is_print(byte):
                    out += chr(byte)
                else:
                    out += f"\\x{byte:02x}"
                if index == shown_max - 1:
                    out += "..."
                index += 1
            return fit(out + '"', NARRATION_TEXT_SIZE)
        case 11:
            character: int = argument & 0xFF
            if _is_print(character):
                return f"printed '{chr(character)}'"
            return f"printed the character {character}"
        case 5:
            return f"read the number {result} into v0"
        case 12:
            return f"read a character into v0 ({result})"
        case 8:
            return "read a line into the buffer a0 points to"
        case 10 | 17:
            return "the program ended"
        case _:
            return f"ran system call {facts.syscall_number}; v0 = {result}"


# The system calls as C calls, using the names of the demos' examples/src/io.h
# and os.h.
_SYSCALL_C: dict[int, str] = {
    1: "print_int(a0);",
    4: "print_string(a0);",
    11: "print_char(a0);",
    5: "v0 = read_int();",
    12: "v0 = read_char();",
    8: "read_string(a0, a1);",
    10: "os_exit(0);",
    17: "os_exit(a0);",
    13: "v0 = open(a0, a1, a2);",
    14: "v0 = read(a0, a1, a2);",
    15: "v0 = write(a0, a1, a2);",
    16: "close(a0);",
    9: "v0 = sbrk(a0);",
}

_EXCEPTION_NAMES: dict[int, str] = {
    4: "an address error on a load",
    5: "an address error on a store",
    6: "a bad instruction address",
    7: "a bad data address",
    9: "a breakpoint",
    10: "a reserved instruction",
    12: "an arithmetic overflow",
    13: "a trap",
}


def _join(parts: list[str]) -> str:
    """The parts, ", "-separated."""
    return ", ".join(parts)


def _describe_outcome(
    facts: StepFacts,
    statement: Statement,
    registers: list[int],
    before: explain.Snapshot,
    depth: Depth,
) -> str:
    """The outcome of statement, one of the two a step has.

    Args:
        facts: the step.
        statement: the real instruction, or its source line.
        registers: the registers before the real instruction, or when the
            source line began.
        before: the snapshot.
        depth: the view the outcome is written for.
    """
    out: str
    next_place: str = _place_name(facts.next_program_counter)
    kind: StatementKind = (
        StatementKind.SYSCALL if facts.is_syscall else statement_kind(statement)
    )
    match kind:
        case StatementKind.BRANCH:
            target: str | None = statement_target(statement)
            condition_text: str
            holds: bool
            condition: tuple[str, bool] | None = branch_condition(
                statement,
                registers,
                depth != Depth.C,
            )
            if condition is None:
                condition_text, holds = "the condition", facts.transfers
            else:
                condition_text, holds = condition
            condition_text = fit(condition_text, NARRATION_TEXT_SIZE)
            if depth == Depth.C:
                out = (
                    f"{condition_text} is true: go to {target}"
                    if holds
                    else f"{condition_text} is false: go on"
                )
            else:
                out = (
                    f"taken: {condition_text} is true, so {next_place} runs next"
                    if holds
                    else f"not taken: {condition_text} is false, so {next_place} runs next"
                )
        case StatementKind.GOTO:
            out = f"go to {statement_target(statement)} ({next_place})"
        case StatementKind.CALL:
            call_target: str | None = statement_target(statement)
            out = (
                f"call {call_target} ({next_place})"
                if call_target is not None
                else f"call the routine at {next_place}"
            )
        case StatementKind.RETURN:
            out = (
                f"return to {next_place}"
                if statement.operand(0).register_number == 31
                else f"go to {next_place}"
            )
        case StatementKind.SYSCALL:
            out = _syscall_outcome(facts, before)
        case StatementKind.STORE | StatementKind.PLAIN | StatementKind.UNKNOWN:
            # The registers the statement names that changed, and its
            # destination even when that kept its value.
            destination: int = (
                statement.operands[0].register_number
                if kind == StatementKind.PLAIN
                and statement.count > 0
                and statement.operands[0].kind == OperandKind.REGISTER
                else -1
            )
            parts: list[str] = []
            for number in range(1, GENERAL_PURPOSE_REGISTER_COUNT):
                now: int = cpu.general_purpose_registers[number]
                changed: bool = now != registers[number]
                named: bool = _statement_uses(statement, number, 0)
                is_destination: bool = number == destination and len(facts.writes) > 0
                if (changed and (named or kind == StatementKind.UNKNOWN)) or (
                    is_destination and _nominal_destination(facts) >= 0
                ):
                    parts.append(
                        _register_change(
                            number,
                            registers[number],
                            now,
                            _statement_uses(statement, number, 1),
                            depth,
                        ),
                    )
            if facts.writes_memory:
                memory_operand: Operand | None = _memory_operand(statement)
                place: str = (
                    fit(
                        render_memory(
                            statement.mnemonic,
                            memory_operand,
                            facts.file,
                            facts.line,
                        ),
                        NARRATION_TEXT_SIZE,
                    )
                    if memory_operand is not None
                    else "memory"
                )
                old_text: str = _value_text(facts.memory_before, depth, False)
                new_text: str = _value_text(facts.memory_after, depth, False)
                if facts.memory_before != facts.memory_after and old_text != new_text:
                    parts.append(f"{place}: {old_text} -> {new_text}")
                else:
                    parts.append(f"{place} = {new_text}")
            # A multiply or divide is for its HI and LO, changed or not.
            sets_high_low: bool = statement.count == 2 and (
                statement.mnemonic.startswith("mult")
                or statement.mnemonic.startswith("div")
            )
            if facts.low_changed or facts.high_changed or sets_high_low:
                parts.append(
                    f"lo = {cpu.multiply_divide_low}, hi = {cpu.multiply_divide_high}",
                )
            out = fit(_join(parts), NARRATION_TEXT_SIZE)
            if out == "":
                out = (
                    "(no register changed)"
                    if kind == StatementKind.UNKNOWN
                    else "nothing changed"
                )
        case _:
            raise AssertionError(f"_describe_outcome: unknown statement kind {kind}")
    if facts.raised_exception:
        code: int = facts.exception_code
        out = (
            f"exception {code} ({_EXCEPTION_NAMES.get(code, 'an exception')}): "
            "the instruction did not finish"
        )
    return fit(out, NARRATION_TEXT_SIZE)


# --- gathering ------------------------------------------------------------------

_DELAYED_KINDS: tuple[int, ...] = (
    OpType.BRANCH_SOURCE_REGISTER_LABEL_INSTRUCTION,
    OpType.BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION,
    OpType.J_TYPE_INSTRUCTION,
)

_MEMORY_ACCESS: dict[int, tuple[int, bool]] = {
    Tok.LW_OPCODE: (4, False),
    Tok.LH_OPCODE: (2, False),
    Tok.LHU_OPCODE: (2, False),
    Tok.LB_OPCODE: (1, False),
    Tok.LBU_OPCODE: (1, False),
    Tok.SW_OPCODE: (4, True),
    Tok.SH_OPCODE: (2, True),
    Tok.SB_OPCODE: (1, True),
}


def _gather(instruction: Instruction) -> StepFacts:
    """What instruction, which has just run, did."""
    global _line_start_registers
    before: explain.Snapshot = explain.save_snapshot()
    facts: StepFacts = StepFacts(
        instruction,
        program_counter=before.program_counter,
        next_program_counter=cpu.program_counter,
        file=instruction.source_file,
        line=_source_line_number(instruction),
    )
    facts.execution_count = _count_run(facts.program_counter)
    facts.transfers = facts.next_program_counter != (facts.program_counter + 4) & M32
    facts.raised_exception = traps.exception_occurred
    # With delayed branches the instruction after a branch or jump runs, and is
    # narrated, before the branch is.
    if options.delayed_branches:
        found: bool
        previous: Instruction | None
        found, previous = memory.peek_instruction((facts.program_counter - 4) & M32)
        if found and previous is not None:
            row: opcodes.OpcodeRow | None = opcodes.ROW_BY_TOKEN.get(previous.opcode)
            facts.in_delay_slot = previous.opcode in (
                Tok.JR_OPCODE,
                Tok.JALR_OPCODE,
            ) or (row is not None and row.kind in _DELAYED_KINDS)
    facts.exception_code = regs.exception_code()

    # The real instructions one source line became sit next to each other, so
    # the instruction's place among them is counted from its neighbors.
    if facts.line != 0:
        here: tuple[int, int] = (facts.file, facts.line)
        at: int = facts.program_counter
        while _locate((at - 4) & M32) == here:
            at = (at - 4) & M32
            facts.part += 1
        facts.part_count = facts.part
        at = facts.program_counter
        while _locate((at + 4) & M32) == here:
            at = (at + 4) & M32
            facts.part_count += 1
        facts.ends_line = facts.part == facts.part_count
    facts.from_pseudo = (
        instruction.expansion_of is not None and instruction.expansion_of_pseudo
    )
    if facts.part <= 1:
        _line_start_registers = list(before.registers)
    facts.line_registers = list(_line_start_registers)

    line_text: str | None = explain_source.line_text(facts.file, facts.line)
    if line_text is not None:
        source: Statement | None
        source, facts.source_text = parse_statement(fit(line_text, 512))
        if source is not None:
            facts.source = source
            facts.has_source = True
        else:
            facts.source_text = ""

    _describe_real(facts, before)

    # Memory: a load reads it, a store writes it.
    access: tuple[int, bool] | None = _MEMORY_ACCESS.get(instruction.opcode)
    if access is not None:
        width: int
        is_store: bool
        width, is_store = access
        facts.memory_width = width
        facts.memory_base = instruction.source_register
        facts.memory_offset = instruction.immediate
        facts.memory_address = (
            before.registers[facts.memory_base] + facts.memory_offset
        ) & M32
        facts.memory_after = explain.peek(facts.memory_address, width)
        facts.memory_before = before.memory_value if is_store else facts.memory_after
        facts.reads_memory = not is_store
        facts.writes_memory = is_store and not facts.raised_exception

    # Writes: every register that changed, and the destination.
    destination: int = _nominal_destination(facts)
    registers: list[int] = cpu.general_purpose_registers
    for number in range(1, GENERAL_PURPOSE_REGISTER_COUNT):
        if registers[number] != before.registers[number] or (
            number == destination and not facts.raised_exception
        ):
            facts.writes.append(
                RegisterFact(number, before.registers[number], registers[number]),
            )
    facts.high_changed = cpu.multiply_divide_high != before.multiply_divide_high
    facts.low_changed = cpu.multiply_divide_low != before.multiply_divide_low

    facts.is_syscall = instruction.opcode == Tok.SYSCALL_OPCODE
    facts.syscall_number = before.registers[regs.VALUE_REGISTER_0]

    # The C renderings.
    if facts.is_syscall:
        facts.real_c = _SYSCALL_C.get(facts.syscall_number, "")
        facts.source_c = facts.real_c
    else:
        if facts.has_real:
            facts.real_c = render_c(facts.real, facts.file, facts.line) or ""
        if facts.has_source:
            facts.source_c = render_c(facts.source, facts.file, facts.line) or ""
    return facts


def _describe_outcomes(facts: StepFacts, depth: Depth) -> None:
    """Fill facts' two outcomes for the view at depth.

    A line the narration cannot read as C takes the real instruction's outcome.
    """
    before: explain.Snapshot = explain.save_snapshot()
    facts.real_outcome = _describe_outcome(
        facts,
        facts.real,
        before.registers,
        before,
        depth,
    )
    if facts.has_source and (
        facts.is_syscall or statement_kind(facts.source) != StatementKind.UNKNOWN
    ):
        facts.line_outcome = _describe_outcome(
            facts,
            facts.source,
            facts.line_registers,
            before,
            depth,
        )
    else:
        facts.line_outcome = facts.real_outcome


# --- what is narrated -------------------------------------------------------------


def _routine_of(facts: StepFacts) -> SourceName | None:
    """The routine facts' instruction belongs to, or None."""
    return explain_source.routine(facts.file, facts.line) if facts.line != 0 else None


def _touches_watch(facts: StepFacts) -> bool:
    """True when the step touches what ``watch`` names, or nothing is watched.

    It reads or writes the register, or its load or store names the variable,
    as the SYMBOL TABLE or a data label gives it.
    """
    if _watch_register != WATCH_NONE:
        return any(fact.number == _watch_register for fact in facts.reads) or any(
            fact.number == _watch_register for fact in facts.writes
        )
    elif _watch_variable != "":
        if facts.memory_width == 0:
            return False
        name: str | None = (
            explain_source.variable(facts.file, facts.line, facts.real.operand(1).text)
            if facts.has_real
            else None
        )
        memory_operand: Operand | None = (
            _memory_operand(facts.source) if facts.has_source else None
        )
        if name is None and memory_operand is not None:
            name = explain_source.variable(facts.file, facts.line, memory_operand.text)
            if name is None and memory_operand.kind == OperandKind.LABEL:
                name = memory_operand.text
        return name is not None and name == _watch_variable
    else:
        return True


def _is_narrated(facts: StepFacts) -> bool:
    """True when the step is narrated in full.

    It touches what ``watch`` names, and it is in a routine -explain-only
    names, or with no such list, anywhere outside the startup files.
    """
    if not _touches_watch(facts):
        return False
    elif not _only_routines:
        return not explain_source.is_startup(facts.file)
    else:
        routine: SourceName | None = _routine_of(facts)
        return routine is not None and routine in _only_routines


def _ends_skipped_run(facts: StepFacts) -> bool:
    """True when the step, not narrated, is another kind of code than the run.

    The run of skipped steps before it (the startup code, the exception
    handler, or one routine) is then to be summarized first.
    """
    return _skipped_count > 0 and (
        explain_source.is_startup(facts.file) != _skipped_startup
        or (facts.program_counter >= layout.KERNEL_TEXT_BOTTOM) != _skipped_kernel
        or _routine_of(facts) is not _skipped_routine
    )


def _note_skipped(facts: StepFacts) -> None:
    """Count a step that is not narrated."""
    global _skipped_count, _skipped_startup, _skipped_kernel, _skipped_routine
    global _user_code_has_run
    if _skipped_count == 0:
        _skipped_startup = explain_source.is_startup(facts.file)
        _skipped_kernel = facts.program_counter >= layout.KERNEL_TEXT_BOTTOM
        _skipped_routine = _routine_of(facts)
    _skipped_count += 1
    if not _skipped_startup and not _skipped_kernel:
        _user_code_has_run = True


def _flush_skipped(at_exit: bool) -> None:
    """Say in one line what ran without narration.

    Args:
        at_exit: the program is ending.
    """
    global _skipped_count, _shown_heading_line
    if _skipped_count == 0:
        return
    count: int = _skipped_count
    plural: str = "" if count == 1 else "s"
    if _skipped_kernel:
        _say(f"[the exception handler ran {count} instruction{plural}]\n")
    elif _skipped_startup and not _user_code_has_run:
        _say(
            f"[startup code: {count} instruction{plural} set up argc and argv, "
            "then called main]\n",
        )
    elif _skipped_startup and at_exit:
        _say(
            f"[exit code: {count} instruction{plural} passed main's return value "
            "to the exit system call]\n",
        )
    elif _skipped_routine is not None:
        _say(f"[{_skipped_routine} ran {count} instruction{plural}, not narrated]\n")
    else:
        _say(f"[{count} instruction{plural} ran, not narrated]\n")
    _skipped_count = 0
    # A heading is due again after the interruption.
    _shown_heading_line = -1


# --- the glossary -------------------------------------------------------------------


class _Term(enum.IntEnum):
    """The terms the narration explains the first time each appears."""

    PROGRAM_COUNTER = 0
    ZERO = enum.auto()
    ASSEMBLER_TEMPORARY = enum.auto()
    VALUE_REGISTER = enum.auto()
    ARGUMENT_REGISTER = enum.auto()
    RETURN_ADDRESS = enum.auto()
    STACK_POINTER = enum.auto()
    FRAME_POINTER = enum.auto()
    PSEUDO_INSTRUCTION = enum.auto()
    EXPANDED = enum.auto()
    LABEL = enum.auto()
    BASE_OFFSET = enum.auto()
    SIZED_TYPE = enum.auto()
    SYSCALL = enum.auto()
    HIGH_LOW = enum.auto()
    SIGN_EXTENSION = enum.auto()
    OVERFLOW_TRAP = enum.auto()
    ALIGNMENT = enum.auto()
    DELAY_SLOT = enum.auto()
    OPERAND_NAMES = enum.auto()
    TEXTBOOK = enum.auto()


# Each term: the lowest level that may use it, its name, and its text.
# tests/explain-glossary.tsv lists the same terms for the test that checks no
# view uses one above its level.
_GLOSSARY: dict[_Term, tuple[int, str, str]] = {
    _Term.PROGRAM_COUNTER: (
        2,
        "PC",
        "the program counter, the address of the instruction that runs next. "
        "Addresses are written in hex (0x...).",
    ),
    _Term.ZERO: (
        2,
        "$zero",
        "a register that always holds 0; writing to it changes nothing.",
    ),
    _Term.ASSEMBLER_TEMPORARY: (
        2,
        "$at",
        "the assembler's scratch register. It appears in the instructions the "
        "assembler writes for you; you never write to it.",
    ),
    _Term.VALUE_REGISTER: (
        2,
        "$v0",
        "holds a function's return value, and the number of the system call a "
        "`syscall` asks for.",
    ),
    _Term.ARGUMENT_REGISTER: (
        2,
        "$a0",
        "$a0 to $a3 carry the arguments of a function call or a system call.",
    ),
    _Term.RETURN_ADDRESS: (
        2,
        "$ra",
        "the return address: `jal` puts the address of the instruction after the "
        "call here, and `jr $ra` goes back to it.",
    ),
    _Term.STACK_POINTER: (
        2,
        "$sp",
        "the stack pointer: the address of the lowest word of the stack, which is the newest one. The stack grows downward, toward lower addresses: a function makes room for its variables by subtracting from $sp, and gives the room back by adding.",
    ),
    _Term.FRAME_POINTER: (
        2,
        "$fp",
        "the frame pointer: a fixed address inside the current function's part of "
        "the stack, which its variables are found from (-8($fp) is the word 8 "
        "bytes below it).",
    ),
    _Term.PSEUDO_INSTRUCTION: (
        2,
        "pseudo-instruction",
        "shorthand the assembler accepts and rewrites as one or more real "
        'instructions; "2 of 2" is the second real instruction the line became.',
    ),
    _Term.EXPANDED: (
        2,
        "expanded instruction",
        "an operand that does not fit in one instruction (a label's address, a "
        "large constant) makes the assembler write more than one.",
    ),
    _Term.LABEL: (
        2,
        "label",
        "a name for an address: a place in the program to go to, or a piece of data.",
    ),
    _Term.BASE_OFFSET: (
        2,
        "N($reg)",
        "base + offset addressing: the memory at the address in the register plus "
        "N bytes.",
    ),
    _Term.SIZED_TYPE: (
        2,
        "int32_t",
        "a C integer 32 bits wide, as a register is; it is the type that C calls "
        "`int` here. uint32_t is the same without a sign, and int16_t and int8_t "
        "are 2 bytes and 1 byte wide.",
    ),
    _Term.SYSCALL: (
        2,
        "syscall",
        "asks the operating system for a service (print, read, exit); $v0 says "
        "which one.",
    ),
    _Term.HIGH_LOW: (
        2,
        "HI and LO",
        "two registers that multiply and divide write: the product (or quotient) "
        "in LO, its upper half (or the remainder) in HI. `mflo` and `mfhi` copy "
        "them out.",
    ),
    _Term.SIGN_EXTENSION: (
        3,
        "sign extension",
        "a 16-bit immediate or an 8- or 16-bit load is widened to 32 bits by "
        "copying its top bit, so a negative number stays negative; zero extension "
        "fills with 0 instead.",
    ),
    _Term.OVERFLOW_TRAP: (
        3,
        "overflow trap",
        "add, addi and sub raise an exception when the signed result does not fit "
        "in 32 bits; the `u` forms wrap around instead.",
    ),
    _Term.ALIGNMENT: (
        3,
        "alignment",
        "a word's address must be a multiple of 4 and a half's a multiple of 2, or "
        "the load or store raises an address error.",
    ),
    _Term.DELAY_SLOT: (
        3,
        "delay slot",
        "with -delayed_branches the instruction after a branch or jump runs before "
        "control transfers.",
    ),
    _Term.OPERAND_NAMES: (
        3,
        "$rd, $rs, $rt",
        "how the description of a pseudo-instruction names its operands, whichever registers you wrote: $rd is the register it writes, $rs and $rt are the ones it reads. `imm` is a constant.",
    ),
    _Term.TEXTBOOK: (
        3,
        "COD",
        explain.utf8(
            'the textbook "Computer Organization and Design" by Patterson and Hennessy; "COD §2.8" is its section 2.8.'
        ),
    ),
}

_terms_seen: set[_Term] = set()

# The categories and letter modifiers already explained.
SEEN_NAMES_MAX: int = 32
_seen_names: list[str] = []


def _name_was_seen(name: str) -> bool:
    """True when name was explained before; marks it as explained.

    Example:
        >>> _name_was_seen("Testing"), _name_was_seen("Testing")
        (False, True)
        >>> _seen_names.remove("Testing")
    """
    if name in _seen_names:
        return True
    if len(_seen_names) < SEEN_NAMES_MAX:
        _seen_names.append(name)
    return False


def _say_section(label: str, text: str) -> None:
    """Print one section: its label in a column, then text wrapped beside it."""
    _say_wrapped(fit(f"     {label:<9s} ", 32), " " * 15, text)


_ROLE_TERMS: dict[int, _Term] = {
    0: _Term.ZERO,
    1: _Term.ASSEMBLER_TEMPORARY,
    2: _Term.VALUE_REGISTER,
    4: _Term.ARGUMENT_REGISTER,
    29: _Term.STACK_POINTER,
    30: _Term.FRAME_POINTER,
    31: _Term.RETURN_ADDRESS,
}


def _say_new_terms(facts: StepFacts, at_level: int, force: bool) -> None:
    """Print the ``new here`` lines for the terms the step uses.

    Args:
        facts: the step.
        at_level: the highest level whose terms may be used.
        force: print every term the step uses, even one explained before.
    """
    uses: set[_Term] = {_Term.PROGRAM_COUNTER}
    opcode: int = facts.instruction.opcode
    if facts.has_real:
        for operand in facts.real.operands:
            if operand.kind in (OperandKind.REGISTER, OperandKind.MEMORY):
                role: _Term | None = _ROLE_TERMS.get(operand.register_number)
                if role is not None:
                    uses.add(role)
            if operand.kind == OperandKind.MEMORY:
                uses.add(_Term.BASE_OFFSET)
    kind: StatementKind = (
        statement_kind(facts.real) if facts.has_real else StatementKind.UNKNOWN
    )
    category: tuple[str, str] | None = explain.category(
        facts.instruction,
        facts.instruction.expansion_of,
    )
    conditions: dict[_Term, bool] = {
        _Term.PSEUDO_INSTRUCTION: facts.from_pseudo,
        _Term.EXPANDED: facts.part_count > 1 and not facts.from_pseudo,
        _Term.LABEL: kind
        in (StatementKind.BRANCH, StatementKind.GOTO, StatementKind.CALL),
        _Term.RETURN_ADDRESS: _Term.RETURN_ADDRESS in uses or opcode == Tok.JAL_OPCODE,
        _Term.SIZED_TYPE: any(
            name in facts.real_c for name in ("int32_t", "int16_t", "int8_t")
        ),
        _Term.SYSCALL: facts.is_syscall,
        _Term.VALUE_REGISTER: _Term.VALUE_REGISTER in uses or facts.is_syscall,
        _Term.HIGH_LOW: facts.high_changed
        or facts.low_changed
        or opcode in (Tok.MFHI_OPCODE, Tok.MFLO_OPCODE),
        _Term.SIGN_EXTENSION: opcode
        in (
            Tok.ADDI_OPCODE,
            Tok.ADDIU_OPCODE,
            Tok.SLTI_OPCODE,
            Tok.SLTIU_OPCODE,
            Tok.LB_OPCODE,
            Tok.LH_OPCODE,
            Tok.LBU_OPCODE,
            Tok.LHU_OPCODE,
        ),
        _Term.OVERFLOW_TRAP: opcode
        in (
            Tok.ADD_OPCODE,
            Tok.ADDI_OPCODE,
            Tok.SUB_OPCODE,
            Tok.ADDU_OPCODE,
            Tok.ADDIU_OPCODE,
            Tok.SUBU_OPCODE,
        ),
        _Term.ALIGNMENT: facts.memory_width > 1,
        _Term.DELAY_SLOT: options.delayed_branches
        and kind
        in (
            StatementKind.BRANCH,
            StatementKind.GOTO,
            StatementKind.CALL,
            StatementKind.RETURN,
        ),
        _Term.OPERAND_NAMES: facts.from_pseudo and facts.part == 1,
        _Term.TEXTBOOK: category is not None and "(COD" in category[1],
    }
    for term, used in conditions.items():
        if used:
            uses.add(term)
        else:
            uses.discard(term)

    label: str = "new here"
    for term in _Term:
        term_level: int
        name: str
        text: str
        term_level, name, text = _GLOSSARY[term]
        if (
            term in uses
            and term_level <= at_level
            and (force or term not in _terms_seen)
        ):
            _say_section(label, fit(f"{name}: {text}", 512))
            label = ""
            _terms_seen.add(term)

    # The instruction's category, and at the machine level the letters of its
    # mnemonic.
    if category is not None and (not _name_was_seen(category[0]) or force):
        category_text: str = fit(f"{category[0]} instructions: {category[1]}", 512)
        # The textbook citation that ends a description belongs to the machine
        # level.
        citation: int = category_text.find(" (COD")
        if at_level < 3 and citation >= 0:
            category_text = category_text[:citation]
        _say_section(label, category_text)
        label = ""
    if at_level >= 3:
        for letter, description in explain.modifiers(
            facts.instruction,
            facts.instruction.expansion_of,
        ):
            if not _name_was_seen(letter) or force:
                _say_section(
                    label,
                    fit(f"{letter} in `{facts.real.mnemonic}`: {description}", 512),
                )
                label = ""


# --- the instruction's fields --------------------------------------------------------


class _Field(enum.IntEnum):
    """The names the encoding views print: the formats, then the fields."""

    R_TYPE = 0
    I_TYPE = enum.auto()
    J_TYPE = enum.auto()
    OPCODE = enum.auto()
    RS = enum.auto()
    RT = enum.auto()
    RD = enum.auto()
    SHAMT = enum.auto()
    FUNCT = enum.auto()
    IMMEDIATE = enum.auto()
    TARGET = enum.auto()


_FIELD_TEXTS: dict[_Field, str] = {
    _Field.R_TYPE: "R-type: the layout of an instruction whose operands are all registers.",
    _Field.I_TYPE: "I-type: the layout of an instruction that holds a 16-bit constant.",
    _Field.J_TYPE: "J-type: the layout of `j` and `jal`, which hold the place to jump to.",
    _Field.OPCODE: "opcode: operation code, the first 6 of the instruction's 32 bits: which instruction this is, or which group of instructions it belongs to.",
    _Field.RS: "rs: register source, the number of a register the instruction reads.",
    _Field.RT: "rt: register target. In an R-type instruction it is a second register to read; in a load, or arithmetic with a constant, it is the destination. The `here` line under the fields says which.",
    _Field.RD: "rd: register destination, the register an R-type instruction writes.",
    _Field.SHAMT: "shamt: shift amount, how many places a shift moves the bits; 0 in other instructions.",
    _Field.FUNCT: "funct: function, which instruction of the opcode's group this is.",
    _Field.IMMEDIATE: "immediate (or imm): a constant stored in the instruction itself.",
    _Field.TARGET: "target: the address to jump to, divided by 4.",
}

# The names each layout uses.
_FORMAT_FIELDS: dict[explain.Format, frozenset[_Field]] = {
    explain.Format.R: frozenset(
        {
            _Field.R_TYPE,
            _Field.OPCODE,
            _Field.RS,
            _Field.RT,
            _Field.RD,
            _Field.SHAMT,
            _Field.FUNCT,
        },
    ),
    explain.Format.I: frozenset(
        {_Field.I_TYPE, _Field.OPCODE, _Field.RS, _Field.RT, _Field.IMMEDIATE},
    ),
    explain.Format.J: frozenset({_Field.J_TYPE, _Field.OPCODE, _Field.TARGET}),
}

_fields_seen: set[_Field] = set()


def _say_field_names(layout: explain.Format, force: bool) -> None:
    """Explain the names layout's fields have, each once (or all, when force)."""
    label: str = "fields"
    for name in _Field:
        if name in _FORMAT_FIELDS[layout] and (force or name not in _fields_seen):
            _say_section(label, _FIELD_TEXTS[name])
            label = ""
            _fields_seen.add(name)
    if label == "":
        _say("\n")


def _say_encoding(
    instruction: Instruction,
    write: Callable[[Instruction | None], None],
    force: bool,
) -> None:
    """The encoding of instruction, as the drawing write makes.

    The field names not yet explained come before it, and what each register
    field does in this instruction after it.
    """
    layout: explain.Format
    roles: str
    layout, roles = explain.field_roles(instruction)
    if layout != explain.Format.NONE:
        _say_field_names(layout, force)
    write(instruction)
    if roles != "":
        _say_section("here", roles)


# --- the stack's picture --------------------------------------------------------------


class _Picture(enum.Enum):
    """The stack pictures, each drawn once, then only for ``more``."""

    GROWTH = enum.auto()
    RELEASE = enum.auto()
    FRAME = enum.auto()


_pictures_shown: set[_Picture] = set()

# A picture lists at most this many words before it leaves some out.
_PICTURE_WORDS_MAX: int = 6
# The largest change of $sp, in bytes, that is taken for a frame.
_FRAME_BYTES_MAX: int = 0x10000

_HIGHER: str = "               higher addresses\n"
_LOWER: str = "               lower addresses\n"


def _say_stack_change(high: int, low: int, grew: bool) -> None:
    """The words between high and low, the two values of $sp.

    $sp now holds low when it grew, else high.
    """
    words: int = (high - low) // 4
    _say_section(
        "stack",
        "the stack grows downward: the new words have lower addresses."
        if grew
        else "the function gives its words back; the next call will use them again.",
    )
    _say(_HIGHER)
    _say(
        f"                 0x{high:08x}  <- $sp "
        f"{'was here' if grew else 'is here now'}\n",
    )
    for word in range(1, words + 1):
        if words > _PICTURE_WORDS_MAX and 2 < word < words:
            if word == 3:
                _say(f"                 ...         ({words - 3} more words)\n")
        else:
            mark: str = (
                ""
                if word < words
                else "  <- $sp is here now"
                if grew
                else "  <- $sp was here"
            )
            _say(
                f"                 0x{high - 4 * word:08x}  "
                f"{'new word' if grew else 'given back'}{mark}\n",
            )
    _say(_LOWER)


def _say_frame(facts: StepFacts, frame: int, stack: int) -> None:
    """The routine's frame, from frame ($fp) down to stack ($sp).

    Each word has its name in the routine's SYMBOL TABLE.
    """
    routine: SourceName | None = (
        explain_source.routine(facts.file, facts.line) if facts.has_source else None
    )
    owner: str = "this function" if routine is None else routine
    _say_section(
        "stack",
        fit(
            f"{owner[:64]}'s part of the stack, called its frame. $fp stays at one end of it while the function runs.",
            NARRATION_TEXT_SIZE,
        ),
    )
    _say(_HIGHER)
    _say(f"                 0x{frame:08x}  <- $fp\n")
    words: int = (frame - stack) // 4
    unnamed: int = 0  # the words just passed that have no name
    for word in range(1, words + 1):
        slot: str = f"{-4 * word}($fp)"
        name: str | None = (
            explain_source.variable(facts.file, facts.line, slot)
            if facts.has_source
            else None
        )
        if name is None and word < words:
            unnamed += 1
        else:
            if unnamed > 0:
                _say(
                    f"                 ...         ({unnamed} "
                    f"word{'' if unnamed == 1 else 's'} with no name)\n",
                )
            unnamed = 0
            _say(
                f"                 0x{frame - 4 * word:08x}  {slot:<9}"
                f"{' ' + name[:30] if name is not None else ''}"
                f"{'  <- $sp' if word == words else ''}\n",
            )
    _say(_LOWER)


def _say_stack_picture(facts: StepFacts, force: bool) -> None:
    """Draw the stack when the step moved $sp or set up $fp.

    Each picture is drawn the first time it applies, or whenever force.
    """
    stack: int = cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] & M32
    for write in facts.writes:
        before: int = write.before & M32
        after: int = write.after & M32
        if write.number == regs.STACK_POINTER_REGISTER:
            grew: bool = after < before
            size: int = abs(after - before)
            picture: _Picture = _Picture.GROWTH if grew else _Picture.RELEASE
            if (
                0 < size <= _FRAME_BYTES_MAX
                and size % 4 == 0
                and (force or picture not in _pictures_shown)
            ):
                _say_stack_change(max(before, after), min(before, after), grew)
                _pictures_shown.add(picture)
        elif write.number == regs.FRAME_POINTER_REGISTER:
            # A load of $fp puts the caller's back: not this routine's frame.
            if (
                not facts.reads_memory
                and 0 < after - stack <= _FRAME_BYTES_MAX
                and (after - stack) % 4 == 0
                and (force or _Picture.FRAME not in _pictures_shown)
            ):
                _say_frame(facts, after, stack)
                _pictures_shown.add(_Picture.FRAME)
        else:
            pass  # another register: the stack did not change


# --- the instruction and machine views ----------------------------------------------

_PREAMBLES: dict[Depth, str] = {
    Depth.C: "Teaching mode, level 1. Each group is one statement of the C program "
    "(the comment that heads it in the assembly file), then the instructions that "
    "carry it out: the line number, the instruction as written, the same thing in "
    "C, and what changed. A C statement that takes several instructions is shown, "
    "indented, above them. A register ($t0, $a0, ...) is a variable the machine "
    "provides; the C drops its `$`. `int32_t` is C's `int` with its size, 32 bits, "
    "in the name.",
    Depth.INSTRUCTION: "Teaching mode: one block for each instruction. Read the "
    "`=>` line first; it says what the instruction did. The sections under it are "
    "always in the same order, so you can skip to the one you want. `new here` "
    "explains a term the first time it appears. An instruction that runs again "
    "prints its `=>` line only; type `more` at the (spim) prompt to see a step in "
    "more detail.",
}


def _say_preamble(depth: Depth) -> None:
    """Print the view's preamble, the first time the view is used."""
    if depth in _preamble_shown:
        return
    _preamble_shown.add(depth)
    match depth:
        case Depth.C:
            _say_wrapped("", "", _PREAMBLES[Depth.C])
        case Depth.INSTRUCTION | Depth.MACHINE:
            _say_wrapped("", "", _PREAMBLES[Depth.INSTRUCTION])
        case Depth.BOX | Depth.DECODE:
            pass  # the encoding views are shown under a step, with no preamble
        case _:
            raise AssertionError(f"_say_preamble: unknown depth {depth}")
    _say("\n")


def _header_text(facts: StepFacts) -> str:
    """The step's header: where it is, the instruction as written, and the real one.

    The real instruction is shown when the line became others.
    """
    left: str = fit(
        f"line {facts.line:<4d} {facts.source_text}"
        if facts.has_source
        else f"0x{facts.program_counter:08x} {facts.real_text}",
        NARRATION_TEXT_SIZE + 16,
    )
    out: str
    if (
        facts.has_source
        and facts.part_count == 1
        and facts.source.mnemonic != facts.real.mnemonic
    ):
        out = f"{left:<38s} (assembled as: {facts.real_text})"
    elif facts.has_source and facts.part_count > 1:
        out = f"{left:<38s} ({facts.part} of {facts.part_count}: {facts.real_text})"
    else:
        out = left
    return fit(out, 2 * NARRATION_TEXT_SIZE)


def _leading_outcome(facts: StepFacts) -> str:
    """The outcome a step leads with: its line's when it ends the line."""
    return facts.line_outcome if facts.ends_line else facts.real_outcome


def _say_machine_prose(facts: StepFacts) -> None:
    """The ``machine`` section: the pseudo-op's description, then the prose."""
    describes_pseudo: bool = facts.part == 1 and facts.from_pseudo
    if describes_pseudo:
        expansion_of: str = facts.instruction.expansion_of or ""
        description: str | None = explain.pseudo_description(expansion_of)
        if description is not None:
            _say_section("machine", fit(f"`{expansion_of}`: {description}", 640))
    prose: str = explain.machine_prose(facts.instruction)
    # Drop the "What it did:" heading, and spell the registers one way.
    heading: int = prose.find("What it did:")
    at: int = heading + len("What it did:") if heading >= 0 else 0
    text: list[str] = []
    length: int = 0
    while at < len(prose) and length + 8 < 2048:
        if prose.startswith("$r0", at):
            text.append("$zero")
            length += 5
            at += 3
        else:
            text.append(prose[at])
            length += 1
            at += 1
    _say_section("" if describes_pseudo else "machine", "".join(text))


def _say_repeat(facts: StepFacts) -> None:
    """One line for an instruction that has run before."""
    # A line that became several instructions repeats as one line, when its last
    # instruction has run.
    if not facts.ends_line and not facts.raised_exception:
        return
    place: str = fit(
        f"line {facts.line}" if facts.has_source else f"0x{facts.program_counter:08x}",
        24,
    )
    shown: str = facts.source_text if facts.has_source else facts.real_text
    _say(
        f"{place:<9s} {shown:<28s} => {_leading_outcome(facts)}   "
        f"(pass {facts.execution_count})\n",
    )


def _say_block(facts: StepFacts, depth: Depth, force: bool) -> None:
    """The full block for a step, at level 2 or 3."""
    _say(f"{_header_text(facts)}\n")
    _say(f"  => {_leading_outcome(facts)}\n")

    c_text: str = (
        facts.real_c if facts.part_count > 1 or facts.source_c == "" else facts.source_c
    )
    if c_text != "":
        _say_section("in C", c_text)

    label: str = "read"
    for fact in facts.reads:
        _say_section(
            label,
            fit(
                f"${register_name(fact.number)} = "
                f"{_value_text(fact.before, depth, True)}",
                96,
            ),
        )
        label = ""
    # The memory a load read or a store wrote, with the sum that gives its
    # address.
    memory_text: str = ""
    if facts.memory_width != 0:
        variable: str | None = (
            explain_source.variable(facts.file, facts.line, facts.real.operand(1).text)
            if facts.has_real
            else None
        )
        width_name: str = (
            "word"
            if facts.memory_width == 4
            else "half"
            if facts.memory_width == 2
            else "byte"
        )
        memory_text = fit(
            f"{variable + ', ' if variable is not None else ''}the {width_name} at "
            f"0x{facts.memory_address:08x} (${register_name(facts.memory_base)} "
            f"{'-' if facts.memory_offset < 0 else '+'} {abs(facts.memory_offset)})",
            2 * NARRATION_TEXT_SIZE,
        )
    if facts.reads_memory and not facts.raised_exception:
        _say_section(
            label,
            fit(
                f"{memory_text}: {_value_text(facts.memory_after, depth, True)}",
                2 * NARRATION_TEXT_SIZE + 64,
            ),
        )

    label = "wrote"
    for fact in facts.writes:
        new_value: str = _value_text(fact.after, depth, True)
        if fact.before != fact.after:
            _say_section(
                label,
                fit(
                    f"${register_name(fact.number)}: "
                    f"{_value_text(fact.before, depth, False)} -> {new_value}",
                    128,
                ),
            )
        else:
            _say_section(
                label,
                fit(
                    f"${register_name(fact.number)} = {new_value} "
                    "(the value it already held)",
                    128,
                ),
            )
        label = ""
    if facts.writes_memory:
        new_memory: str = _value_text(facts.memory_after, depth, True)
        if facts.memory_before != facts.memory_after:
            _say_section(
                label,
                fit(
                    f"{memory_text}: {_value_text(facts.memory_before, depth, False)} "
                    f"-> {new_memory}",
                    2 * NARRATION_TEXT_SIZE + 128,
                ),
            )
        else:
            _say_section(
                label,
                fit(
                    f"{memory_text}: {new_memory} (the value it already held)",
                    2 * NARRATION_TEXT_SIZE + 128,
                ),
            )
        label = ""
    if facts.high_changed or facts.low_changed:
        _say_section(
            label,
            f"LO = {cpu.multiply_divide_low}, HI = {cpu.multiply_divide_high}",
        )
        label = ""
    if label != "":
        _say_section(label, "nothing")

    next_text: str
    exits: bool = facts.is_syscall and facts.syscall_number in (10, 17)
    if exits:
        next_text = "nothing: the program has ended"
    elif facts.raised_exception:
        next_text = "the exception handler"
    elif facts.in_delay_slot:
        next_text = fit(
            "decided by the branch or jump just before this line: this is its delay "
            "slot",
            96,
        )
    else:
        next_text = fit(
            f"{_place_name(facts.next_program_counter)}   "
            f"(PC 0x{facts.next_program_counter:08x})",
            96,
        )
    _say_section("next", next_text)

    _say_new_terms(facts, 3 if depth == Depth.MACHINE else 2, force)
    _say_stack_picture(facts, force)
    if depth == Depth.MACHINE:
        _say_machine_prose(facts)

    # A command to try, when the step touched memory the REPL can show.
    if facts.memory_width != 0 and facts.has_real:
        command: str = fit(f"print {facts.real.operand(1).text}", OPERAND_TEXT_SIZE + 8)
        explain.add_suggestion(command)
        _say_section("try", command)
    _say("\n")


def _encoding_for(at_level: int) -> Encoding:
    """The encoding view the session shows after a step at at_level."""
    if encoding != Encoding.BY_LEVEL:
        return encoding
    elif at_level == 3:
        return Encoding.BOX
    elif at_level >= 4:
        return Encoding.DECODE
    else:
        return Encoding.OFF


def _say_instruction_view(facts: StepFacts, depth: Depth) -> None:
    """The instruction or machine view of a step, and its encoding view."""
    global _last_depth
    _say_preamble(depth)
    if facts.execution_count > 1:
        _say_repeat(facts)
        _last_depth = depth
        return
    _say_block(facts, depth, False)
    _last_depth = depth
    match _encoding_for(level):  # by level, unless a flag chose
        case Encoding.BOX:
            _say_encoding(facts.instruction, explain.write_bit_layout, False)
            _say("\n")
            _last_depth = Depth.BOX
        case Encoding.DECODE:
            _say_encoding(facts.instruction, explain.write_decoding_steps, False)
            _say("\n")
            _last_depth = Depth.DECODE
        case Encoding.OFF | Encoding.BY_LEVEL:
            pass
        case _:
            raise AssertionError("_say_instruction_view: unknown encoding choice")


# --- the C view -----------------------------------------------------------------------


def _count_pass(target: int) -> int:
    """Count one more pass of the loop whose top is target."""
    # A loop's top is an instruction, so the run counts serve: its address with
    # the low bit set cannot collide with an instruction's.
    return _count_run(target | 1)


def _say_c_view(facts: StepFacts) -> None:
    """The C view of a step: one line per source line, under its heading."""
    global _last_depth, _shown_routine, _shown_heading_line, _shown_file
    global _pass_announced, _shown_statement_line
    _say_preamble(Depth.C)
    _last_depth = Depth.C
    if not facts.ends_line and not facts.raised_exception:
        return

    routine: SourceName | None = _routine_of(facts)
    if routine is not None and routine is not _shown_routine:
        _say(f"in {routine}:\n")
        _shown_routine = routine
        _shown_heading_line = -1
    heading: SourceName | None
    heading_line: int
    heading, heading_line = explain_source.heading(facts.file, facts.line)
    # A label names the place a `goto` comes to.
    here: SourceName | None = explain_source.label(facts.file, facts.line)
    if here is not None and (routine is None or here != routine):
        _say(f"{here}:\n")
    if (
        heading_line != _shown_heading_line
        or facts.file != _shown_file
        or _pass_announced
    ):
        if heading is not None:
            _say(f"{heading}\n")
        _shown_heading_line = heading_line
        _shown_file = facts.file
        _pass_announced = False
        _shown_statement_line = -1
    # A bracket's C statement heads its instructions, indented under the
    # group's heading, unless it says the same as the heading.
    statement: str | None
    statement_line: int
    statement, statement_line = explain_source.statement(facts.file, facts.line)
    if statement is not None and statement_line != _shown_statement_line:
        if heading is None or heading != statement:
            _say(f"  {statement}\n")
        _shown_statement_line = statement_line

    number: str = str(facts.line) if facts.line != 0 else ""
    shown: str = facts.source_text if facts.has_source else facts.real_text
    c_text: str = facts.source_c if facts.has_source else facts.real_c
    _say(f"{number:>5s}  {shown:<26s} {c_text:<30s} {facts.line_outcome}\n")

    # A transfer backward to a label starts another pass of a loop.
    if (
        facts.transfers
        and not facts.raised_exception
        and facts.next_program_counter <= facts.program_counter
    ):
        place: tuple[int, int] | None = _locate(facts.next_program_counter)
        label: SourceName | None = (
            explain_source.label(*place) if place is not None else None
        )
        kind: StatementKind = (
            statement_kind(facts.source) if facts.has_source else StatementKind.UNKNOWN
        )
        if label is not None and kind in (StatementKind.BRANCH, StatementKind.GOTO):
            _say(
                f"pass {_count_pass(facts.next_program_counter) + 1} of the loop at "
                f"{label}\n",
            )
            _pass_announced = True


# --- the practice view ------------------------------------------------------------------


def _say_practice(facts: StepFacts) -> None:
    """A debugger's display of the machine after the step."""
    marked: bool = practice == Practice.MARKED
    _say(f"\n{_header_text(facts)}\n")
    _say(
        f"  pc 0x{facts.next_program_counter:08x}   hi {cpu.multiply_divide_high}   "
        f"lo {cpu.multiply_divide_low}\n",
    )
    before: explain.Snapshot = explain.save_snapshot()
    for number in range(GENERAL_PURPOSE_REGISTER_COUNT):
        now: int = cpu.general_purpose_registers[number]
        mark: str = "*" if marked and now != before.registers[number] else " "
        cell: str = fit(
            f"{mark}{register_name(number)} {_value_text(now, Depth.INSTRUCTION, False)}",
            64,
        )
        _say(f" {cell:<18s}{chr(10) if number % 4 == 3 else ''}")
    if marked and facts.writes_memory:
        _say(
            f"  *memory 0x{facts.memory_address:08x}: {facts.memory_before} -> "
            f"{facts.memory_after}\n",
        )


# --- the entry points -------------------------------------------------------------------


def _effective_level() -> int:
    """The level in effect: an encoding view asked for by flag needs level 2."""
    wants_encoding: bool = encoding in (Encoding.BOX, Encoding.DECODE)
    return 2 if wants_encoding and level < 2 else level


def _depth_of_level(at_level: int) -> Depth:
    """The view a level shows."""
    if at_level <= 1:
        return Depth.C
    elif at_level == 2:
        return Depth.INSTRUCTION
    else:
        return Depth.MACHINE


def _narrate(facts: StepFacts, at_exit: bool) -> None:
    """Narrate facts in the view that is on.

    Args:
        facts: the step.
        at_exit: the step is the system call that ends the program.
    """
    global _last_step, _user_code_has_run
    marked_practice: bool = practice == Practice.MARKED
    unmarked_practice: bool = practice == Practice.UNMARKED
    depth: Depth = _depth_of_level(_effective_level())
    _describe_outcomes(facts, Depth.INSTRUCTION if practice != Practice.OFF else depth)
    _last_step = facts
    if _recorder is not None:
        _recorder(facts)
        return

    # The unmarked practice view shows every step, as a debugger does.
    if not unmarked_practice and not _is_narrated(facts):
        if _ends_skipped_run(facts):
            if not marked_practice:
                _say_preamble(depth)
            _flush_skipped(False)
        _note_skipped(facts)
        if at_exit:
            _flush_skipped(True)
        return
    if not marked_practice and not unmarked_practice:
        _say_preamble(depth)
    _flush_skipped(False)
    _user_code_has_run = True
    if marked_practice or unmarked_practice:
        _say_practice(facts)
    elif depth == Depth.C:
        _say_c_view(facts)
    else:
        _say_instruction_view(facts, depth)


def explain_after(instruction: Instruction) -> None:
    """Narrate the instruction that has just run, in the view that is on."""
    if not explain_active():
        return
    _narrate(_gather(instruction), False)


def explain_program_exit(instruction: Instruction) -> None:
    """Narrate the exit syscall that ended the program, and the exit status.

    explain_after never runs for it, since the run stops at the syscall.
    """
    if not explain_active():
        return
    _narrate(_gather(instruction), True)
    if _recorder is not None:
        return
    _flush_skipped(True)
    status: int = (
        128 + traps.first_bad_exception
        if traps.first_bad_exception != -1 and options.spim_return_value == 0
        else options.spim_return_value
    )
    if status != options.spim_return_value:
        _say(
            f"\nThe program exited with status {status} (128 + exception code "
            f"{traps.first_bad_exception}: an exception occurred earlier in the run).\n",
        )
    else:
        _say(f"\nThe program exited with status {status}.\n")


def explain_set_level(new_level: int) -> None:
    """The REPL's ``explain N``: change the level in mid-session."""
    global level
    level = new_level
    if new_level == 0:
        _say("Teaching mode is off.\n")
    else:
        _say(f"Teaching mode is at level {new_level}.\n")


def explain_watch(register_number: int, variable: str | None) -> None:
    """The REPL's ``watch``: narrate only the steps that touch one thing.

    Args:
        register_number: the integer register to watch, or -1 for none.
        variable: with register_number -1, the C variable whose load or store
            steps are narrated; neither narrates every step again.
    """
    global _watch_register, _watch_variable
    if register_number == 0:
        _say("$zero always holds 0, so no step writes it; watch another register.\n")
        return
    _watch_register = register_number if register_number >= 0 else WATCH_NONE
    _watch_variable = fit(
        variable if register_number < 0 and variable is not None else "",
        OPERAND_TEXT_SIZE,
    )
    if _watch_register != WATCH_NONE:
        _say(
            "Narrating only the steps that read or write "
            f"${register_name(_watch_register)}.\n",
        )
    elif _watch_variable != "":
        _say(
            "Narrating only the steps that read or write the variable "
            f"{_watch_variable}.\n",
        )
    else:
        _say("Narrating every step.\n")
    if not explain_active():
        _say("The teaching mode is off; `explain 1` turns it on.\n")


def explain_more() -> None:
    """The REPL's ``more``: narrate the step just shown one view deeper."""
    global _last_depth
    if _last_step is None:
        _say("No step to show in more detail yet; `step` first.\n")
        return
    match _last_depth:
        case Depth.C:
            _say_block(_last_step, Depth.INSTRUCTION, True)
            _last_depth = Depth.INSTRUCTION
        case Depth.INSTRUCTION:
            _say_block(_last_step, Depth.MACHINE, True)
            _last_depth = Depth.MACHINE
        case Depth.MACHINE:
            _say_encoding(_last_step.instruction, explain.write_bit_layout, True)
            _last_depth = Depth.BOX
        case Depth.BOX:
            _say_encoding(_last_step.instruction, explain.write_decoding_steps, False)
            _last_depth = Depth.DECODE
        case Depth.DECODE:
            _say("Nothing deeper to show for this step.\n")
        case _:
            raise AssertionError(f"explain_more: unknown depth {_last_depth}")
