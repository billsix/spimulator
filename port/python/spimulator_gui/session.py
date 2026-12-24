r"""One program being stepped, as a graphical front end needs it.

A :class:`Session` loads a program into the engine, runs it one instruction at a
time, and describes each step as plain data: dictionaries, lists, strings and
integers.  It draws nothing.  The imgui program (:mod:`spimulator_gui.app`) calls
its methods; ``port/rust/src/session.rs`` is the same layer in Rust, and
``port/harness/compare_sessions.py`` checks that the two give the same data.

The engine writes to file descriptors 1 and 2 and reads descriptor 0, as the
command-line simulator does.  While it runs, this module points 1 and 2 at
temporary files, so what the program prints can be shown in a window, and feeds
descriptor 0 from a pipe.  A program that is about to read more than it has been
given stops first, with the status ``needs_input``.

The engine's state is global, so there is one session at a time.

Example:
    >>> import pathlib, tempfile
    >>> folder: tempfile.TemporaryDirectory[str] = tempfile.TemporaryDirectory()
    >>> path: pathlib.Path = pathlib.Path(folder.name, "one.asm")
    >>> _ = path.write_text("\t.globl main\nmain:\tli $t0, 5\n\tjr $ra\n")
    >>> session: Session = Session()
    >>> state: Json = session.open([str(path)], [])
    >>> state["status"], state["next"]["line"]
    ('ready', 2)
    >>> state = session.step()
    >>> state["step"]["c"], state["step"]["changed"]
    ('t0 = 5;', 't0 = 5')
    >>> session.run(100)["status"]
    'exited'
    >>> session.close()
    >>> folder.cleanup()
"""

import array
import fcntl
import json
import os
import re
import sys
import tempfile
import termios
from collections.abc import Callable
from typing import Any

from spimulator_py import (
    assembler_event,
    console,
    data,
    explain,
    explain_source,
    explain_views,
    instruction,
    machine,
    memory,
    options,
    parser,
    pseudo_op,
    run,
    spim,
    spim_utils,
    symbol_table,
    traps,
)
from spimulator_py import memory_layout as layout
from spimulator_py import registers as regs
from spimulator_py.explain_c import Operand, OperandKind
from spimulator_py.explain_views import StepFacts
from spimulator_py.inst import Instruction
from spimulator_py.machine import M32
from spimulator_py.opcode_table import Tok

# What the session gives a front end: a JSON object.
type Json = dict[str, Any]

# How many steps Back can go back over.
HISTORY_MAX: int = 1000

# The most instructions of startup or handler code run without showing them.
_HIDDEN_STEPS_MAX: int = 100_000

# The most instructions statement and run_to run before they give the window back;
# the state's stopped_at is then "limit", and the command can be given again.
RUN_LIMIT: int = 20_000

_STACK_ROWS_MAX: int = 96
_DATA_ROWS_MAX: int = 256
_ROWS_AT_AN_ADDRESS: int = 64
_WORD: int = 4
_DIGITS: str = "0123456789"

_READ_INT: int = 5
_READ_FLOAT: int = 6
_READ_DOUBLE: int = 7
_READ_STRING: int = 8
_READ_CHAR: int = 12
_READ_FILE: int = 14

# The settings a front end can change: its name for each, and the variable of
# options.py that holds it.  They take effect at the next open or restart.
_SETTINGS: dict[str, str] = {
    "bare": "bare_machine",
    "delayed_branches": "delayed_branches",
    "delayed_loads": "delayed_loads",
    "pseudo": "accept_pseudo_instructions",
    "mapped_io": "mapped_io",
    "quiet": "quiet",
}

# A word of a text that may be a register, a name or a number; in what a step did,
# also the words "an address", which stand for one.
_WORDS: re.Pattern[str] = re.compile(r"[A-Za-z0-9_.$]+")
_STEP_WORDS: re.Pattern[str] = re.compile(
    r"an address(?![A-Za-z0-9_.$])|[A-Za-z0-9_.$]+",
)

# One label definition in the assembler's listing.
_LABEL_LINE: re.Pattern[str] = re.compile(
    r"^line +(\d+)  label  (\S+) +defined at 0x([0-9a-f]{8})",
)


def _text(engine_text: str) -> str:
    """Engine text (one character per byte) as ordinary text."""
    return console.to_bytes(engine_text).decode("utf-8", "replace")


def _engine_text(text: str) -> str:
    """Ordinary text as the engine holds it, one character per byte."""
    return console.from_bytes(text.encode("utf-8", "surrogateescape"))


def _number(value: int) -> int:
    """A 32-bit value as the unsigned number a front end formats."""
    return value & M32


def _piece(text: str) -> Json:
    """A piece of a text that is no link."""
    return {"text": text, "register": -1, "address": 0}


def _register_named(name: str) -> int:
    """The place in a state's registers of the one with this name, or -1.

    Example:
        >>> _register_named("t0"), _register_named("pc"), _register_named("f2")
        (8, 32, -1)
    """
    known: list[str] = [*regs.INTEGER_REGISTER_NAMES, "pc", "hi", "lo"]
    return known.index(name) if name in known and name != "r0" else -1


