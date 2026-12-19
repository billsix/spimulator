"""Assemble-time events, for the ``-listing`` trace (assembler-event.c).

The assembler announces what it does (a label defined, an instruction or a
datum stored, a forward reference made or patched) through these functions.
When an observer is installed (spim.py installs one for ``-listing FILE``) it
receives an :class:`Event`; otherwise each function returns at once.

Example:
    An observer is any function of one event; a list's ``append`` collects them:

    >>> from spimulator_py import assembler_event
    >>> events: list[Event] = []
    >>> assembler_event.observer = events.append
    >>> label_definition(0x400000, "main", True)
    >>> data_word(0x10000000, 7)
    >>> [event.kind.name for event in events]
    ['LABEL_DEFINITION', 'DATA_WORD']
    >>> assembler_event.observer = None
"""

from collections.abc import Callable
from dataclasses import dataclass
from enum import Enum, auto

from . import scanner


class Kind(Enum):
    """What happened: the kind of an :class:`Event`.

    Example:
        >>> Kind.DATA_WORD.name, len(Kind)
        ('DATA_WORD', 9)
    """

    LABEL_DEFINITION = auto()
    TEXT_INSTRUCTION = auto()
    DATA_BYTE = auto()
    DATA_HALF = auto()
    DATA_WORD = auto()
    DATA_DOUBLE = auto()
    DATA_STRING = auto()
    FORWARD_REF = auto()
    FORWARD_RESOLVED = auto()


@dataclass
class Event:
    """One assemble-time event.

    Attributes:
        kind: what happened.
        source_line: the scanner's line number at the time.
        address: the address the event touches.
        name: the label or symbol involved, if any.
        flag: LABEL_DEFINITION: the label is global; DATA_STRING: it is
            NUL-terminated.
        value: the stored integer, string length or resolved value.
        double: DATA_DOUBLE's value.

    Example:
        >>> event: Event = Event(Kind.DATA_BYTE, source_line=3, address=0x10000000)
        >>> event.name, event.flag, event.value, event.double
        ('', False, 0, 0.0)
    """

    kind: Kind
    source_line: int
    address: int
    name: str = ""
    flag: bool = False
    value: int = 0
    double: float = 0.0


observer: Callable[[Event], None] | None = None
"""The installed observer, or None."""


def _fire(
    kind: Kind,
    address: int,
    name: str = "",
    flag: bool = False,
    value: int = 0,
    double: float = 0.0,
) -> None:
    """Hand an event to the observer (the caller checked there is one).

    The event's source line is the scanner's current line number.

    Raises:
        AssertionError: no observer is installed.

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> _fire(Kind.DATA_HALF, 0x10000004, value=9)
        >>> events[0].source_line == scanner.line_no, events[0].value
        (True, 9)
        >>> assembler_event.observer = None
        >>> _fire(Kind.DATA_HALF, 0x10000004)
        Traceback (most recent call last):
            ...
        AssertionError: _fire: observer is None
    """
    if observer is None:
        raise AssertionError("_fire: observer is None")
    observer(Event(kind, scanner.line_no, address, name, flag, value, double))


def label_definition(address: int, name: str, is_global: bool) -> None:
    """A label became defined at address.

    Does nothing when no observer is installed.

    Args:
        address: the label's address.
        name: the label.
        is_global: whether the label is global (``.globl``).

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> label_definition(0x400000, "main", True)
        >>> events[0].kind.name, hex(events[0].address), events[0].name, events[0].flag
        ('LABEL_DEFINITION', '0x400000', 'main', True)
        >>> assembler_event.observer = None
    """
    if observer is not None:
        _fire(Kind.LABEL_DEFINITION, address, name=name, flag=is_global)


