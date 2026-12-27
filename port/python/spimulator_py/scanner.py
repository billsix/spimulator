r"""The lexical scanner: source bytes to tokens (the C engine's scanner.c).

The scanner reads one line at a time (like ``fgets`` with a 4096-byte
buffer) and hands out tokens through a three-token lookahead buffer:
:func:`peek`, :func:`peek2` and :func:`advance`.  The parser calls them.

Quirks of the C scanner that a program can see, kept on purpose:

* ``,`` is white space, so ``add $t0 $t1 $t2`` is accepted;
* ``;`` ends a statement like a newline;
* ``-`` followed by a digit starts a negative number (so ``8 -4`` is two
  numbers);
* integers are decimal or ``0x`` hex, and wrap silently to 32 bits;
* a name defined as a constant (``X = 5``) is replaced by its value as it
  is scanned, which depends on how far ahead the lookahead buffer has read.

Tokens are numbered as in opcodes.py (structural tokens from 256; a
punctuation character is its own character code).  Text is a ``str`` with
one character per byte.

The scanner's state and :data:`line_no`, :data:`statement_line_no` and
:data:`scan_value` are module globals that are rebound as it runs, so other
modules read them as ``scanner.line_no``.

Example:
    The tokens of one line: a keyword, two registers (the comma is white
    space), a negative integer, the newline and the end of the input.

    >>> import io
    >>> from spimulator_py import scanner
    >>> initialize(io.BytesIO(b"addi $t0, $sp, -8  # a comment\n"))
    >>> advance() == opcodes.TOKEN["ADDI_OPCODE"]
    True
    >>> advance() == TOKEN_REGISTER, scanner.scan_value
    (True, 8)
    >>> advance() == TOKEN_REGISTER, scanner.scan_value
    (True, 29)
    >>> advance() == TOKEN_INTEGER, scanner.scan_value
    (True, -8)
    >>> advance() == TOKEN_NEWLINE, advance() == TOKEN_EOF
    (True, True)
"""

from dataclasses import dataclass, field
from typing import BinaryIO

from . import console, machine, opcodes, options, symbol_table
from .opcodes import (
    TOKEN_EOF,
    TOKEN_FLOATING_POINT,
    TOKEN_FLOATING_POINT_REGISTER,
    TOKEN_IDENTIFIER,
    TOKEN_INTEGER,
    TOKEN_NEWLINE,
    TOKEN_REGISTER,
    TOKEN_STRING,
)

LINE_BUFFER_MAX: int = 4096

_DIGITS: frozenset[int] = frozenset(b"0123456789")
_HEX_DIGITS: frozenset[int] = frozenset(b"0123456789abcdefABCDEF")
_ALPHA: frozenset[int] = frozenset(
    b"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
)
_ALNUM: frozenset[int] = _ALPHA | _DIGITS
_PUNCTUATION: frozenset[int] = frozenset(b"*/:()+->=")

REGISTER_NAMES: dict[str, int] = {
    "a0": 4, "a1": 5, "a2": 6, "a3": 7, "at": 1, "fp": 30, "gp": 28,
    "k0": 26, "k1": 27, "kt0": 26, "kt1": 27, "ra": 31, "s0": 16,
    "s1": 17, "s2": 18, "s3": 19, "s4": 20, "s5": 21, "s6": 22, "s7": 23,
    "s8": 30, "sp": 29, "t0": 8, "t1": 9, "t2": 10, "t3": 11, "t4": 12,
    "t5": 13, "t6": 14, "t7": 15, "t8": 24, "t9": 25, "v0": 2, "v1": 3,
    "zero": 0,
}  # fmt: skip


@dataclass
class Token:
    """A scanned token: its type and its value (int, float or str).

    Attributes:
        type: the token number: a structural token, a keyword's token, or a
            punctuation character's code.
        value: an integer's value, a register's number, a float, or the text
            of an identifier or string; a keyword's or punctuation's own type.
        column_begin: the 1-based column of the token's first character.
        column_end: the 1-based column just past the token's last character.

    Example:
        >>> Token(TOKEN_INTEGER, 5)
        Token(type=258, value=5, column_begin=0, column_end=0)
    """

    type: int
    value: int | float | str = 0
    column_begin: int = 0
    """The 1-based column of the token's first character."""
    column_end: int = 0
    """The 1-based column just past the token's last character."""