def _register_written(name: str) -> int:
    """The register that name means after a ``$``, or -1.

    Example:
        >>> [_register_written(name) for name in ("zero", "29", "s8", "pc", "f2")]
        [0, 29, 30, -1, -1]
    """
    others: dict[str, int] = {"zero": 0, "r0": 0, "s8": regs.FRAME_POINTER_REGISTER}
    number: int
    if name in others:
        return others[name]
    elif 1 <= len(name) <= 2 and name.strip(_DIGITS) == "":
        number = int(name)
    else:
        number = _register_named(name)
    return number if number < len(regs.INTEGER_REGISTER_NAMES) else -1


def _apart(descriptor: int) -> int:
    """A copy of descriptor numbered 100 or more.

    The session's own descriptors go there, so that the first file the program
    opens is 3, as it is under the command-line simulator.
    """
    return fcntl.fcntl(descriptor, fcntl.F_DUPFD_CLOEXEC, 100)


class _Capture:
    """What the program and the engine print, kept instead of shown."""

    def __init__(self) -> None:
        """Open the temporary files that stand in for stdout and stderr."""
        # They live as long as the session, and close() closes them.
        self._files: list[Any] = []
        for _ in range(2):
            with tempfile.TemporaryFile() as file:
                self._files.append(os.fdopen(_apart(file.fileno()), "w+b"))
        self._saved: list[int] = []

    def __enter__(self) -> None:
        """Point descriptors 1 and 2 at the files."""
        sys.stdout.flush()
        sys.stderr.flush()
        self._saved = [_apart(1), _apart(2)]
        for descriptor, file in enumerate(self._files, start=1):
            os.dup2(file.fileno(), descriptor)

    def __exit__(self, *_: object) -> None:
        """Point them back where they were."""
        for descriptor, saved in enumerate(self._saved, start=1):
            os.dup2(saved, descriptor)
            os.close(saved)

    def take(self) -> tuple[bytes, bytes]:
        """What was written to stdout and stderr since the last call."""
        taken: list[bytes] = []
        for file in self._files:
            file.seek(0)
            taken.append(file.read())
            file.seek(0)
            file.truncate()
        return taken[0], taken[1]

    def close(self) -> None:
        """Delete the temporary files."""
        for file in self._files:
            file.close()


class _Input:
    """Descriptor 0 as a pipe that a front end types into."""

    def __init__(self) -> None:
        """Remember the real descriptor 0; :meth:`reset` makes the pipe."""
        self._saved: int = _apart(0)
        self._writer: int = -1
        self._written: bytes = b""

    def reset(self) -> None:
        """Start again with an empty pipe."""
        self.end()
        reader: int
        writer: int
        reader, writer = os.pipe()
        os.dup2(reader, 0)
        self._writer = _apart(writer)
        os.close(reader)
        os.close(writer)
        self._written = b""

    @property
    def ended(self) -> bool:
        """True once the program will meet the end of its input."""
        return self._writer < 0

    def write(self, text: bytes) -> None:
        """Give the program text to read; nothing happens after the end."""
        if not self.ended:
            os.write(self._writer, text)
            self._written += text

    def end(self) -> None:
        """Let the program meet the end of its input."""
        if self._writer >= 0:
            os.close(self._writer)
            self._writer = -1

    def waiting(self) -> bytes:
        """The input written and not yet read."""
        count: array.array[int] = array.array("i", [0])
        fcntl.ioctl(0, termios.FIONREAD, count)
        return self._written[len(self._written) - count[0] :]

    def close(self) -> None:
        """Give the real descriptor 0 back."""
        self.end()
        os.dup2(self._saved, 0)
        os.close(self._saved)


