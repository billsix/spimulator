r"""Setting the machine up, loading files, and breakpoints (spim-utils.c).

``initialize_world`` makes fresh memory and registers and assembles the
exception handler into the kernel segments.  ``initialize_run_stack`` lays
out argc, argv and the environment on the stack the way a Unix kernel does
before ``__start`` runs.

Example:
    Assemble two instructions on a machine with no exception handler, and
    run them:

    >>> initialize_world(None, False)
    >>> _assemble(io.BytesIO(b"li $t0, 5\n addiu $t0, $t0, -1\n"), "example.s")
    >>> run_program(layout.TEXT_BOTTOM, 2, False, False)
    False
    >>> cpu.general_purpose_registers[8], hex(cpu.program_counter)
    (4, '0x400008')
"""

import io
import os
import pathlib
from dataclasses import dataclass
from typing import BinaryIO

from . import (
    console,
    data,
    explain_source,
    machine,
    memory,
    options,
    parser,
    pseudo_op,
    run,
    scanner,
    symbol_table,
    traps,
)
from . import (
    instruction as instruction_module,
)
from . import memory_layout as layout
from . import registers as regs
from .inst import Instruction
from .registers import cpu

SPIM_VERSION: str = "Version 9.1.24 of August 1, 2023 (final)"

DEFAULT_EXCEPTIONS: str = "<embedded exceptions.s>"
"""Stands for the built-in exception handler (src/exceptions.s)."""

EXCEPTIONS_FILE: pathlib.Path = (
    pathlib.Path(__file__).resolve().parents[3] / "src" / "exceptions.s"
)
"""The C binary embeds this file with #embed; the port reads it from the repo."""


def _startup_environment() -> list[bytes]:
    """The environment the process started with, as ``NAME=value`` strings.

    Python changes its own environment at start-up (it may add
    ``LC_CTYPE=C.UTF-8``, PEP 538), and the strings end up on the MIPS
    stack, where a program sees their size in $sp.  Linux keeps the
    original block in /proc/self/environ, so read that.

    Returns:
        list[bytes]: one ``NAME=value`` entry per variable, in the block's
        order; Python's own view of the environment when /proc cannot be
        read.
    """
    try:
        block: bytes = pathlib.Path("/proc/self/environ").read_bytes()
    except OSError:
        return [key + b"=" + value for key, value in os.environb.items()]
    return [entry for entry in block.split(b"\0") if entry]


STARTUP_ENVIRONMENT: list[bytes] = _startup_environment()


def initialize_world(exception_files: str | None, print_message: bool) -> None:
    """Clear memory and registers, and load the exception handler.

    Args:
        exception_files: ``;``-separated handler files, DEFAULT_EXCEPTIONS
            for the built-in one, or None for no handler (``-noexception``).
        print_message: print the ``Loaded:`` line for each handler file.

    Raises:
        SystemExit: a handler file cannot be read.

    Example:
        >>> initialize_world(None, False)
        >>> hex(memory.text_top), hex(cpu.general_purpose_registers[29])
        ('0x440000', '0x7fffeffc')
        >>> symbol_table.all_labels(), hex(data.current_data_location())
        ([], '0x10010000')
    """
    memory.make_memory(
        options.initial_text_size,
        options.initial_data_size,
        options.initial_data_limit,
        options.initial_stack_size,
        options.initial_stack_limit,
        options.initial_kernel_text_size,
        options.initial_kernel_data_size,
        options.initial_kernel_data_limit,
    )
    initialize_registers()
    symbol_table.initialize_symbol_table()
    explain_source.reset()
    instruction_module.kernel_text_begins_at_point(layout.KERNEL_TEXT_BOTTOM)
    data.kernel_data_begins_at_point(layout.KERNEL_DATA_BOTTOM)
    data.data_begins_at_point(layout.DATA_BOTTOM)
    instruction_module.text_begins_at_point(layout.TEXT_BOTTOM)
    if exception_files is not None:
        old_bare: bool = options.bare_machine
        old_accept: bool = options.accept_pseudo_instructions
        options.bare_machine = False  # the handler is written for the extended machine
        options.accept_pseudo_instructions = True
        explain_source.set_startup(True)
        if exception_files == DEFAULT_EXCEPTIONS:
            handler: bytes = EXCEPTIONS_FILE.read_bytes()
            explain_source.register(console.from_bytes(handler))
            _assemble(io.BytesIO(handler), DEFAULT_EXCEPTIONS)
            if print_message:
                console.message(f"Loaded: {DEFAULT_EXCEPTIONS}\n")
        else:
            for name in (part for part in exception_files.split(";") if part):
                if not read_assembly_file(name):
                    raise console.fatal_error(
                        f"Cannot read exception handler: {name}\n"
                    )
                if print_message:
                    console.message(f"Loaded: {name}\n")
        explain_source.set_startup(False)
        options.bare_machine = old_bare
        options.accept_pseudo_instructions = old_accept
        if not options.bare_machine:
            symbol_table.make_label_global("main")  # in case .globl main is missing
            symbol_table.record_label("main", 0, False)
    scanner.initialize(None)
    delete_all_breakpoints()