def _c_atoi(text: str) -> int:
    """C's ``atoi``: optional sign, leading digits, else 0.

    Example:
        >>> _c_atoi("  -42abc"), _c_atoi("+7"), _c_atoi("x9"), _c_atoi("")
        (-42, 7, 0, 0)
    """
    digits: str = ""
    body: str = text.lstrip(" \t\n\v\f\r")
    sign: int = 1
    if body[:1] in ("-", "+"):
        sign = -1 if body[0] == "-" else 1
        body = body[1:]
    for char in body:
        if not char.isascii() or not char.isdigit():
            break
        digits += char
    return sign * int(digits) if digits else 0


def register_name_to_number(name: str) -> int:
    """The number of a register name without the ``$`` (-1 if it is none).

    ``"8"``/``"31"`` are numbers, ``"f4"`` an FP register, ``"t0"`` a name.
    An ``f`` number above 31 is not a register.

    Example:
        >>> register_name_to_number("t0"), register_name_to_number("f12")
        (8, 12)
        >>> register_name_to_number("f31"), register_name_to_number("f32")
        (31, -1)
        >>> register_name_to_number("f4294967294")
        -1
        >>> register_name_to_number("32"), register_name_to_number("x")
        (32, -1)
    """
    first: str = name[:1]
    second: str = name[1:2]
    if "0" <= first <= "9" and (
        second == "" or ("0" <= second <= "9" and len(name) == 2)
    ):
        return _c_atoi(name)
    elif first == "f" and "0" <= second <= "9":
        floating_point_register: int = _c_atoi(
            name[1:]
        )  # C: strtol, then $f0..$f31 only
        return floating_point_register if floating_point_register <= 31 else -1
    else:
        return REGISTER_NAMES.get(name, -1)


@dataclass
class _ScannerState:
    """Everything the scanner remembers about one input source.

    Attributes:
        source: the input, or None for no input.
        line_buffer: the line being scanned, cut at a NUL byte.
        line_position: the index in line_buffer of the next byte to scan.
        at_eof: the source has no more lines.
        line_no: the line number, saved here while another source is pushed.
        current_line: the text of the line the first token was found on.
        current_line_no: that line's number.
        current_line_saved: whether current_line holds the current line.
        force_identifier_next: scan the next name as an identifier.
        tokens: the three lookahead slots, None where not yet scanned.
        statement_column_begin: the 1-based column of the first token of the
            statement being parsed.
        last_token_column_end: the 1-based column just past the last token
            consumed.
        at_statement_start: whether the next token consumed starts a
            statement.

    Example:
        >>> state: _ScannerState = _ScannerState()
        >>> state.source is None, state.line_no, state.tokens, state.at_eof
        (True, 1, [None, None, None], False)
    """

    source: BinaryIO | None = None
    line_buffer: bytes = b""
    line_position: int = 0
    at_eof: bool = False
    line_no: int = 1
    current_line: bytes = b""  # the line of the first token, for messages
    current_line_no: int = 0
    current_line_saved: bool = False
    force_identifier_next: bool = False
    tokens: list[Token | None] = field(default_factory=lambda: [None, None, None])
    statement_column_begin: int = 0
    """The 1-based column of the first token of the statement being parsed."""
    last_token_column_end: int = 0
    """The 1-based column just past the last token consumed."""
    at_statement_start: bool = True
    """Whether the next token consumed starts a statement: at a line's start,
    and after a label definition (:func:`start_statement`)."""


_state: _ScannerState = _ScannerState()
_stack: list[_ScannerState] = []

line_no: int = 1
"""The line number of the input (the parser and messages read it)."""

statement_line_no: int = 1
"""The line the statement being parsed starts on (C ``statement_line_no``).

:func:`start_line` sets it before the statement's first token is consumed; AST
nodes take their line from it, because :data:`line_no` has already moved on once
the scanner has read the newline that ends the statement's last operand."""

scan_value: int | float | str = 0
"""The value of the last token :func:`advance` returned that has one."""


def initialize(source: BinaryIO | None) -> None:
    r"""Start scanning source from its first line (C ``scanner_init``).

    Args:
        source: the input, read a line at a time; None scans as an empty
            input.

    Example:
        >>> import io
        >>> from spimulator_py import scanner
        >>> initialize(io.BytesIO(b"5\n"))
        >>> scanner.line_no, peek() == TOKEN_INTEGER
        (1, True)
        >>> initialize(None)
        >>> peek() == TOKEN_EOF
        True
    """
    global _state, line_no
    _state = _ScannerState(source=source)
    line_no = 1