class Session:
    """One program: loaded, stepped, and described as data.

    Attributes:
        show_startup: stop in the startup and exception-handler code too,
            instead of running through it.
        handler: load the exception handler.
        handler_file: the handler's files, or "" for the built-in one.
    """

    def __init__(self) -> None:
        """Start with no program."""
        self.show_startup: bool = False
        self.handler: bool = True
        self.handler_file: str = ""
        self._capture: _Capture = _Capture()
        self._input: _Input = _Input()
        self._files: list[str] = []
        self._arguments: list[str] = []
        self._names: list[str] = []
        self._breakpoints: set[tuple[int, int]] = set()
        self._labels: dict[int, str] = {}
        self._label_places: dict[int, tuple[int, int]] = {}
        self._label_addresses: dict[str, int] = {}
        self._listing: str = ""
        self._tree: str = ""
        self._clear()

    def _clear(self) -> None:
        """Forget the run."""
        self._status: str = "empty"
        self._exit_status: int = 0
        self._output: str = ""
        self._messages: str = ""
        self._pending_output: bytes = b""
        self._history: list[Json] = []
        self._viewed: int = -1
        self._step_count: int = 0
        self._recorded: list[Json] = []

    def close(self) -> None:
        """Give the engine's descriptors back; the session is over."""
        explain_views.record_steps(None)
        explain_views.level = 0
        self._input.close()
        self._capture.close()

    # --- loading ----------------------------------------------------------

    def set(self, name: str, value: str) -> Json:
        """Change a setting; it takes effect at the next open or restart.

        Args:
            name: one of ``bare``, ``delayed_branches``, ``delayed_loads``,
                ``pseudo``, ``mapped_io``, ``quiet``, ``handler``,
                ``startup`` (all "0" or "1") or ``handler_file``.
            value: the new value.

        Returns:
            Json: the state.

        Raises:
            ValueError: there is no such setting.
        """
        match name:
            case "handler":
                self.handler = value == "1"
            case "startup":
                self.show_startup = value == "1"
            case "handler_file":
                self.handler_file = value
            case _ if name in _SETTINGS:
                setattr(options, _SETTINGS[name], value == "1")
            case _:
                raise ValueError(f"no setting {name}")
        return self.state()

    def settings(self) -> Json:
        """Every setting's name and value."""
        return {
            **{name: getattr(options, held) for name, held in _SETTINGS.items()},
            "handler": self.handler,
            "startup": self.show_startup,
            "handler_file": self.handler_file,
        }

    def open(self, files: list[str], arguments: list[str]) -> Json:
        """Load a program and stop before its first instruction.

        Args:
            files: the assembly files, in the order ``-f`` would load them.
            arguments: what the program finds in argv after its own name.

        Returns:
            Json: the state.
        """
        self._files = files
        self._arguments = arguments
        self._breakpoints.clear()
        return self.restart()

    def restart(self) -> Json:
        """Load the same program again, as :meth:`open` does."""
        self._clear()
        self._input.reset()
        # A jump in a delay slot nests the engine's run loop (see spim.main).
        sys.setrecursionlimit(max(sys.getrecursionlimit(), 100_000))
        if self._files:
            self._guard(self._load)
            if self._status == "ready":
                self._run_hidden()
        return self.state()

    def _load(self) -> None:
        """Assemble the files twice: for the syntax tree, then to run."""
        explain_views.level = 0
        explain_views.record_steps(None)
        parser.print_ast = parser.print_ast_only = True
        try:
            self._assemble()
        finally:
            parser.print_ast = parser.print_ast_only = False
        self._tree = self._capture.take()[1].decode("utf-8", "replace")

        events: list[str] = []
        self._assemble(events)
        self._listing = _text("".join(events))
        self._labels = {}
        self._label_places = {}
        self._label_addresses = {}
        file: int = 1  # the one the labels are in, which come file by file
        for line in self._listing.split("\n"):
            found: re.Match[str] | None = _LABEL_LINE.match(line)
            if found is not None:
                number: int = int(found[1])
                name: str = found[2]
                address: int = int(found[3], 16)
                file = next(
                    (
                        one
                        for one in range(file, explain_source.current() + 1)
                        if f"{name}:" in (explain_source.line_text(one, number) or "")
                    ),
                    file,
                )
                self._labels.setdefault(address, name)
                self._label_places.setdefault(address, (file, number))
                # The lowest, when files define their own.
                self._label_addresses[name] = min(
                    address,
                    self._label_addresses.get(name, address),
                )
        spim_utils.initialize_run_stack(
            [_engine_text(text) for text in (self._files[0], *self._arguments)],
        )
        undefined: str | None = symbol_table.undefined_symbol_string()
        if undefined is not None:
            console.message(f"The following symbols are undefined:\n{undefined}\n")
        elif pseudo_op.parse_errors_seen == 0:
            regs.cpu.program_counter = symbol_table.find_symbol_address(
                layout.DEFAULT_RUN_LOCATION,
            )
            self._status = "ready"
            explain_views.level = 1
            explain_views.record_steps(self._record)
            return
        else:
            pass  # the parser has printed its errors
        self._status = "error"
        self._exit_status = 2 if undefined is None else 1

    def _assemble(self, events: list[str] | None = None) -> None:
        """Clear the machine and assemble the files into it.

        Args:
            events: collects the lines ``-listing`` would write.
        """
        pseudo_op.parse_errors_seen = 0
        traps.first_bad_exception = -1
        traps.exception_occurred = False
        options.spim_return_value = 0
        handler_files: str = (
            _engine_text(self.handler_file) or spim_utils.DEFAULT_EXCEPTIONS
        )
        spim_utils.initialize_world(handler_files if self.handler else None, False)
        self._names = ["the exception handler"] * explain_source.current()
        if events is not None:
            assembler_event.observer = lambda event: events.append(
                spim.listing_line(event),
            )
        try:
            for name in self._files:
                if not spim_utils.read_assembly_file(_engine_text(name)):
                    pseudo_op.parse_errors_seen += 1
                    return
                self._names.append(name)
        finally:
            assembler_event.observer = None

    def _guard(self, action: Callable[[], None]) -> None:
        """Do action with the engine's output captured and its failures kept."""
        try:
            with self._capture:
                action()
        except console.RunError:
            self._status = "error"
            self._exit_status = options.spim_return_value or 1
        except SystemExit as stop:
            self._status = "error"
            self._exit_status = stop.code if isinstance(stop.code, int) else 1
        output: bytes
        messages: bytes
        output, messages = self._capture.take()
        self._pending_output += output
        self._output += self._pending_output.decode("utf-8", "replace")
        self._pending_output = b""
        self._messages += messages.decode("utf-8", "replace")

    # --- running ----------------------------------------------------------

    def step(self) -> Json:
        """Run one instruction of the program."""
        self._viewed = len(self._history) - 1
        if self._can_run():
            self._advance()
        return self.state()

    def statement(self) -> Json:
        """Run to the end of the C statement (or, without one, of the line)."""
        start: tuple[int, int] = self._statement_place()
        state: Json = self._run_until(
            RUN_LIMIT, lambda: self._statement_place() != start
        )
        if state["stopped_at"] == "place":
            state["stopped_at"] = ""
        return state

    def run_to(self, file: int, line: int) -> Json:
        """Run until line of file is next, or anything else stops the program."""
        return self._run_until(RUN_LIMIT, lambda: self._starts_line((file, line)))

    def run(self, steps: int) -> Json:
        """Run up to steps instructions, to a breakpoint or the end.

        A front end calls this again and again, so that its window stays
        alive; the status says whether there is more to run.
        """
        state: Json = self._run_until(steps, lambda: False)
        if state["stopped_at"] == "limit":
            state["stopped_at"] = ""
        return state

    def _run_until(self, steps: int, arrived: Callable[[], bool]) -> Json:
        """Run up to steps instructions, and say what stopped the run.

        Args:
            steps: the most instructions to run.
            arrived: true when the program is where it was to stop.

        Returns:
            Json: the state; its ``stopped_at`` is ``breakpoint``, ``place``,
            ``limit``, or "" when the program stopped by itself.
        """
        stopped_at: str = ""
        while stopped_at == "" and self._can_run():
            self._advance()
            steps -= 1
            if self._at_breakpoint():
                stopped_at = "breakpoint"
            elif arrived():
                stopped_at = "place"
            elif steps <= 0:
                stopped_at = "limit"
            else:
                pass  # go on
        self._viewed = len(self._history) - 1
        state: Json = self.state()
        state["stopped_at"] = stopped_at
        return state

    def _can_run(self) -> bool:
        """True when the program can run its next instruction now."""
        if self._status == "needs_input" and self._has_input():
            self._status = "ready"
        elif self._status == "ready" and not self._has_input():
            self._status = "needs_input"
        else:
            pass  # it stays as it is
        return self._status == "ready"

    def _advance(self) -> None:
        """Run the next instruction, keep its record, and skip hidden code."""
        self._execute()
        for record in self._recorded:
            self._step_count += 1
            record["number"] = self._step_count
            record["output_length"] = len(self._output)
            self._history.append(record)
        del self._history[:-HISTORY_MAX]
        self._viewed = len(self._history) - 1
        self._run_hidden()

    def _run_hidden(self) -> None:
        """Run through startup and handler code, unless it is to be shown."""
        explain_views.level = 0
        for _ in range(_HIDDEN_STEPS_MAX):
            if self.show_startup or not self._is_hidden() or not self._can_run():
                break
            self._execute()
        explain_views.level = 1
        self._can_run()

    def _is_hidden(self) -> bool:
        """True when the next instruction is startup or handler code."""
        following: Instruction | None = self._next_instruction()
        return following is not None and explain_source.is_startup(
            following.source_file,
        )

    def _execute(self) -> None:
        """Run one instruction; its facts go to :meth:`_record`."""
        self._recorded = []

        def one() -> None:
            """Run it, and note the status if the program ended."""
            if not run.run_spim(regs.cpu.program_counter, 1, False):
                self._status = "exited"
                self._exit_status = options.spim_return_value
                if traps.first_bad_exception != -1 and self._exit_status == 0:
                    self._exit_status = 128 + traps.first_bad_exception

        self._guard(one)

    def _next_instruction(self) -> Instruction | None:
        """The instruction the program counter is at, or None."""
        return memory.peek_instruction(regs.cpu.program_counter)[1]

    def _next_place(self) -> tuple[int, int]:
        """The file and line of the next instruction; (0, 0) for none."""
        following: Instruction | None = self._next_instruction()
        if following is None or following.source_file == 0:
            return 0, 0
        return following.source_file, following.source_line_number

    def _statement_place(self) -> tuple[int, int]:
        """The file, and the first line of the C statement that runs next."""
        file: int
        line: int
        file, line = self._next_place()
        return file, explain_source.statement(file, line)[1] or line

    def _starts_line(self, place: tuple[int, int]) -> bool:
        """True when the next instruction is the first one of place."""
        if self._next_place() != place:
            return False
        before: Instruction | None = memory.peek_instruction(
            (regs.cpu.program_counter - _WORD) & M32,
        )[1]
        return before is None or place != (
            before.source_file,
            before.source_line_number,
        )

    def _at_breakpoint(self) -> bool:
        """True when a breakpoint is on the line about to start."""
        return any(self._starts_line(place) for place in self._breakpoints)

    def toggle_breakpoint(self, file: int, line: int) -> Json:
        """Put a breakpoint on line of file, or take it off."""
        self._breakpoints ^= {(file, line)}
        return self.state()

    # --- input ------------------------------------------------------------

    def input(self, text: str) -> Json:
        """Give the program text to read (with its newline, if it has one)."""
        self._input.write(text.encode("utf-8", "surrogateescape"))
        self._can_run()
        return self.state()

    def end_input(self) -> Json:
        """Let the program meet the end of its input, as Ctrl-D does."""
        self._input.end()
        self._can_run()
        return self.state()

    def _has_input(self) -> bool:
        """False when the next instruction reads more than there is to read."""
        following: Instruction | None = self._next_instruction()
        if (
            self._input.ended
            or following is None
            or following.opcode != Tok.SYSCALL_OPCODE
        ):
            return True
        registers: list[int] = regs.cpu.general_purpose_registers
        waiting: bytes = self._input.waiting()
        match registers[regs.VALUE_REGISTER_0]:
            case n if n == _READ_INT:
                # The number is read after any white space, with the byte after it.
                return b"\n" in waiting.lstrip()
            case n if n in (_READ_FLOAT, _READ_DOUBLE):
                return b"\n" in waiting
            case n if n == _READ_STRING:
                size: int = registers[regs.ARGUMENT_REGISTER_1]
                return b"\n" in waiting or len(waiting) >= size - 1
            case n if n == _READ_CHAR:
                return len(waiting) > 0
            case n if n == _READ_FILE:
                return registers[regs.ARGUMENT_REGISTER_0] != 0 or len(waiting) > 0
            case _:
                return True

    # --- the step records -------------------------------------------------

    def back(self) -> Json:
        """Show the step before the one shown; the program does not move."""
        self._viewed = max(self._viewed - 1, min(0, len(self._history) - 1))
        return self.state()

    def forward(self) -> Json:
        """Show the step after the one shown."""
        self._viewed = min(self._viewed + 1, len(self._history) - 1)
        return self.state()

    def latest(self) -> Json:
        """Show the step the program made last."""
        self._viewed = len(self._history) - 1
        return self.state()

    def _record(self, facts: StepFacts) -> None:
        """Describe the step the engine has just made."""
        statement: str | None = explain_source.statement(facts.file, facts.line)[0]
        heading: str | None = explain_source.heading(facts.file, facts.line)[0]
        record: Json = {
            "number": 0,
            "address": facts.program_counter,
            "file": facts.file,
            "line": facts.line,
            "text": _text(facts.source_text or facts.real_text),
            "real": _text(facts.real_text),
            "mnemonic": facts.source.mnemonic
            if facts.has_source
            else facts.real.mnemonic,
            "part": facts.part,
            "parts": facts.part_count,
            "pseudo": facts.from_pseudo,
            "runs": facts.execution_count,
            "statement": _text(statement or ""),
            "heading": _text(heading or ""),
            "routine": _text(explain_source.routine(facts.file, facts.line) or ""),
            "c": _text(facts.source_c or facts.real_c),
            "changed": _text(facts.line_outcome if facts.ends_line else ""),
            "real_c": _text(facts.real_c),
            "real_changed": _text(facts.real_outcome),
            "reads": [
                {"register": fact.number, "value": _number(fact.before)}
                for fact in facts.reads
            ],
            "writes": [
                {
                    "register": fact.number,
                    "before": _number(fact.before),
                    "after": _number(fact.after),
                }
                for fact in facts.writes
            ],
            "memory": self._memory_access(facts),
            "operands": self._operands(facts),
            "syscall": facts.syscall_number if facts.is_syscall else -1,
            "exception": facts.exception_code if facts.raised_exception else -1,
            "delay_slot": facts.in_delay_slot,
            "jumped": facts.transfers,
            "bits": self._bits(facts.instruction),
            "detail": _text(explain.machine_prose(facts.instruction)),
            "registers": self._registers(),
            "output_length": 0,
        }
        self._recorded.append(record)

    @staticmethod
    def _registers() -> list[int]:
        """$0 to $31, then PC, HI and LO."""
        return [
            *(_number(value) for value in regs.cpu.general_purpose_registers),
            _number(regs.cpu.program_counter),
            _number(regs.cpu.multiply_divide_high),
            _number(regs.cpu.multiply_divide_low),
        ]

    @staticmethod
    def _variable(facts: StepFacts, operand: str) -> str:
        """The C variable the source's SYMBOL TABLE names operand, or ""."""
        return _text(
            explain_source.variable(facts.file, facts.line, operand) or "",
        )

    def _memory_access(self, facts: StepFacts) -> Json | None:
        """The memory the step read or wrote, or None."""
        if not (facts.reads_memory or facts.writes_memory):
            return None
        return {
            "address": facts.memory_address,
            "width": facts.memory_width,
            "wrote": facts.writes_memory,
            "before": _number(facts.memory_before),
            "after": _number(facts.memory_after),
            "name": self._operand_variable(facts),
        }

    def _operand_variable(self, facts: StepFacts) -> str:
        """The C variable of the step's memory operand, or ""."""
        for operand in facts.source.operands if facts.has_source else []:
            if operand.kind in (OperandKind.MEMORY, OperandKind.LABEL):
                name: str = self._variable(facts, operand.text)
                if name != "":
                    return name
        return ""

    def _operands(self, facts: StepFacts) -> list[Json]:
        """The operands as the source writes them, with the page of each."""
        operands: list[Operand] = (
            facts.source.operands if facts.has_source else facts.real.operands
        )
        return [
            {
                "text": _text(operand.text),
                "page": self._operand_page(operand),
                "name": self._variable(facts, operand.text)
                if operand.kind != OperandKind.NUMBER
                else "",
                "register": operand.register_number
                if operand.kind in (OperandKind.REGISTER, OperandKind.MEMORY)
                else -1,
                "offset": operand.number if operand.kind == OperandKind.MEMORY else 0,
                "address": self._operand_address(facts, operand),
            }
            for operand in operands
        ]

    def _operand_address(self, facts: StepFacts, operand: Operand) -> int:
        """What operand read or wrote, or its label's address; 0 for none."""
        match operand.kind:
            case OperandKind.MEMORY if facts.reads_memory or facts.writes_memory:
                return facts.memory_address
            case OperandKind.LABEL:
                return self._label_addresses.get(_text(operand.text), 0)
            case _:
                return 0

    @staticmethod
    def _operand_page(operand: Operand) -> str:
        """The page that explains operand, or ""."""
        match operand.kind:
            case OperandKind.REGISTER if 0 <= operand.register_number < 32:
                return f"reg:{regs.INTEGER_REGISTER_NAMES[operand.register_number]}"
            case OperandKind.MEMORY:
                return "term:base-offset"
            case OperandKind.LABEL:
                return "term:label"
            case _:
                return "term:immediate"

    @staticmethod
    def _bits(executed: Instruction) -> Json:
        """The instruction's 32 bits, cut into its format's fields."""
        encoding: int = instruction.instruction_encode(executed) & M32
        format_: explain.Format
        roles: str
        format_, roles = explain.field_roles(executed)
        widths: list[tuple[str, int, int]]
        match format_:
            case explain.Format.R:
                widths = [
                    ("opcode", 31, 26),
                    ("rs", 25, 21),
                    ("rt", 20, 16),
                    ("rd", 15, 11),
                    ("shamt", 10, 6),
                    ("funct", 5, 0),
                ]
            case explain.Format.I:
                widths = [
                    ("opcode", 31, 26),
                    ("rs", 25, 21),
                    ("rt", 20, 16),
                    ("immediate", 15, 0),
                ]
            case explain.Format.J:
                widths = [("opcode", 31, 26), ("target", 25, 0)]
            case _:
                widths = []
        return {
            "encoding": encoding,
            "format": format_.name,
            "roles": _text(roles),
            "fields": [
                {
                    "name": name,
                    "high": high,
                    "low": low,
                    "value": (encoding >> low) & ((1 << (high - low + 1)) - 1),
                }
                for name, high, low in widths
            ],
        }

    # --- what a front end shows ---------------------------------------------

    def state(self) -> Json:
        """Where the program is, and the step being shown."""
        following: Instruction | None = (
            self._next_instruction()
            if self._status in ("ready", "needs_input")
            else None
        )
        file: int
        line: int
        file, line = self._next_place() if following is not None else (0, 0)
        return {
            "status": self._status,
            "exit_status": self._exit_status,
            "next": {
                "address": regs.cpu.program_counter if following is not None else 0,
                "file": file,
                "line": line,
            },
            "step": self._history[self._viewed] if self._viewed >= 0 else None,
            "viewing": self._viewed + 1,
            "steps": len(self._history),
            "output": self._output,
            "messages": self._messages,
            "registers": self._registers(),
            "breakpoints": [list(place) for place in sorted(self._breakpoints)],
            "stopped_at": "",
            "segments": self._segments(),
        }

    def program(self) -> Json:
        """The source files: each line's text, address, label and C statement."""
        addresses: dict[tuple[int, int], int] = {}
        segments: list[tuple[int, list[Instruction | None]]] = [
            (layout.TEXT_BOTTOM, memory.text_segment),
            (layout.KERNEL_TEXT_BOTTOM, memory.kernel_text_segment),
        ]
        for bottom, segment in segments:
            for index, assembled in enumerate(segment):
                if assembled is not None and assembled.source_file != 0:
                    addresses.setdefault(
                        (assembled.source_file, assembled.source_line_number),
                        bottom + index * _WORD,
                    )
        files: list[Json] = []
        for file, name in enumerate(self._names, start=1):
            startup: bool = explain_source.is_startup(file)
            if startup and not self.show_startup:
                continue
            lines: list[Json] = []
            line: int = 1
            while (text := explain_source.line_text(file, line)) is not None:
                statement: str | None
                first_line: int
                statement, first_line = explain_source.statement(file, line)
                lines.append(
                    {
                        "line": line,
                        "text": _text(text),
                        "address": addresses.get((file, line), 0),
                        "statement": _text(statement or "")
                        if first_line == line
                        else "",
                        "label": _text(explain_source.label(file, line) or ""),
                    },
                )
                line += 1
            files.append(
                {"file": file, "name": name, "startup": startup, "lines": lines},
            )
        return {"files": files}

    def assembly(self) -> Json:
        """What the assembler did: its syntax tree, and what it stored where."""
        return {"tree": self._tree, "listing": self._listing}

    def memory(self, region: str) -> Json:
        """The words of one region of memory.

        Args:
            region: ``stack``, ``data``, ``program``, or an address in hex,
                for the 64 words around it.

        Returns:
            Json: ``rows``, lowest address first.  Each has its ``address``,
            ``value``, ``name`` (a C variable, a label, or "") and ``text``
            (in the program, the instruction).

        Raises:
            ValueError: region is neither a region's name nor an address.
        """
        if self._status == "empty":
            return {"region": region, "rows": []}
        rows: list[Json]
        match region:
            case "stack":
                rows = self._stack_rows()
            case "data":
                start: int = layout.DATA_BOTTOM + 0x10000
                words: int = (data.current_data_location() - start + 3) // _WORD
                rows = self._rows(start, min(max(words, 0), _DATA_ROWS_MAX))
            case "program":
                rows = [
                    {
                        "address": address,
                        "value": _number(assembled.encoding),
                        "name": _text(self._labels.get(address, "")),
                        "text": _text(instruction.instruction_to_string(address)),
                    }
                    for index, assembled in enumerate(memory.text_segment)
                    if assembled is not None
                    and (
                        self.show_startup
                        or not explain_source.is_startup(assembled.source_file)
                    )
                    for address in [layout.TEXT_BOTTOM + index * _WORD]
                ]
            case _:
                middle: int = int(region, 16) & M32 & ~3
                rows = self._rows(
                    max(middle - _ROWS_AT_AN_ADDRESS // 2 * _WORD, 0),
                    _ROWS_AT_AN_ADDRESS,
                )
        return {"region": region, "rows": rows}

    def _segments(self) -> list[list[int]]:
        """The memory the program has: each part's bottom, and the end of it."""
        if self._status == "empty":
            return []
        return [
            [layout.TEXT_BOTTOM, memory.text_top],
            [layout.DATA_BOTTOM, memory.data_top],
            # Its last byte, the largest int32_t, is nearly always a number.
            [memory.stack_bottom, layout.STACK_TOP - _WORD],
            # The exception handler starts here.  Nothing is under it, and its
            # bottom, the least int32_t, is nearly always a number too.
            [layout.KERNEL_TEXT_BOTTOM + 0x180, memory.kernel_text_top],
            [layout.KERNEL_DATA_BOTTOM, memory.kernel_data_top],
        ]

    def is_address(self, value: int) -> bool:
        """Whether value lies in the program's memory, so that it is a link."""
        return any(low <= value < high for low, high in self._segments())

    def locate(self, typed: str) -> Json:
        """Where a front end shows an address.

        Args:
            typed: the address, in hex.

        Returns:
            Json: the ``address`` of the word it is in, the ``region`` that shows
            it (``an address`` when no other does), the word's ``value``, ``name``
            and ``text``, and the ``file`` and ``line`` of its instruction or of the
            label defined there (0 for none that is shown).

        Raises:
            ValueError: typed is no address.
        """
        exact: int = int(typed, 16) & M32
        address: int = exact & ~3
        file: int = 0
        line: int = 0
        found: Instruction | None = memory.peek_instruction(address)[1]
        if (
            self._status != "empty"
            and found is not None
            and found.source_file != 0
            and (self.show_startup or not explain_source.is_startup(found.source_file))
        ):
            file, line = found.source_file, found.source_line_number
        if self._status != "empty" and file == 0:
            # No instruction: the line that defines a label of data.
            file, line = self._label_places.get(exact, (0, 0))
            if explain_source.is_startup(file) and not self.show_startup:
                file, line = 0, 0
        whole: str = f"{address:08x}"
        for region in ("stack", "data", "program", whole):
            for row in self.memory(region)["rows"]:
                if row["address"] == address:
                    return {
                        "address": address,
                        "region": "an address" if region == whole else region,
                        "value": row["value"],
                        "name": row["name"],
                        "text": row["text"],
                        "file": file,
                        "line": line,
                    }
        return {
            "address": address,
            "region": "an address",
            "value": 0,
            "name": "",
            "text": "",
            "file": file,
            "line": line,
        }

    def links(self, kind: str, text: str) -> Json:
        """The registers and addresses in a text, for a front end to make links of.

        Args:
            kind: ``step`` for the shown step's C and what it changed, ``program``
                for instructions, the syntax tree and the listing, ``message`` for
                what the simulator said.
            text: the text.

        Returns:
            Json: ``pieces``, which make up text.  Each has its ``text``, a
            ``register`` (its place among a state's, or -1) and an ``address`` (or
            0).

        Raises:
            ValueError: there is no such kind.
        """
        if kind not in ("step", "program", "message"):
            raise ValueError(f"no kind {kind!r}")
        pieces: list[Json] = []
        plain: int = 0
        pattern: re.Pattern[str] = _STEP_WORDS if kind == "step" else _WORDS
        for found in pattern.finditer(text):
            # A full stop ends a sentence, not a name.
            word: str = found[0].rstrip(".")
            number: int
            address: int
            number, address = self._classify(kind, text, found.start(), word)
            if number < 0 and address == 0:
                continue
            if plain < found.start():
                pieces.append(_piece(text[plain : found.start()]))
            pieces.append({"text": word, "register": number, "address": address})
            plain = found.start() + len(word)
        if plain < len(text):
            pieces.append(_piece(text[plain:]))
        return {"pieces": pieces}

    def _classify(self, kind: str, text: str, start: int, word: str) -> tuple[int, int]:
        """The register and the address that word, at start in text, is."""
        if word == "":
            return -1, 0
        elif word == "an address":
            return -1, self._unwritten_address(text[start + len(word) :])
        elif word[0] == "$":
            return _register_written(word[1:]), 0
        elif len(word) > 2 and word.startswith("0x"):
            # In the listing an instruction's encoding is after a tab, or alone on a
            # line; it may look like an address.
            before: str = text[max(start - 3, 0) : start]
            is_encoding: bool = kind == "program" and (
                before.endswith("\t") or before in ("  ", "\n  ")
            )
            return -1, 0 if is_encoding else self._address_written(word[2:], 16)
        elif word[0] in _DIGITS:
            if kind == "step" and text[max(start - 1, 0) : start] != "-":
                return -1, self._address_written(word, 10)
            elif kind == "message" and len(word) == 8:
                return -1, self._address_written(word, 16)
            else:
                return -1, 0
        elif kind == "message":
            return -1, 0  # a name there may be an English word
        elif kind == "step":
            number: int
            address: int
            number, address = self._variable_named(word)
            if number >= 0 or address != 0:
                return number, address
            # "at" is an English word more often than it is $at.
            number = -1 if word == "at" else _register_named(word)
            if number >= 0:
                return number, 0
        else:
            pass  # only a label can be named in a program's text
        return -1, self._label_addresses.get(word, 0)

    def _address_written(self, digits: str, base: int) -> int:
        """The address digits write in base; 0 when it is not the program's."""
        allowed: str = _DIGITS if base == 10 else _DIGITS + "abcdefABCDEF"
        if len(digits) > (10 if base == 10 else 8) or digits.strip(allowed) != "":
            return 0
        value: int = int(digits, base)
        return value if self.is_address(value) else 0

    def _unwritten_address(self, after: str) -> int:
        """What "an address" stands for in what the shown step changed."""
        if self._viewed < 0:
            return 0
        step: Json = self._history[self._viewed]
        when: str = "before" if after.startswith(" -> ") else "after"
        writes: list[Json] = step["writes"]
        value: int = 0
        if step["memory"] is not None and step["memory"]["wrote"]:
            value = step["memory"][when]
        elif len(writes) == 1:
            value = writes[0][when]
        else:
            return 0
        return value if self.is_address(value) else 0

    def _variable_named(self, name: str) -> tuple[int, int]:
        """The register or address of the shown step's operand of that C name."""
        operands: list[Json] = (
            self._history[self._viewed]["operands"] if self._viewed >= 0 else []
        )
        for operand in operands:
            if operand["name"] != name:
                continue
            elif operand["page"].startswith("reg:"):
                return operand["register"], 0
            elif operand["address"] != 0:
                return -1, operand["address"]
            else:
                pass  # a later operand may have an address
        return -1, 0

    def _rows(self, start: int, count: int) -> list[Json]:
        """Count words from start, each named by the label defined there."""
        return [
            {
                "address": address,
                "value": _number(explain.peek(address, _WORD)),
                "name": self._labels.get(address, ""),
                "text": "",
            }
            for address in (
                (start + index * _WORD) & M32
                for index in range(min(count, (M32 + 1 - start) // _WORD))
            )
        ]

    def _stack_rows(self) -> list[Json]:
        """The stack: a little below $sp, up to the program's arguments."""
        registers: list[int] = regs.cpu.general_purpose_registers
        stack: int = _number(registers[regs.STACK_POINTER_REGISTER]) & ~3
        frame: int = _number(registers[regs.FRAME_POINTER_REGISTER])
        if not memory.stack_bottom <= stack < layout.STACK_TOP:
            return []
        start: int = max(stack - 4 * _WORD, memory.stack_bottom)
        rows: list[Json] = self._rows(
            start,
            min((layout.STACK_TOP - start) // _WORD, _STACK_ROWS_MAX),
        )
        file: int
        line: int
        file, line = self._next_place()
        for row in rows:
            for base, register in ((frame, "$fp"), (stack, "$sp")):
                offset: int = machine.s32(row["address"] - base)
                name: str | None = explain_source.variable(
                    file,
                    line,
                    f"{offset}({register})",
                )
                if name is not None:
                    row["name"] = _text(name)
                    break
        return rows


def dumps(value: Json) -> str:
    """Value as one line of JSON, as the Rust port writes it."""
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def command(session: Session, line: str) -> Json:
    r"""Do one command: a word and its arguments, separated by tabs.

    The commands are the session's methods.  ``open`` takes the files, then
    ``--``, then the program's arguments; ``input`` adds the newline.

    Args:
        session: the session.
        line: the command.

    Returns:
        Json: what the method returned.

    Raises:
        ValueError: there is no such command, or an argument is wrong.

    Example:
        >>> session: Session = Session()
        >>> command(session, "set\tdelayed_branches\t0")["status"]
        'empty'
        >>> command(session, "memory\tstack")
        {'region': 'stack', 'rows': []}
        >>> session.close()
    """
    match line.split("\t"):
        case ["set", name, value]:
            return session.set(name, value)
        case ["open", *words]:
            split: int = words.index("--") if "--" in words else len(words)
            return session.open(words[:split], words[split + 1 :])
        case ["run", steps]:
            return session.run(int(steps))
        case ["run_to", file, at]:
            return session.run_to(int(file), int(at))
        case ["break", file, at]:
            return session.toggle_breakpoint(int(file), int(at))
        case ["input", *text]:
            return session.input("\t".join(text) + "\n")
        case ["memory", region]:
            return session.memory(region)
        case ["locate", address]:
            return session.locate(address)
        case ["links", kind, *text] if text:
            return session.links(kind, "\t".join(text))
        case [
            "restart"
            | "step"
            | "statement"
            | "back"
            | "forward"
            | "latest"
            | "end_input"
            | "program"
            | "assembly"
            | "state"
            | "settings" as name
        ]:
            return getattr(session, name)()
        case _:
            raise ValueError(f"no command {line!r}")