def write_startup_message() -> None:
    """Print the version banner on stderr (the REPL's ``reinitialize``)."""
    console.message(
        f"SPIM {SPIM_VERSION}\n"
        "Copyright 1990-2023 by James Larus.\n"
        "All Rights Reserved.\n"
        "SPIM is distributed under a BSD license.\n"
        "See the file README for a full copyright notice.\n"
    )


def initialize_registers() -> None:
    """Zero every register, then set $sp, Status and the FPU's FIR.

    Status starts with coprocessors 0 and 1 usable, every interrupt
    unmasked, and user mode.

    Example:
        >>> cpu.general_purpose_registers[8] = 99
        >>> initialize_registers()
        >>> cpu.general_purpose_registers[8], hex(cpu.general_purpose_registers[29])
        (0, '0x7fffeffc')
        >>> hex(cpu.coprocessor_registers[0][regs.COPROCESSOR_0_STATUS])
        '0x3000ff10'
        >>> hex(cpu.coprocessor_registers[1][0])
        '0x9800'
    """
    for i in range(len(cpu.floating_point_registers)):
        cpu.floating_point_registers[i] = 0
    for i in range(regs.GENERAL_PURPOSE_REGISTER_COUNT):
        cpu.general_purpose_registers[i] = 0
    cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] = (
        layout.STACK_TOP - 4 - 4096
    )
    cpu.multiply_divide_high = cpu.multiply_divide_low = 0
    cpu.program_counter = 0
    coprocessor_0: list[int] = cpu.coprocessor_registers[0]
    coprocessor_0[regs.COPROCESSOR_0_BAD_VIRTUAL_ADDRESS] = 0
    coprocessor_0[regs.COPROCESSOR_0_COUNT] = 0
    coprocessor_0[regs.COPROCESSOR_0_COMPARE] = 0
    coprocessor_0[regs.COPROCESSOR_0_STATUS] = (
        (regs.STATUS_COPROCESSOR_USABLE & 0x30000000)
        | regs.STATUS_INTERRUPT_MASK
        | regs.STATUS_USER_MODE
    )
    coprocessor_0[regs.COPROCESSOR_0_CAUSE] = 0
    coprocessor_0[regs.COPROCESSOR_0_EXCEPTION_PROGRAM_COUNTER] = 0
    coprocessor_0[regs.COPROCESSOR_0_CONFIG] = 0
    cpu.coprocessor_registers[1][regs.FLOATING_POINT_IMPLEMENTATION_REGISTER_NUMBER] = (
        regs.FLOATING_POINT_IMPLEMENTATION_HAS_WORD
        | regs.FLOATING_POINT_IMPLEMENTATION_HAS_DOUBLE
        | regs.FLOATING_POINT_IMPLEMENTATION_HAS_SINGLE
    )
    cpu.coprocessor_registers[1][regs.FLOATING_POINT_CONTROL_STATUS_REGISTER_NUMBER] = 0