def start_line() -> None:
    r"""Start a statement: record its line, and snapshot the line's text anew.

    Example:
        >>> import io
        >>> from spimulator_py import scanner
        >>> initialize(io.BytesIO(b"\n\nnop\n"))
        >>> advance() == TOKEN_NEWLINE, advance() == TOKEN_NEWLINE
        (True, True)
        >>> start_line()
        >>> scanner.statement_line_no
        3
    """
    global statement_line_no
    _state.current_line_saved = False
    statement_line_no = line_no
    _state.at_statement_start = True


def start_statement() -> None:
    r"""Mark the next token as a statement's first, after a label definition.

    Example:
        The statement after the label ``main:`` starts at column 8:

        >>> import io
        >>> initialize(io.BytesIO(b"main:  jr $ra\n"))
        >>> start_line()
        >>> advance() == TOKEN_IDENTIFIER, advance() == ord(":")
        (True, True)
        >>> statement_column_begin()
        1
        >>> start_statement()
        >>> advance() == opcodes.TOKEN["JR_OPCODE"]
        True
        >>> statement_column_begin()
        8
    """
    _state.at_statement_start = True


def statement_column_begin() -> int:
    r"""The 1-based column of the first token of the statement being parsed.

    Example:
        >>> import io
        >>> initialize(io.BytesIO(b"    jr $ra\n"))
        >>> start_line()
        >>> advance() == opcodes.TOKEN["JR_OPCODE"], advance() == TOKEN_REGISTER
        (True, True)
        >>> statement_column_begin()
        5
    """
    return _state.statement_column_begin


def last_token_column_end() -> int:
    r"""The 1-based column just past the last token consumed.

    Example:
        >>> import io
        >>> initialize(io.BytesIO(b"    jr $ra\n"))
        >>> advance() == opcodes.TOKEN["JR_OPCODE"]
        True
        >>> last_token_column_end()
        7
        >>> advance() == TOKEN_REGISTER, last_token_column_end()
        (True, 11)
    """
    return _state.last_token_column_end


def force_identifier() -> None:
    r"""Scan the next name as an identifier even if it is a keyword.

    Example:
        >>> import io
        >>> from spimulator_py import scanner
        >>> initialize(io.BytesIO(b"add add\n"))
        >>> force_identifier()
        >>> advance() == TOKEN_IDENTIFIER, scanner.scan_value
        (True, 'add')
        >>> advance() == opcodes.TOKEN["ADD_OPCODE"]
        True
    """
    _state.force_identifier_next = True


def push_source(source: BinaryIO) -> None:
    r"""Save the scanner's state and start on source (REPL command lines).

    Raises:
        SystemExit: eight sources are already saved.

    Example:
        >>> import io
        >>> from spimulator_py import scanner
        >>> initialize(io.BytesIO(b"1 2\n"))
        >>> advance() == TOKEN_INTEGER, scanner.scan_value
        (True, 1)
        >>> push_source(io.BytesIO(b"7\n"))
        >>> advance() == TOKEN_INTEGER, scanner.scan_value
        (True, 7)
        >>> pop_source()
        >>> advance() == TOKEN_INTEGER, scanner.scan_value
        (True, 2)
    """
    global _state, line_no
    if len(_stack) >= 8:
        raise console.fatal_error(
            "scanner_push_source: nested scanner stack overflow\n"
        )
    _state.line_no = line_no
    _stack.append(_state)
    initialize(source)


def pop_source() -> None:
    r"""Return to the state saved by :func:`push_source` (none: do nothing).

    Example:
        The line number comes back with the saved state:

        >>> import io
        >>> from spimulator_py import scanner
        >>> initialize(io.BytesIO(b"\n\n"))
        >>> advance() == TOKEN_NEWLINE, scanner.line_no
        (True, 2)
        >>> push_source(io.BytesIO(b"x\n"))
        >>> scanner.line_no
        1
        >>> pop_source()
        >>> scanner.line_no
        2
        >>> pop_source()
        >>> scanner.line_no
        2
    """
    global _state, line_no
    if _stack:
        _state = _stack.pop()
        line_no = _state.line_no


# --- characters --------------------------------------------------------------


def _peek_char() -> int:
    """The current byte, or 0 at the end of the line buffer.

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = b"a"
        >>> chr(_peek_char()), _next_char() == ord("a"), _peek_char()
        ('a', True, 0)
    """
    position: int = _state.line_position
    return _state.line_buffer[position] if position < len(_state.line_buffer) else 0