def text_instruction(address: int, encoding: int) -> None:
    """An instruction was stored at address.

    Does nothing when no observer is installed.

    Args:
        address: where it was stored.
        encoding: its machine word.

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> text_instruction(0x400000, 0x0000000c)
        >>> events[0].kind.name, events[0].value
        ('TEXT_INSTRUCTION', 12)
        >>> assembler_event.observer = None
    """
    if observer is not None:
        _fire(Kind.TEXT_INSTRUCTION, address, value=encoding)


def data_byte(address: int, value: int) -> None:
    """A ``.byte`` was stored at address.

    Does nothing when no observer is installed.

    Args:
        address: where it was stored.
        value: the byte.

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> data_byte(0x10000000, 65)
        >>> events[0].kind.name, events[0].value
        ('DATA_BYTE', 65)
        >>> assembler_event.observer = None
    """
    if observer is not None:
        _fire(Kind.DATA_BYTE, address, value=value)


def data_half(address: int, value: int) -> None:
    """A ``.half`` was stored at address.

    Does nothing when no observer is installed.

    Args:
        address: where it was stored.
        value: the halfword.

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> data_half(0x10000000, 513)
        >>> events[0].kind.name, events[0].value
        ('DATA_HALF', 513)
        >>> assembler_event.observer = None
    """
    if observer is not None:
        _fire(Kind.DATA_HALF, address, value=value)


def data_word(address: int, value: int) -> None:
    """A ``.word`` was stored at address.

    Does nothing when no observer is installed.

    Args:
        address: where it was stored.
        value: the word.

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> data_word(0x10000000, -1)
        >>> events[0].kind.name, events[0].value
        ('DATA_WORD', -1)
        >>> assembler_event.observer = None
    """
    if observer is not None:
        _fire(Kind.DATA_WORD, address, value=value)


def data_double(address: int, value: float) -> None:
    """A ``.double`` was stored at address.

    Does nothing when no observer is installed.

    Args:
        address: where it was stored.
        value: the double.

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> data_double(0x10000000, 2.5)
        >>> events[0].kind.name, events[0].double
        ('DATA_DOUBLE', 2.5)
        >>> assembler_event.observer = None
    """
    if observer is not None:
        _fire(Kind.DATA_DOUBLE, address, double=value)


def data_string(address: int, length: int, null_terminated: bool) -> None:
    """A ``.ascii`` or ``.asciiz`` string was stored at address.

    Does nothing when no observer is installed.

    Args:
        address: where its first byte was stored.
        length: its length in bytes, without the NUL.
        null_terminated: whether a NUL follows it (``.asciiz``).

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> data_string(0x10000000, 5, True)
        >>> events[0].kind.name, events[0].value, events[0].flag
        ('DATA_STRING', 5, True)
        >>> assembler_event.observer = None
    """
    if observer is not None:
        _fire(Kind.DATA_STRING, address, value=length, flag=null_terminated)


def forward_ref(address: int, symbol: str) -> None:
    """The instruction or datum at address uses the undefined symbol.

    Does nothing when no observer is installed.

    Args:
        address: the user's address.
        symbol: the label not yet defined.

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> forward_ref(0x400004, "loop")
        >>> events[0].kind.name, events[0].name
        ('FORWARD_REF', 'loop')
        >>> assembler_event.observer = None
    """
    if observer is not None:
        _fire(Kind.FORWARD_REF, address, name=symbol)


def forward_resolved(address: int, symbol: str, value: int) -> None:
    """The forward reference at address was patched with symbol's value.

    Does nothing when no observer is installed.

    Args:
        address: the patched instruction or datum.
        symbol: the label, now defined.
        value: the label's address.

    Example:
        >>> from spimulator_py import assembler_event
        >>> events: list[Event] = []
        >>> assembler_event.observer = events.append
        >>> forward_resolved(0x400004, "loop", 0x400020)
        >>> events[0].kind.name, events[0].name, hex(events[0].value)
        ('FORWARD_RESOLVED', 'loop', '0x400020')
        >>> assembler_event.observer = None
    """
    if observer is not None:
        _fire(Kind.FORWARD_RESOLVED, address, name=symbol, value=value)