def _assemble(source: BinaryIO, name: str) -> None:
    r"""Parse and emit one source file, then close its scope.

    Closing the scope drops the file's local labels and resets the data
    directives' per-file state.

    Args:
        source: the assembly text, as bytes.
        name: the file name, for error messages.

    Example:
        >>> initialize_world(None, False)
        >>> source: bytes = b"\t.globl main\nmain:\tjr $ra\nloop:\tj loop\n"
        >>> _assemble(io.BytesIO(source), "example.s")
        >>> [label.name for label in symbol_table.all_labels()]
        ['main']
        >>> hex(memory.text_segment[0].encoding), hex(memory.text_segment[1].encoding)
        ('0x3e00008', '0x8100001')
    """
    parser.parser_initialize(source, name)
    parser.parse_file()
    symbol_table.flush_local_labels(not pseudo_op.parse_error_occurred)
    data.end_of_assembly_file()


def read_assembly_file(name: str) -> bool:
    """Assemble the file name; False (with a message) if it cannot be opened.

    Args:
        name: the path, one character per byte.

    Returns:
        bool: True when the file was opened (parse errors are reported on
        stderr and do not change the result).
    """
    try:
        source: io.BufferedReader = open(console.to_bytes(name), "rb")  # noqa: SIM115
    except OSError:
        console.error(f"Cannot open file: `{name}'\n")
        return False
    explain_source.register_file(name)
    with source:
        _assemble(source, name)
    return True


def starting_address() -> int:
    r"""The address of ``__start``, or 0.

    Example:
        >>> initialize_world(None, False)
        >>> starting_address()
        0
        >>> source: bytes = b"\t.globl __start\n__start:\tjr $ra\n"
        >>> _assemble(io.BytesIO(source), "example.s")
        >>> hex(starting_address())
        '0x400000'
    """
    return symbol_table.find_symbol_address(layout.DEFAULT_RUN_LOCATION)


def _copy_string_to_stack(text: bytes) -> int:
    """Push text and its NUL byte by byte; return the string's address.

    $sp is left one byte below the string.

    Example:
        >>> initialize_world(None, False)
        >>> cpu.general_purpose_registers[29] = machine.s32(layout.STACK_TOP - 1)
        >>> address: int = _copy_string_to_stack(b"hi")
        >>> hex(address), chr(memory.read_byte(address + 1))
        ('0x7ffffffd', 'i')
        >>> hex(machine.u32(cpu.general_purpose_registers[29]))
        '0x7ffffffc'
    """
    for byte in reversed(text + b"\0"):
        memory.write_byte(
            machine.u32(cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER]),
            byte,
        )
        cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] = machine.s32(
            cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] - 1
        )
    return machine.u32(cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] + 1)


def _copy_integer_to_stack(value: int) -> int:
    """Push a word; return its address.

    $sp is left one word below it.

    Example:
        >>> initialize_world(None, False)
        >>> cpu.general_purpose_registers[29] = machine.s32(layout.STACK_TOP - 8)
        >>> address: int = _copy_integer_to_stack(42)
        >>> hex(address), memory.read_word(address)
        ('0x7ffffff8', 42)
        >>> hex(machine.u32(cpu.general_purpose_registers[29]))
        '0x7ffffff4'
    """
    memory.write_word(
        machine.u32(cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER]),
        value,
    )
    cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] = machine.s32(
        cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] - 4
    )
    return machine.u32(cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] + 4)