def _peek_char2() -> int:
    """The byte after the current one, or 0.

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = b"0x"
        >>> chr(_peek_char2()), _next_char() == ord("0"), _peek_char2()
        ('x', True, 0)
    """
    position: int = _state.line_position + 1
    return _state.line_buffer[position] if position < len(_state.line_buffer) else 0


def _next_char() -> int:
    """Consume and return the current byte (0 at the end of the buffer).

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = b"ab"
        >>> chr(_next_char()), chr(_next_char()), _next_char(), _next_char()
        ('a', 'b', 0, 0)
        >>> scanner._state.line_position
        2
    """
    char: int = _peek_char()
    if _state.line_position < len(_state.line_buffer):
        _state.line_position += 1
    return char


def _fill_line_buffer() -> None:
    r"""Read the next line, as ``fgets`` into a 4096-byte buffer would.

    A longer line is read in pieces of 4095 bytes.  At the end of the input
    the buffer is emptied and ``at_eof`` is set.

    Example:
        >>> import io
        >>> from spimulator_py import scanner
        >>> initialize(io.BytesIO(b"one\ntwo\0lost\n"))
        >>> _fill_line_buffer()
        >>> scanner._state.line_buffer
        b'one\n'
        >>> _fill_line_buffer()
        >>> scanner._state.line_buffer
        b'two'
        >>> _fill_line_buffer()
        >>> scanner._state.line_buffer, scanner._state.at_eof
        (b'', True)
    """
    if _state.at_eof:
        return
    line: bytes = _state.source.readline(LINE_BUFFER_MAX - 1) if _state.source else b""
    if not line:
        _state.at_eof = True
        _state.line_buffer = b""
        _state.line_position = 0
        return
    # strlen() stops at a NUL byte; whatever followed it on the line is lost.
    _state.line_buffer = line.split(b"\0", 1)[0]
    _state.line_position = 0


def _maybe_snapshot_line() -> None:
    r"""Remember the current line the first time a token is found on it.

    Example:
        >>> import io
        >>> initialize(io.BytesIO(b"  nop  # comment\n"))
        >>> _fill_line_buffer()
        >>> _maybe_snapshot_line()
        >>> source_line()
        '1:   nop  # comment'
    """
    if not _state.current_line_saved:
        _state.current_line = _state.line_buffer.removesuffix(b"\n")
        _state.current_line_no = line_no
        _state.current_line_saved = True


# --- token scanners ------------------------------------------------------------


def _floating_point_literal_end() -> int:
    """Where a float literal ``D+.D+[eE[+-]D*]`` starting here ends (or here).

    Returns:
        int: the index in the line buffer just past the literal, or the
        current position when the text here is not a float literal.

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = b"3.25e-2, 4"
        >>> _floating_point_literal_end()
        7
        >>> scanner._state.line_buffer = b"325"
        >>> _floating_point_literal_end()
        0
        >>> scanner._state.line_buffer = b"3."
        >>> _floating_point_literal_end()
        0
    """
    buffer: bytes = _state.line_buffer
    start: int = _state.line_position
    position: int = start
    end: int = len(buffer)
    if position >= end or buffer[position] not in _DIGITS:
        return start
    while position < end and buffer[position] in _DIGITS:
        position += 1
    if position >= end or buffer[position] != ord("."):  # `,` separates operands
        return start
    position += 1
    if position >= end or buffer[position] not in _DIGITS:
        return start
    while position < end and buffer[position] in _DIGITS:
        position += 1
    if position < end and buffer[position] in b"eE":
        position += 1
        if position < end and buffer[position] in b"+-":
            position += 1
        while position < end and buffer[position] in _DIGITS:
            position += 1
    return position


def _scan_floating_point(sign: int, end: int) -> Token:
    """A float literal ending at end, through C's ``atof`` (63 bytes max).

    Args:
        sign: 1, or -1 when a ``-`` came before the literal.
        end: the index just past the literal, from
            :func:`_floating_point_literal_end`.

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = b"3.25e2 "
        >>> token: Token = _scan_floating_point(-1, 6)
        >>> token.type == TOKEN_FLOATING_POINT, token.value
        (True, -325.0)
        >>> scanner._state.line_position
        6
    """
    text: bytes = _state.line_buffer[_state.line_position : end][:63]
    _state.line_position = end
    return Token(TOKEN_FLOATING_POINT, sign * machine.c_atof(text))


def _scan_integer(sign: int) -> Token:
    """A decimal or ``0x`` hex integer, wrapped to 32 bits.

    Args:
        sign: 1, or -1 when a ``-`` came before the digits.

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = b"0x7fffffff 4294967295 5"
        >>> _scan_integer(1).value
        2147483647
        >>> _next_char() == ord(" "), _scan_integer(1).value
        (True, -1)
        >>> _next_char() == ord(" "), _scan_integer(-1).value
        (True, -5)
    """
    value: int = 0
    if _peek_char() == ord("0") and _peek_char2() in b"xX":
        _next_char()
        _next_char()
        while _peek_char() in _HEX_DIGITS:
            value = ((value << 4) | int(chr(_next_char()), 16)) & 0xFFFFFFFF
    else:
        while _peek_char() in _DIGITS:
            value = (value * 10 + _next_char() - ord("0")) & 0xFFFFFFFF
    return Token(TOKEN_INTEGER, machine.s32(sign * value))


def _hex_value(char: int) -> int:
    """The value of a hex digit byte.

    Example:
        >>> _hex_value(ord("f")), _hex_value(ord("A")), _hex_value(ord("7"))
        (15, 10, 7)
    """
    return int(chr(char), 16)


def _scan_escape_char(text: bytes, position: int) -> tuple[int, int]:
    r"""Decode the char-literal escape after a backslash at text[position].

    The escapes are ``\a \b \f \n \r \t \\ \" \'`` and ``\xHH``.  A bad one
    is reported on stderr and gives 0.

    Args:
        text: the line.
        position: the index of the byte after the backslash.

    Returns:
        tuple[int, int]: the character's value and the position after it.

    Example:
        >>> _scan_escape_char(b"'\\n'", 2)
        (10, 3)
        >>> _scan_escape_char(b"'\\x41'", 2)
        (65, 5)
    """
    first: int = text[position] if position < len(text) else 0
    position += 1
    simple: dict[int, int] = {
        ord("a"): 7, ord("b"): 8, ord("f"): 12, ord("n"): 10, ord("r"): 13,
        ord("t"): 9, ord("\\"): 92, ord('"'): 34, ord("'"): 39,
    }  # fmt: skip
    if first in simple:
        return simple[first], position
    elif first in b"xX":
        high: int = text[position] if position < len(text) else 0
        low: int = text[position + 1] if position + 1 < len(text) else 0
        value: int = 0
        if high in _HEX_DIGITS:
            value = _hex_value(high) << 4
        else:
            console.error("Bad character in \\X construct in char literal\n")
        if low in _HEX_DIGITS:
            value |= _hex_value(low)
        else:
            console.error("Bad character in \\X construct in char literal\n")
        return value, position + 2
    else:
        console.error(f"Bad escape character \\{chr(first)} in char literal\n")
        return 0, position


def _decode_string(source: bytes) -> bytes:
    r"""The bytes a string literal's body stands for.

    Only ``\n \t \" \\``, three-digit octal ``\NNN`` (first digit 0-3) and
    ``\XHH`` are escapes; any other backslash is kept as written.  Two
    backslashes are one, and the letter after them is not part of the escape.

    Example:
        >>> _decode_string(rb"Hi\n")
        b'Hi\n'
        >>> _decode_string(rb"\101\X42")
        b'AB'
        >>> _decode_string(rb"\q\x41") == rb"\q\x41"
        True
        >>> _decode_string(rb"a\\nb") == rb"a\nb"
        True
    """
    out: bytearray = bytearray()
    i: int = 0
    end: int = len(source)
    while i < end:
        if source[i] != ord("\\") or i + 1 >= end:
            out.append(source[i])
            i += 1
            continue
        escape: int = source[i + 1]
        match chr(escape):
            case "n":
                out.append(10)
                i += 2
            case "t":
                out.append(9)
                i += 2
            case '"':
                out.append(34)
                i += 2
            case "\\":
                # two backslashes are one; what follows is not part of the escape
                out.append(92)
                i += 2
            case "0" | "1" | "2" | "3":
                if i + 3 >= end:
                    out.append(source[i])
                    i += 1
                    continue
                value: int = (escape - ord("0")) << 6
                for digit, shift in ((source[i + 2], 3), (source[i + 3], 0)):
                    if ord("0") <= digit <= ord("7"):
                        value += (digit - ord("0")) << shift
                    else:
                        console.error("Bad character in \\ooo construct in string\n")
                out.append(value & 0xFF)
                i += 4
            case "X":
                if i + 3 >= end:
                    out.append(source[i])
                    i += 1
                    continue
                value = 0
                if source[i + 2] in _HEX_DIGITS:
                    value = _hex_value(source[i + 2])
                else:
                    console.error("Bad character in \\X construct in string\n")
                value <<= 4
                if source[i + 3] in _HEX_DIGITS:
                    value |= _hex_value(source[i + 3])
                else:
                    console.error("Bad character in \\X construct in string\n")
                out.append(value & 0xFF)
                i += 4
            case _:
                out.append(source[i])  # keep the backslash; the next byte follows
                i += 1
    return bytes(out)