def initialize_run_stack(argv: list[str]) -> None:
    """Lay out the environment, argv and argc on the stack, as Unix does.

    From the top down: the environment strings, the argv strings, then
    (word-aligned) the NULL-terminated envp vector, the NULL-terminated
    argv vector, and argc, where $sp points.  $a0, $a1 and $a2 get argc,
    argv and envp.

    Args:
        argv: the program's arguments, its name first.

    Example:
        The addresses depend on the size of the environment, so follow the
        pointers: argc is at $sp, and ``argv[0]`` is the first argument.

        >>> initialize_world(None, False)
        >>> initialize_run_stack(["prog", "x"])
        >>> stack_pointer: int = machine.u32(cpu.general_purpose_registers[29])
        >>> cpu.general_purpose_registers[4], memory.read_word(stack_pointer)
        (2, 2)
        >>> argv: int = machine.u32(cpu.general_purpose_registers[5])
        >>> argv - stack_pointer, stack_pointer % 4
        (4, 0)
        >>> first: int = machine.u32(memory.read_word(argv))
        >>> bytes(memory.read_byte(first + i) for i in range(4))
        b'prog'
    """
    cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] = machine.s32(
        layout.STACK_TOP - 1
    )
    environment_addresses: list[int] = [
        _copy_string_to_stack(entry) for entry in STARTUP_ENVIRONMENT
    ]
    argument_addresses: list[int] = [
        _copy_string_to_stack(console.to_bytes(argument)) for argument in argv
    ]
    sp: int = cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] & ~3
    sp -= 4
    cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER] = machine.s32(sp & ~7)
    _copy_integer_to_stack(0)
    for address in reversed(environment_addresses):
        cpu.general_purpose_registers[regs.ARGUMENT_REGISTER_2] = machine.s32(
            _copy_integer_to_stack(address)
        )
    _copy_integer_to_stack(0)
    for address in reversed(argument_addresses):
        cpu.general_purpose_registers[regs.ARGUMENT_REGISTER_1] = machine.s32(
            _copy_integer_to_stack(address)
        )
    cpu.general_purpose_registers[regs.ARGUMENT_REGISTER_0] = len(argv)
    memory.write_word(
        machine.u32(cpu.general_purpose_registers[regs.STACK_POINTER_REGISTER]),
        len(argv),
    )


def run_program(
    program_counter: int,
    steps: int,
    display: bool,
    continue_breakpoint: bool,
) -> bool:
    r"""Run from program_counter for steps instructions.

    With continue_breakpoint, first step over a breakpoint at
    program_counter.

    Args:
        program_counter: where to start.
        steps: the most instructions to execute.
        display: print each instruction on stderr before executing it.
        continue_breakpoint: execute the instruction under a breakpoint at
            program_counter instead of stopping there at once.

    Returns:
        bool: True if the run stopped at a breakpoint.

    Example:
        >>> initialize_world(None, False)
        >>> source: bytes = b"li $t0, 5\n addiu $t0, $t0, -1\n jr $ra\n"
        >>> _assemble(io.BytesIO(source), "example.s")
        >>> add_breakpoint(layout.TEXT_BOTTOM + 4)
        >>> run_program(layout.TEXT_BOTTOM, 10, False, False)
        True
        >>> cpu.general_purpose_registers[8], hex(cpu.program_counter)
        (5, '0x400004')
        >>> run_program(cpu.program_counter, 1, False, True)
        False
        >>> cpu.general_purpose_registers[8]
        4
        >>> traps.exception_occurred = False
    """
    if continue_breakpoint and instruction_module.instruction_is_breakpoint(
        program_counter
    ):
        address: int = (
            program_counter if cpu.program_counter == 0 else cpu.program_counter
        )
        delete_breakpoint(address)
        traps.exception_occurred = False
        run.run_spim(address, 1, display)
        add_breakpoint(address)
        steps -= 1
        program_counter = cpu.program_counter
    traps.exception_occurred = False
    run.run_spim(program_counter, steps, display)
    if (
        traps.exception_occurred
        and regs.exception_code() == traps.ExceptionCode.BREAKPOINT
    ):
        # The break is handled by the simulator, not MIPS code: clear EXL so
        # later interrupts set EPC again.
        coprocessor_0: list[int] = cpu.coprocessor_registers[0]
        coprocessor_0[regs.COPROCESSOR_0_STATUS] = machine.s32(
            coprocessor_0[regs.COPROCESSOR_0_STATUS] & ~regs.STATUS_EXCEPTION_LEVEL
        )
        return True
    return False