def _keyword_or_label(name: str, force_identifier: bool, allow_keyword: bool) -> Token:
    """A name: a keyword token, a constant's value, or an identifier.

    A pseudo-instruction's mnemonic is a keyword only while
    pseudo-instructions are accepted.

    Args:
        name: the name scanned.
        force_identifier: the parser asked for an identifier.
        allow_keyword: the name may be a keyword (not after a ``$``).

    Example:
        >>> _keyword_or_label("add", False, True).type == opcodes.TOKEN["ADD_OPCODE"]
        True
        >>> _keyword_or_label("add", True, True).type == TOKEN_IDENTIFIER
        True
        >>> size: symbol_table.Label = symbol_table.lookup_label("EXAMPLE_SIZE")
        >>> size.constant_flag, size.address = True, 12
        >>> constant: Token = _keyword_or_label("EXAMPLE_SIZE", False, True)
        >>> constant.type == TOKEN_INTEGER, constant.value
        (True, 12)
        >>> symbol_table.initialize_symbol_table()
    """
    if allow_keyword and not force_identifier:
        token: int | None = opcodes.keyword_token(name)
        allow_pseudo: bool = (
            not options.bare_machine and options.accept_pseudo_instructions
        )
        if token is not None and (
            allow_pseudo or opcodes.ROW_BY_TOKEN[token].kind != opcodes.PSEUDO_OP
        ):
            return Token(token, token)
    label: symbol_table.Label | None = symbol_table.label_is_defined(name)
    if label is not None and label.constant_flag:
        return Token(TOKEN_INTEGER, machine.s32(label.address))
    return Token(TOKEN_IDENTIFIER, name)


def _scan_identifier(force_identifier: bool) -> Token:
    """An identifier or keyword (``[_.A-Za-z][_.A-Za-z0-9]*``, cut to 255).

    Args:
        force_identifier: scan a keyword as an identifier.

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = b"loop.1: .word"
        >>> token: Token = _scan_identifier(False)
        >>> token.type == TOKEN_IDENTIFIER, token.value
        (True, 'loop.1')
    """
    start: int = _state.line_position
    while (
        _peek_char() == ord("_") or _peek_char() == ord(".") or _peek_char() in _ALNUM
    ):
        _next_char()
    name: str = console.from_bytes(
        _state.line_buffer[start : _state.line_position][:255]
    )
    return _keyword_or_label(name, force_identifier, allow_keyword=True)


def _scan_register() -> Token:
    """A ``$`` register: a GPR, an FP register, or else a name.

    ``$fp`` is general register 30, not an FP register.  A ``$`` name that
    is no register is an identifier, or a constant's value.

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = b"$t0 $f12"
        >>> token: Token = _scan_register()
        >>> token.type == TOKEN_REGISTER, token.value
        (True, 8)
        >>> _next_char() == ord(" ")
        True
        >>> token = _scan_register()
        >>> token.type == TOKEN_FLOATING_POINT_REGISTER, token.value
        (True, 12)
        >>> scanner._state = _ScannerState(line_buffer=b"$fp")
        >>> token = _scan_register()
        >>> token.type == TOKEN_REGISTER, token.value
        (True, 30)
    """
    _next_char()  # the $
    start: int = _state.line_position
    while _peek_char() in b"_.$" or _peek_char() in _ALNUM:
        _next_char()
    name: str = console.from_bytes(
        _state.line_buffer[start : _state.line_position][:63]
    )
    number: int = register_name_to_number(name)
    if number != -1 and name[:1] == "f" and name[1:2] != "p":
        return Token(TOKEN_FLOATING_POINT_REGISTER, number)
    elif 0 <= number < 32:
        return Token(TOKEN_REGISTER, number)
    else:
        return _keyword_or_label(name, force_identifier=True, allow_keyword=False)


def _scan_string() -> Token:
    r"""A ``"..."`` string literal (a missing closing quote ends at the line).

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = rb'"say \"hi\"\n" 5'
        >>> token: Token = _scan_string()
        >>> token.type == TOKEN_STRING, token.value
        (True, 'say "hi"\n')
        >>> scanner._state.line_position
        14
    """
    _next_char()  # the opening "
    start: int = _state.line_position
    while _peek_char() != 0 and _peek_char() != ord('"'):
        if _peek_char() == ord("\\") and _peek_char2() != 0:
            _next_char()
        _next_char()
    body: bytes = _state.line_buffer[start : _state.line_position]
    if _peek_char() == ord('"'):
        _next_char()
    return Token(TOKEN_STRING, console.from_bytes(_decode_string(body)))


def _scan_char() -> Token:
    r"""A ``'c'`` character literal, as an integer token.

    Example:
        >>> from spimulator_py import scanner
        >>> initialize(None)
        >>> scanner._state.line_buffer = rb"'A''\n'"
        >>> _scan_char().value, _scan_char().value
        (65, 10)
    """
    _next_char()  # the opening '
    value: int
    if _peek_char() == ord("\\"):
        _next_char()
        value, _state.line_position = _scan_escape_char(
            _state.line_buffer,
            _state.line_position,
        )
    else:
        value = _next_char()
    if _peek_char() == ord("'"):
        _next_char()
    return Token(TOKEN_INTEGER, value)


def _scan_one_token() -> Token:
    r"""Skip white space and comments, then scan one token, with its columns.

    Example:
        >>> import io
        >>> initialize(io.BytesIO(b"  li $v0, 10\n"))
        >>> token: Token = _scan_one_token()
        >>> token.column_begin, token.column_end
        (3, 5)
        >>> token = _scan_one_token()
        >>> token.value, token.column_begin, token.column_end
        (2, 6, 9)
    """
    token: Token = _scan_token_text()
    token.column_begin = _token_start_position + 1
    token.column_end = _state.line_position + 1
    return token


_token_start_position: int = 0
"""Where the token being scanned starts in the line, past white space."""


def _scan_token_text() -> Token:
    r"""Skip white space and comments, then scan one token.

    Reads further lines as needed.  A newline and a ``;`` are both
    TOKEN_NEWLINE; a character that starts no token is reported on stderr
    and also scans as TOKEN_NEWLINE.

    Example:
        A comment up to its newline, a ``;``, a name, and the end:

        >>> import io
        >>> from spimulator_py import scanner
        >>> initialize(io.BytesIO(b"# comment\n ; x"))
        >>> [_scan_token_text().type for _ in range(4)] == [
        ...     TOKEN_NEWLINE,
        ...     TOKEN_NEWLINE,
        ...     TOKEN_IDENTIFIER,
        ...     TOKEN_EOF,
        ... ]
        True
        >>> scanner.line_no
        2
    """
    global line_no, _token_start_position
    _token_start_position = _state.line_position
    force_identifier: bool = _state.force_identifier_next
    _state.force_identifier_next = False
    while True:
        while _state.line_position < len(_state.line_buffer):
            char: int = _peek_char()
            if char in b" \t\r,":
                _next_char()
            elif char == ord("#"):
                while _peek_char() != 0 and _peek_char() != ord("\n"):
                    _next_char()
            else:
                break
        else:
            if _state.at_eof:
                return Token(TOKEN_EOF)
            _fill_line_buffer()
            if _state.at_eof and not _state.line_buffer:
                return Token(TOKEN_EOF)
            _state.current_line_saved = False
            continue
        break
    _token_start_position = _state.line_position
    char = _peek_char()
    if char == ord("\n"):
        _next_char()
        line_no += 1
        return Token(TOKEN_NEWLINE)
    elif char == ord(";"):
        _next_char()
        return Token(TOKEN_NEWLINE)
    else:
        _maybe_snapshot_line()
        if char == ord("-") and _peek_char2() in _DIGITS:
            _next_char()
            end: int = _floating_point_literal_end()
            return (
                _scan_floating_point(-1, end)
                if end > _state.line_position
                else _scan_integer(-1)
            )
        elif char in _DIGITS:
            end = _floating_point_literal_end()
            return (
                _scan_floating_point(1, end)
                if end > _state.line_position
                else _scan_integer(1)
            )
        elif char == ord("_") or char == ord(".") or char in _ALPHA:
            return _scan_identifier(force_identifier)
        elif char == ord("$"):
            return _scan_register()
        elif char == ord('"'):
            return _scan_string()
        elif char == ord("'"):
            return _scan_char()
        elif char == ord("?"):
            _next_char()
            return Token(TOKEN_IDENTIFIER, "?")
        elif char in _PUNCTUATION:
            _next_char()
            return Token(char, char)
        else:
            _next_char()
            console.error(
                f"Unknown character in source: '{chr(char)}' (0x{char:02x})\n"
            )
            return Token(TOKEN_NEWLINE)  # recover as if the line ended