@dataclass
class _Breakpoint:
    """A breakpoint and the instruction it replaced.

    Attributes:
        address: where the breakpoint is.
        instruction_module: the instruction that was there.

    Example:
        >>> entry: _Breakpoint = _Breakpoint(0x00400004, Instruction())
        >>> hex(entry.address), entry.instruction_module.opcode
        ('0x400004', 0)
    """

    address: int
    instruction_module: Instruction


_breakpoints: list[_Breakpoint] = []  # newest first


def add_breakpoint(address: int) -> None:
    r"""Set a breakpoint at address, replacing the instruction with a ``break``.

    An address with no instruction, or one outside the text segments, is
    reported on stderr.

    Example:
        >>> initialize_world(None, False)
        >>> _assemble(io.BytesIO(b"li $t0, 5\n jr $ra\n"), "example.s")
        >>> add_breakpoint(layout.TEXT_BOTTOM + 4)
        >>> instruction_module.instruction_is_breakpoint(layout.TEXT_BOTTOM + 4)
        True
        >>> [hex(entry.address) for entry in _breakpoints]
        ['0x400004']
    """
    old: Instruction | None = instruction_module.set_breakpoint(address)
    if old is not None:
        _breakpoints.insert(0, _Breakpoint(address, old))
    elif traps.exception_occurred:
        console.error(f"Cannot put a breakpoint at address 0x{address:08x}\n")
    else:
        console.error(f"No instruction to breakpoint at address 0x{address:08x}\n")


def delete_breakpoint(address: int) -> None:
    r"""Remove every breakpoint at address, restoring the instruction.

    An address with no breakpoint is reported on stderr.

    Example:
        >>> initialize_world(None, False)
        >>> _assemble(io.BytesIO(b"li $t0, 5\n jr $ra\n"), "example.s")
        >>> add_breakpoint(layout.TEXT_BOTTOM + 4)
        >>> delete_breakpoint(layout.TEXT_BOTTOM + 4)
        >>> instruction_module.instruction_is_breakpoint(layout.TEXT_BOTTOM + 4)
        False
        >>> hex(memory.text_segment[1].encoding), _breakpoints
        ('0x3e00008', [])
    """
    found: list[_Breakpoint] = [b for b in _breakpoints if b.address == address]
    for stale in found:
        memory.write_instruction(address, stale.instruction_module)
        _breakpoints.remove(stale)
    if not found:
        console.error(f"No breakpoint to delete at 0x{address:08x}\n")


def delete_all_breakpoints() -> None:
    r"""Forget every breakpoint (without restoring instructions).

    Example:
        >>> initialize_world(None, False)
        >>> _assemble(io.BytesIO(b"li $t0, 5\n jr $ra\n"), "example.s")
        >>> add_breakpoint(layout.TEXT_BOTTOM)
        >>> delete_all_breakpoints()
        >>> _breakpoints
        []
        >>> instruction_module.instruction_is_breakpoint(layout.TEXT_BOTTOM)
        True
    """
    _breakpoints.clear()


def list_breakpoints() -> None:
    """Print every breakpoint's address on stderr, newest first (REPL ``list``)."""
    if not _breakpoints:
        console.message("No breakpoints set\n")
    for entry in _breakpoints:
        console.message(f"Breakpoint at 0x{entry.address:08x}\n")