# --- the lookahead buffer ------------------------------------------------------


def _ensure_filled(count: int) -> None:
    r"""Scan until the first count lookahead slots hold tokens.

    Example:
        >>> import io
        >>> from spimulator_py import scanner
        >>> initialize(io.BytesIO(b"1 2 3 4\n"))
        >>> _ensure_filled(2)
        >>> [token.value if token else None for token in scanner._state.tokens]
        [1, 2, None]
    """
    tokens: list[Token | None] = _state.tokens
    for i in range(count):
        if tokens[i] is None:
            tokens[i] = _scan_one_token()


def peek() -> int:
    r"""The type of the next token, without consuming it.

    Example:
        >>> import io
        >>> initialize(io.BytesIO(b"x: 5\n"))
        >>> peek() == TOKEN_IDENTIFIER, peek() == TOKEN_IDENTIFIER
        (True, True)
    """
    if _state.tokens[0] is None:
        _ensure_filled(1)
    token: Token | None = _state.tokens[0]
    if token is None:
        raise AssertionError("peek: token is None")
    return token.type


def peek2() -> int:
    r"""The type of the token after the next one.

    Example:
        >>> import io
        >>> initialize(io.BytesIO(b"x: 5\n"))
        >>> peek2() == ord(":"), peek() == TOKEN_IDENTIFIER
        (True, True)
    """
    _ensure_filled(2)
    token: Token | None = _state.tokens[1]
    if token is None:
        raise AssertionError("peek2: token is None")
    return token.type


_VALUED: frozenset[int] = frozenset(
    (
        TOKEN_INTEGER,
        TOKEN_IDENTIFIER,
        TOKEN_REGISTER,
        TOKEN_FLOATING_POINT_REGISTER,
        TOKEN_STRING,
        TOKEN_FLOATING_POINT,
    )
)


def advance() -> int:
    r"""Consume the next token and return its type; its value is in scan_value.

    Only an integer, identifier, register, string or float sets
    :data:`scan_value`; after a keyword or punctuation it keeps the value of
    the token before.

    Example:
        >>> import io
        >>> from spimulator_py import scanner
        >>> initialize(io.BytesIO(b'.asciiz "hi"\n'))
        >>> advance() == opcodes.TOKEN["ASCIIZ_DIRECTIVE"]
        True
        >>> advance() == TOKEN_STRING, scanner.scan_value
        (True, 'hi')
        >>> advance() == TOKEN_NEWLINE, scanner.scan_value
        (True, 'hi')
    """
    global scan_value
    _ensure_filled(1)
    token: Token | None = _state.tokens[0]
    if token is None:
        raise AssertionError("advance: token is None")
    if token.type in _VALUED:
        scan_value = token.value
    match token.type:
        case t if t in (TOKEN_NEWLINE, TOKEN_EOF):
            _state.at_statement_start = True
        case _:
            if _state.at_statement_start:
                _state.statement_column_begin = token.column_begin
                _state.at_statement_start = False
            _state.last_token_column_end = token.column_end
    _state.tokens = [_state.tokens[1], _state.tokens[2], None]
    return token.type


# --- the current line, for messages and listings --------------------------------


def erroneous_line() -> str:
    r"""The current source line, indented, for a parse-error message.

    Example:
        >>> import io
        >>> initialize(io.BytesIO(b"add $t0\n"))
        >>> peek() == opcodes.TOKEN["ADD_OPCODE"]
        True
        >>> erroneous_line()
        '\t  add $t0\n'
    """
    return f"\t  {console.from_bytes(_state.current_line)}\n"


def source_line() -> str | None:
    r"""The current source line as ``"NNN: text"``, or None if there is none.

    Example:
        >>> import io
        >>> initialize(io.BytesIO(b"\n  jr $ra\n"))
        >>> source_line() is None
        True
        >>> advance() == TOKEN_NEWLINE, advance() == opcodes.TOKEN["JR_OPCODE"]
        (True, True)
        >>> source_line()
        '2:   jr $ra'
    """
    if not _state.current_line_saved:
        return None
    return f"{_state.current_line_no}: {console.from_bytes(_state.current_line)}"
