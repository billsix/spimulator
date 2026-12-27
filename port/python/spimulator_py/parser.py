r"""The recursive-descent parser and the AST emitter (the C engine's parser.c).

Assembling a file happens in two passes over the same tokens' results:

1. **Parse.**  Each line (an optional label, then a directive or an
   instruction) becomes AST nodes (ast_nodes.py).  A pseudo-instruction is
   expanded here, into a PSEUDO node holding the real instructions.
2. **Emit.**  :func:`emit_ast` walks the tree in order and stores every
   instruction and datum in memory, defining labels as it reaches them.

A few things happen during the parse, not the emit, because the C engine
does them then and a program can tell: labels are created (in the symbol
table) as they are mentioned, constants (``X = 5``) are substituted while
scanning, and an expression keeps only the first undefined symbol it sees.

The tree being built belongs to the module (``_current_file``), as do the
flags that say which segment the parse is in; other modules read the flags
as ``parser.data_directive``.

Example:
    Parse two lines and print the tree, without emitting anything:

    >>> import io
    >>> from spimulator_py import parser
    >>> source: bytes = b"main:   li $v0, 10\n        syscall\n"
    >>> parser_initialize(io.BytesIO(source), "example.s")
    >>> while scanner.peek() != TOKEN_EOF:
    ...     scanner.start_line()
    ...     _parse_line()
    >>> for node in parser._current_file.children:
    ...     print(ast_nodes.format_tree(node), end="")
    [line 1, col 1-6] LABEL_DEF name=main (placement)
    [line 1, col 9-19] PSEUDO mnemonic=li
      [line 1, col 9-19] INST_I op=ori rt=2 rs=0 imm=10
    [line 2, col 9-16] INST_R op=syscall rd=0 rs=0 rt=0
"""

from collections.abc import Callable
from typing import BinaryIO, assert_never

from . import (
    ast_nodes,
    console,
    data,
    machine,
    opcodes,
    pseudo_op,
    scanner,
    symbol_table,
)
from . import (
    instruction as instruction_module,
)
from .ast_nodes import Kind, Node
from .inst import AddressExpression, ImmediateExpression
from .opcode_table import OpType, Tok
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

data_directive: bool = False
"""The current segment is a data segment."""
text_directive: bool = True
"""The current segment is a text segment."""

input_file_name: str | None = None
"""The name of the file being assembled, for messages."""

_null_term: bool = False
_auto_align: bool = True  # mirrors data.py's flag, as the C parser does

_current_file: Node | None = None
_current_pseudo: Node | None = None
_expression_unresolved_label: symbol_table.Label | None = None

# The command-line views of the tree (-print-ast, -show-expansion, ...).
print_ast: bool = False
show_expansion: bool = False
print_ast_json: bool = False
print_ast_only: bool = False
"""Skip the emit pass: the tree is only printed."""

# Labels defined on the current line; alignment moves them with the PC.
_this_line_labels: list[symbol_table.Label] = []

# The value list of the .word/.half/.byte (or .float/.double) being parsed.
_data_kind: Kind = Kind.DATA_WORD
_data_expressions: list[ImmediateExpression] = []
_data_doubles: list[float] = []
_data_directive_line: int = 0


def _append(node: Node) -> None:
    """Add node to the current pseudo-op's expansion, or else to the file.

    Every operand has been consumed by then, so the last token's end is the
    statement's end.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> node: Node = Node(Kind.DIRECTIVE_ALIGN, number=2)
        >>> _append(node)
        >>> parser._current_file.children == [node]
        True
    """
    node.column_end = scanner.last_token_column_end()
    if _current_pseudo is not None:
        _current_pseudo.children.append(node)
    elif _current_file is not None:
        _current_file.children.append(node)
    else:
        pass  # no tree is being built (parser_initialize has not run): the node is dropped


# --- the emit_* helpers the pseudo-op expansions call ---------------------------


def emit_r(
    opcode: int,
    destination_register: int,
    source_register: int,
    target_register: int,
) -> None:
    """Append an R-type instruction node.

    Args:
        opcode: the opcode token.
        destination_register: rd.
        source_register: rs.
        target_register: rt.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> emit_r(Tok.ADDU_OPCODE, 8, 9, 10)
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['INST_R op=addu rd=8 rs=9 rt=10']
    """
    _append(
        ast_nodes.make(
            Kind.INSTRUCTION_R,
            opcode=opcode,
            destination_register=destination_register,
            source_register=source_register,
            target_register=target_register,
        )
    )


def emit_r_shift(
    opcode: int,
    destination_register: int,
    target_register: int,
    shift_amount: int,
) -> None:
    """Append a shift node.

    Args:
        opcode: the opcode token.
        destination_register: rd.
        target_register: rt, the register shifted.
        shift_amount: shamt.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> emit_r_shift(Tok.SLL_OPCODE, 8, 9, 4)
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['INST_R_SHIFT op=sll rd=8 rt=9 shamt=4']
    """
    _append(
        ast_nodes.make(
            Kind.INSTRUCTION_R_SHIFT,
            opcode=opcode,
            destination_register=destination_register,
            target_register=target_register,
            shift_amount=shift_amount,
        )
    )


def emit_i(
    opcode: int,
    target_register: int,
    source_register: int,
    immediate: ImmediateExpression,
) -> None:
    """Append an I-type node (it keeps its own copy of immediate).

    Args:
        opcode: the opcode token.
        target_register: rt.
        source_register: rs.
        immediate: the immediate, or a branch's target.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> five: ImmediateExpression = ImmediateExpression(5)
        >>> emit_i(Tok.ADDI_OPCODE, 8, 9, five)
        >>> node: Node = parser._current_file.children[0]
        >>> ast_nodes._describe(node), node.immediate is five
        ('INST_I op=addi rt=8 rs=9 imm=5', False)
    """
    _append(
        ast_nodes.make(
            Kind.INSTRUCTION_I,
            opcode=opcode,
            target_register=target_register,
            source_register=source_register,
            immediate=immediate.copy(),
        )
    )


def emit_j(opcode: int, target: ImmediateExpression) -> None:
    """Append a J-type node.

    Args:
        opcode: ``j`` or ``jal``.
        target: the target; the node keeps its own copy.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> emit_j(Tok.JAL_OPCODE, ImmediateExpression(0x00400020))
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['INST_J op=jal target=4194336']
    """
    _append(ast_nodes.make(Kind.INSTRUCTION_J, opcode=opcode, immediate=target.copy()))


def emit_floating_point_r(
    opcode: int,
    floating_point_destination: int,
    floating_point_source: int,
    floating_point_target: int,
) -> None:
    """Append a coprocessor R-type node.

    Args:
        opcode: the opcode token.
        floating_point_destination: fd.
        floating_point_source: fs.
        floating_point_target: ft.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> emit_floating_point_r(Tok.ADD_D_OPCODE, 0, 2, 4)
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['INST_FP_R op=add.d fd=0 fs=2 ft=4']
    """
    _append(
        ast_nodes.make(
            Kind.INSTRUCTION_FLOATING_POINT_R,
            opcode=opcode,
            floating_point_destination=floating_point_destination,
            floating_point_source=floating_point_source,
            floating_point_target=floating_point_target,
        )
    )


def emit_floating_point_compare(
    opcode: int,
    floating_point_source: int,
    floating_point_target: int,
    condition_code: int,
) -> None:
    """Append an FP compare node.

    Args:
        opcode: the opcode token.
        floating_point_source: fs.
        floating_point_target: ft.
        condition_code: the FP condition code the compare sets, 0..7.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> emit_floating_point_compare(Tok.C_LT_D_OPCODE, 2, 4, 1)
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['INST_FP_COMPARE op=c.lt.d fs=2 ft=4 cc=1']
    """
    _append(
        ast_nodes.make(
            Kind.INSTRUCTION_FLOATING_POINT_COMPARE,
            opcode=opcode,
            floating_point_source=floating_point_source,
            floating_point_target=floating_point_target,
            condition_code=condition_code,
        )
    )


# --- data lists -------------------------------------------------------------------


def _data_integer_begin(kind: Kind) -> None:
    """Start a .byte/.half/.word value list.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> _data_integer_begin(Kind.DATA_HALF)
        >>> _data_integer_push(1)
        >>> _data_integer_push(2)
        >>> _data_integer_finalize()
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DATA_HALF count=2 values=[1, 2]']
    """
    global _data_kind, _data_directive_line
    _data_kind = kind
    _data_expressions.clear()
    _data_directive_line = scanner.line_no


def _data_integer_push(value: int) -> None:
    """Add one value, with the first undefined symbol it used, if any.

    The symbol is the one :func:`_parse_expression` left in
    ``_expression_unresolved_label``, which is then cleared.

    Example:
        >>> _data_integer_begin(Kind.DATA_WORD)
        >>> _data_integer_push(7)
        >>> _data_expressions[0].offset, _data_expressions[0].symbol
        (7, None)
        >>> _data_expressions.clear()
    """
    global _expression_unresolved_label
    name: str | None = (
        _expression_unresolved_label.name
        if _expression_unresolved_label is not None
        else None
    )
    _data_expressions.append(
        instruction_module.make_immediate_expression(value, name, False)
    )
    _expression_unresolved_label = None


def _data_integer_finalize() -> None:
    """Turn the collected values into one node.

    An empty list makes no node.  The node's line is the directive's.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> _data_integer_begin(Kind.DATA_BYTE)
        >>> _data_integer_finalize()
        >>> parser._current_file.children
        []
        >>> _data_integer_push(65)
        >>> _data_integer_finalize()
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DATA_BYTE count=1 values=[65]']
    """
    if not _data_expressions:
        return
    node: Node = ast_nodes.make(_data_kind, expressions=list(_data_expressions))
    node.source_line = _data_directive_line
    _append(node)
    _data_expressions.clear()


def _data_floating_point_begin(kind: Kind) -> None:
    """Start a .float/.double value list.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> _data_floating_point_begin(Kind.DATA_FLOAT)
        >>> _data_doubles.append(1.5)
        >>> _data_floating_point_finalize()
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DATA_FLOAT count=1 values=[1.5]']
    """
    global _data_kind, _data_directive_line
    _data_kind = kind
    _data_doubles.clear()
    _data_directive_line = scanner.line_no


def _data_floating_point_finalize() -> None:
    """Turn the collected floating-point values into one node.

    An empty list makes no node.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> _data_floating_point_begin(Kind.DATA_DOUBLE)
        >>> _data_doubles.extend([0.5, -2.0])
        >>> _data_floating_point_finalize()
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DATA_DOUBLE count=2 values=[0.5, -2]']
        >>> _data_doubles
        []
    """
    if not _data_doubles:
        return
    node: Node = ast_nodes.make(
        Kind.DATA_FLOAT if _data_kind == Kind.DATA_FLOAT else Kind.DATA_DOUBLE,
        doubles=list(_data_doubles),
    )
    node.source_line = _data_directive_line
    _append(node)
    _data_doubles.clear()


def _emit_directive_segment(kind: Kind, has_address: bool, address: int) -> None:
    """Record a segment directive; the parser's own segment flags change now.

    Args:
        kind: DIRECTIVE_TEXT, DIRECTIVE_KTEXT, DIRECTIVE_DATA or DIRECTIVE_KDATA.
        has_address: the directive named an address.
        address: that address.

    Example:
        >>> from spimulator_py import parser
        >>> parser_initialize(None, "example.s")
        >>> _emit_directive_segment(Kind.DIRECTIVE_DATA, True, 0x10000100)
        >>> parser.data_directive, parser.text_directive
        (True, False)
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DIR_DATA start=0x10000100']
        >>> parser_initialize(None, None)
    """
    global data_directive, text_directive, _auto_align
    if kind in (Kind.DIRECTIVE_TEXT, Kind.DIRECTIVE_KTEXT):
        data_directive = False
        text_directive = True
    else:
        data_directive = True
        text_directive = False
        _auto_align = True
    _append(ast_nodes.make(kind, has_start_address=has_address, start_address=address))


# --- labels on the current line ---------------------------------------------------


def _clear_labels() -> None:
    """Resolve the uses of the labels of the line just finished.

    Example:
        >>> label: symbol_table.Label = symbol_table.Label("here", 0x00400000)
        >>> _this_line_labels.append(label)
        >>> _clear_labels()
        >>> _this_line_labels
        []
    """
    while _this_line_labels:
        symbol_table.resolve_label_uses(_this_line_labels.pop(0))


def fix_current_label_address(new_address: int) -> None:
    """Move the current line's labels to new_address (alignment moved the PC).

    Example:
        >>> label: symbol_table.Label = symbol_table.Label("table", 0x10010001)
        >>> _this_line_labels.append(label)
        >>> fix_current_label_address(0x10010004)
        >>> hex(label.address)
        '0x10010004'
        >>> _this_line_labels.clear()
    """
    for label in _this_line_labels:
        label.address = new_address


# --- errors -------------------------------------------------------------------------


def _parse_error_at(message: str, line: int | None = None) -> None:
    """Report a syntax error on line (default: the current line).

    The message goes to stderr as ``spim: (parser) MESSAGE on line N of file
    NAME``, and the error is counted.

    Args:
        message: what is wrong.
        line: the line to report, or None for the scanner's current line.
    """
    pseudo_op.parse_error_occurred = True
    pseudo_op.parse_errors_seen += 1
    name: str = input_file_name if input_file_name is not None else "(stdin)"
    at: int = scanner.line_no if line is None else line
    console.error(f"spim: (parser) {message} on line {at} of file {name}\n")


def _sync_to_newline() -> None:
    r"""Skip tokens up to, not past, the end of the line.

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"extra tokens here\nnext\n"), "example.s")
        >>> _sync_to_newline()
        >>> scanner.peek() == TOKEN_NEWLINE
        True
    """
    while scanner.peek() not in (TOKEN_NEWLINE, TOKEN_EOF):
        scanner.advance()


def _expect(expected: int, what: str) -> bool:
    """Consume the token expected, or report what was expected.

    Args:
        expected: the token type.
        what: the error message when the next token is another.

    Returns:
        bool: True if the token was there (and is now consumed).

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b") 5"), "example.s")
        >>> _expect(ord(")"), "Expected ')'")
        True
        >>> scanner.peek() == TOKEN_INTEGER
        True
    """
    if scanner.peek() == expected:
        scanner.advance()
        return True
    _parse_error_at(what)
    return False


def _integer_value() -> int:
    """The scanner's last integer value.

    Raises:
        TypeError: the last valued token was not an integer or a register.

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"42 $sp"), "example.s")
        >>> scanner.advance() == TOKEN_INTEGER, _integer_value()
        (True, 42)
        >>> scanner.advance() == TOKEN_REGISTER, _integer_value()
        (True, 29)
    """
    value: int | float | str = scanner.scan_value
    if not isinstance(value, int):
        raise TypeError(f"_int_value: expected int, got {type(value).__name__}")
    return value


def _string_value() -> str:
    """The scanner's last identifier or string value.

    Raises:
        TypeError: the last valued token was not an identifier or a string.

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b'loop "text"'), "example.s")
        >>> scanner.advance() == TOKEN_IDENTIFIER, _string_value()
        (True, 'loop')
        >>> scanner.advance() == TOKEN_STRING, _string_value()
        (True, 'text')
    """
    value: int | float | str = scanner.scan_value
    if not isinstance(value, str):
        raise TypeError(f"_str_value: expected str, got {type(value).__name__}")
    return value


# --- operands -------------------------------------------------------------------


def _parse_register() -> int:
    """A ``$`` general register.

    Returns:
        int: the register's number; 0 after reporting "Expected register".

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"$t0 $31"), "example.s")
        >>> _parse_register(), _parse_register()
        (8, 31)
    """
    if scanner.peek() == TOKEN_REGISTER:
        scanner.advance()
        return _integer_value()
    _parse_error_at("Expected register")
    return 0


def _parse_floating_point_register() -> int:
    """A ``$f`` register.

    Returns:
        int: the register's number; 0 after reporting "Expected FP register".

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"$f12"), "example.s")
        >>> _parse_floating_point_register()
        12
    """
    if scanner.peek() == TOKEN_FLOATING_POINT_REGISTER:
        scanner.advance()
        return _integer_value()
    _parse_error_at("Expected FP register")
    return 0


def _parse_absolute_address() -> int:
    """``INT``, ``INT + INT``, or ``INT INT`` (a negative literal subtracts).

    Returns:
        int: the sum, as a signed 32-bit value.

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"7 ; 8 + 4 ; 8 -4"), "example.s")
        >>> _parse_absolute_address(), scanner.advance() == TOKEN_NEWLINE
        (7, True)
        >>> _parse_absolute_address(), scanner.advance() == TOKEN_NEWLINE
        (12, True)
        >>> _parse_absolute_address()
        4
    """
    if scanner.peek() != TOKEN_INTEGER:
        _parse_error_at("Expected integer")
        return 0
    scanner.advance()
    value: int = _integer_value()
    if scanner.peek() == ord("+"):
        scanner.advance()
        if scanner.peek() != TOKEN_INTEGER:
            _parse_error_at("Expected integer after '+'")
            return value
        scanner.advance()
        return machine.s32(value + _integer_value())
    elif scanner.peek() == TOKEN_INTEGER:
        scanner.advance()
        if _integer_value() >= 0:
            _parse_error_at("Syntax error")
        return machine.s32(value + _integer_value())
    else:
        return value


def _parse_factor() -> int:
    """``INT``, ``( EXPR )``, or a name (its address, or 0 if undefined yet).

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"(2 + 3) 0x10"), "example.s")
        >>> _parse_factor(), _parse_factor()
        (5, 16)
    """
    global _expression_unresolved_label
    token: int = scanner.peek()
    if token == TOKEN_INTEGER:
        scanner.advance()
        return _integer_value()
    elif token == ord("("):
        scanner.advance()
        value: int = _parse_sum_of_terms()
        _expect(ord(")"), "Expected ')'")
        return value
    elif token == TOKEN_IDENTIFIER:
        scanner.advance()
        label: symbol_table.Label = symbol_table.lookup_label(_string_value())
        if not label.is_defined():
            # A forward reference: emit_ast records the use at the right PC.
            if _expression_unresolved_label is None:
                _expression_unresolved_label = label
            else:
                # Only the one label is patched in when it is defined.
                _parse_error_at("Only one label may appear in an expression")
            return 0
        return machine.s32(label.address)
    else:
        _parse_error_at("Expected expression")
        return 0


def _parse_term() -> int:
    """``FACTOR (('*' | '/') FACTOR)*``; division by zero gives 0.

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"6 * 7 / 4 ; 5 / 0"), "example.s")
        >>> _parse_term(), scanner.advance() == TOKEN_NEWLINE, _parse_term()
        (10, True, 0)
    """
    label_before: bool = _expression_unresolved_label is not None
    value: int = _parse_factor()
    while scanner.peek() in (ord("*"), ord("/")):
        opcode: int = scanner.advance()
        line: int = scanner.line_no
        right: int = _parse_factor()
        if not label_before and _expression_unresolved_label is not None:
            _parse_error_at("A label may not be multiplied or divided", line)
        if opcode == ord("*"):
            value = machine.s32(value * right)
        else:
            value = 0 if right == 0 else machine.s32(machine.c_divide(value, right))
    return value


def _parse_sum_of_terms() -> int:
    """``TERM (('+' | '-') TERM)*``.

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"2 + 3 * 4 - 1"), "example.s")
        >>> _parse_sum_of_terms()
        13
    """
    value: int = _parse_term()
    while scanner.peek() in (ord("+"), ord("-")):
        opcode: int = scanner.advance()
        label_before: bool = _expression_unresolved_label is not None
        line: int = scanner.line_no
        right: int = _parse_term()
        if (
            opcode == ord("-")
            and not label_before
            and _expression_unresolved_label is not None
        ):
            _parse_error_at(
                "A label may only be added in an expression, not subtracted", line
            )
        value = machine.s32(value + right if opcode == ord("+") else value - right)
    return value


def _parse_expression() -> int:
    """An expression whose first name is never taken as a keyword.

    A name not defined yet counts as 0 and is left in
    ``_expression_unresolved_label`` for the caller.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> symbol_table.initialize_symbol_table()
        >>> parser_initialize(io.BytesIO(b"(1 + 2) * 3 ; later + 4"), "example.s")
        >>> _parse_expression(), parser._expression_unresolved_label
        (9, None)
        >>> scanner.advance() == TOKEN_NEWLINE, _parse_expression()
        (True, 4)
        >>> parser._expression_unresolved_label.name
        'later'
    """
    global _expression_unresolved_label
    scanner.force_identifier()
    _expression_unresolved_label = None
    return _parse_sum_of_terms()


def _parse_immediate_32() -> ImmediateExpression:
    """A 32-bit immediate: ``ABS``, ``(ABS) >> INT``, ``ID``, ``ID +/- ABS``.

    Example:
        >>> import io
        >>> symbol_table.initialize_symbol_table()
        >>> source: bytes = b"100 ; (0x12345678) >> 16 ; table + 8"
        >>> parser_initialize(io.BytesIO(source), "example.s")
        >>> _parse_immediate_32().offset, scanner.advance() == TOKEN_NEWLINE
        (100, True)
        >>> hex(_parse_immediate_32().offset), scanner.advance() == TOKEN_NEWLINE
        ('0x1234', True)
        >>> sum_expression: ImmediateExpression = _parse_immediate_32()
        >>> sum_expression.symbol.name, sum_expression.offset
        ('table', 8)
    """
    scanner.force_identifier()
    if scanner.peek() == TOKEN_IDENTIFIER:
        scanner.advance()
        name: str = _string_value()
        if scanner.peek() == ord("+"):
            scanner.advance()
            return instruction_module.make_immediate_expression(
                _parse_absolute_address(),
                name,
                False,
            )
        elif scanner.peek() == ord("-"):
            scanner.advance()
            return instruction_module.make_immediate_expression(
                -_parse_absolute_address(),
                name,
                False,
            )
        else:
            return instruction_module.make_immediate_expression(0, name, False)
    elif scanner.peek() == ord("("):
        scanner.advance()
        value: int = _parse_absolute_address()
        _expect(ord(")"), "Expected ')'")
        _expect(ord(">"), "Expected '>'")
        _expect(ord(">"), "Expected '>'")
        if scanner.peek() != TOKEN_INTEGER:
            _parse_error_at("Expected integer after '>>'")
            return instruction_module.make_immediate_expression(0, None, False)
        scanner.advance()
        shift: int = _integer_value()
        return instruction_module.make_immediate_expression(
            value >> (shift & 31),
            None,
            False,
        )
    else:
        return instruction_module.make_immediate_expression(
            _parse_absolute_address(),
            None,
            False,
        )


def _parse_immediate_16() -> ImmediateExpression:
    """A signed 16-bit immediate (a warning if it does not fit).

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"-32768"), "example.s")
        >>> _parse_immediate_16().offset
        -32768
    """
    # The instruction's line, before parsing the immediate scans the newline.
    line: int = scanner.line_no
    expression: ImmediateExpression = _parse_immediate_32()
    pseudo_op.check_immediate_range(
        expression,
        instruction_module.IMMEDIATE_MIN,
        instruction_module.IMMEDIATE_MAX,
        line,
    )
    return expression


def _parse_unsigned_immediate_16() -> ImmediateExpression:
    """An unsigned 16-bit immediate.

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"0xffff"), "example.s")
        >>> _parse_unsigned_immediate_16().offset
        65535
    """
    line: int = scanner.line_no  # as in _parse_immediate_16
    expression: ImmediateExpression = _parse_immediate_32()
    pseudo_op.check_unsigned_immediate_range(
        expression,
        instruction_module.UNSIGNED_IMMEDIATE_MIN,
        instruction_module.UNSIGNED_IMMEDIATE_MAX,
        line,
    )
    return expression


def _parse_label() -> ImmediateExpression:
    """A branch or jump target: a PC-relative reference to a name.

    The expression's offset is minus the current text address, so that adding
    the label's address gives the displacement.

    Example:
        >>> import io
        >>> from spimulator_py import spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> parser_initialize(io.BytesIO(b"loop"), "example.s")
        >>> target: ImmediateExpression = _parse_label()
        >>> target.symbol.name, target.program_counter_relative, target.offset == -0x00400000
        ('loop', True, True)
    """
    if scanner.peek() != TOKEN_IDENTIFIER:
        _parse_error_at("Expected label")
        return instruction_module.make_immediate_expression(0, None, True)
    scanner.advance()
    return instruction_module.make_immediate_expression(
        -instruction_module.current_text_location(),
        _string_value(),
        True,
    )


def _parse_address() -> AddressExpression:
    """A load/store address: ``(REG)``, ``ABS [(REG)]``, ``ID [+-ABS] [(REG)]``.

    The branch for ``ABS + ID`` is never taken, as in C:
    ``_parse_absolute_address`` takes the ``+`` first and reports "Expected
    integer after '+'", so ``4+table`` is a parse error.

    Example:
        >>> import io
        >>> symbol_table.initialize_symbol_table()
        >>> parser_initialize(io.BytesIO(b"8($sp) ; ($a0) ; table + 4($t0)"), "example.s")
        >>> address: AddressExpression = _parse_address()
        >>> address.register_no, address.immediate.offset, scanner.advance() == TOKEN_NEWLINE
        (29, 8, True)
        >>> address = _parse_address()
        >>> address.register_no, address.immediate.offset, scanner.advance() == TOKEN_NEWLINE
        (4, 0, True)
        >>> address = _parse_address()
        >>> address.register_no, address.immediate.offset, address.immediate.symbol.name
        (8, 4, 'table')
    """
    scanner.force_identifier()
    token: int = scanner.peek()
    if token == ord("("):
        scanner.advance()
        register_number: int = _parse_register()
        _expect(ord(")"), "Expected ')' after register")
        return instruction_module.make_address_expression(0, None, register_number)
    elif token == TOKEN_INTEGER:
        offset: int = _parse_absolute_address()
        if scanner.peek() == ord("+") and scanner.peek2() == TOKEN_IDENTIFIER:
            scanner.advance()
            scanner.force_identifier()
            scanner.advance()
            return instruction_module.make_address_expression(
                offset,
                _string_value(),
                0,
            )
        elif scanner.peek() == ord("("):
            scanner.advance()
            register_number = _parse_register()
            _expect(ord(")"), "Expected ')'")
            return instruction_module.make_address_expression(
                offset,
                None,
                register_number,
            )
        else:
            return instruction_module.make_address_expression(offset, None, 0)
    elif token == TOKEN_IDENTIFIER:
        scanner.advance()
        name: str = _string_value()
        offset = 0
        if scanner.peek() == ord("+"):
            scanner.advance()
            offset = _parse_absolute_address()
        elif scanner.peek() == ord("-"):
            scanner.advance()
            offset = -_parse_absolute_address()
        else:
            pass  # no offset: offset stays 0
        register_number = 0
        if scanner.peek() == ord("("):
            scanner.advance()
            register_number = _parse_register()
            _expect(ord(")"), "Expected ')'")
        return instruction_module.make_address_expression(offset, name, register_number)
    else:
        _parse_error_at("Expected address")
        return instruction_module.make_address_expression(0, None, 0)


# --- instructions -----------------------------------------------------------------

_HAS_IMMEDIATE_FORM: frozenset[int] = frozenset((
        Tok.ADD_OPCODE, Tok.ADDU_OPCODE, Tok.AND_OPCODE, Tok.OR_OPCODE, Tok.XOR_OPCODE,
        Tok.SLT_OPCODE, Tok.SLTU_OPCODE,
    ))  # fmt: skip


def _parse_r3(opcode: int) -> None:
    """``op rd, rs, rt``, and the immediate forms some of them accept.

    ``add``, ``addu``, ``and``, ``or``, ``xor``, ``slt`` and ``sltu`` take a
    constant as their last operand and become the immediate instruction;
    ``sub`` and ``subu`` become an add of the negated constant; ``mul`` loads
    the constant into $at.  With two operands the first is also the source.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$t0, $t1, $t2 ; $t0, $t1, 5"), "example.s")
        >>> _parse_r3(Tok.ADD_OPCODE)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_r3(Tok.SUB_OPCODE)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_R op=add rd=8 rs=9 rt=10
        INST_I op=addi rt=8 rs=9 imm=-5
    """
    destination_register: int = _parse_register()
    match opcode:
        case Tok.CLO_OPCODE | Tok.CLZ_OPCODE:
            emit_r(
                opcode,
                destination_register,
                _parse_register(),
                destination_register,
            )  # rt must equal rd
            return
        case Tok.MUL_OPCODE:
            source_register: int = _parse_register()
            if scanner.peek() == TOKEN_REGISTER:
                emit_r(opcode, destination_register, source_register, _parse_register())
            else:
                emit_i(Tok.ORI_OPCODE, 1, 0, _parse_immediate_32())
                emit_r(opcode, destination_register, source_register, 1)
            return
        case Tok.SUB_OPCODE | Tok.SUBU_OPCODE:
            add: int = Tok.ADDI_OPCODE if opcode == Tok.SUB_OPCODE else Tok.ADDIU_OPCODE
            if scanner.peek() != TOKEN_REGISTER:
                negated: int = -instruction_module.evaluate_immediate_expression(
                    _parse_immediate_32()
                )
                emit_i(
                    add,
                    destination_register,
                    destination_register,
                    instruction_module.make_immediate_expression(negated, None, False),
                )
                return
            source_register = _parse_register()
            if scanner.peek() == TOKEN_REGISTER:
                emit_r(opcode, destination_register, source_register, _parse_register())
            else:
                negated = -instruction_module.evaluate_immediate_expression(
                    _parse_immediate_32()
                )
                emit_i(
                    add,
                    destination_register,
                    source_register,
                    instruction_module.make_immediate_expression(negated, None, False),
                )
            return
        case _ if opcode in _HAS_IMMEDIATE_FORM:
            if scanner.peek() != TOKEN_REGISTER:
                emit_i(
                    pseudo_op.opcode_to_immediate_opcode(opcode),
                    destination_register,
                    destination_register,
                    _parse_immediate_32(),
                )
                return
            source_register = _parse_register()
            if scanner.peek() == TOKEN_REGISTER:
                emit_r(opcode, destination_register, source_register, _parse_register())
            else:
                emit_i(
                    pseudo_op.opcode_to_immediate_opcode(opcode),
                    destination_register,
                    source_register,
                    _parse_immediate_32(),
                )
            return
        case _:
            source_register = _parse_register()
            emit_r(opcode, destination_register, source_register, _parse_register())


def _parse_two_registers_shift_amount(opcode: int) -> None:
    """``op rd, rt, shamt``; ``ssnop`` is ``sll $0, $0, 1``.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$t0, $t1, 4"), "example.s")
        >>> _parse_two_registers_shift_amount(Tok.SRL_OPCODE)
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['INST_R_SHIFT op=srl rd=8 rt=9 shamt=4']
    """
    if opcode == Tok.SSNOP_OPCODE:
        emit_r_shift(Tok.SLL_OPCODE, 0, 0, 1)
        return
    destination_register: int = _parse_register()
    target_register: int = _parse_register()
    if scanner.peek() != TOKEN_INTEGER:
        _parse_error_at("Expected integer shift amount")
        return
    scanner.advance()
    emit_r_shift(opcode, destination_register, target_register, _integer_value())


def _parse_i2(opcode: int) -> None:
    """``op rt, rs, imm16``, or ``op rt, imm16`` with rs = rt.

    ``andi``, ``ori`` and ``xori`` take an unsigned immediate, the others a
    signed one.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$t0, $t1, -1 ; $t0, 0xff"), "example.s")
        >>> _parse_i2(Tok.ADDIU_OPCODE)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_i2(Tok.ANDI_OPCODE)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_I op=addiu rt=8 rs=9 imm=-1
        INST_I op=andi rt=8 rs=8 imm=255
    """
    target_register: int = _parse_register()
    source_register: int = (
        _parse_register() if scanner.peek() == TOKEN_REGISTER else target_register
    )
    unsigned: bool = opcode in (Tok.ANDI_OPCODE, Tok.ORI_OPCODE, Tok.XORI_OPCODE)
    emit_i(
        opcode,
        target_register,
        source_register,
        _parse_unsigned_immediate_16() if unsigned else _parse_immediate_16(),
    )


def _parse_b2(opcode: int) -> None:
    """``op rs, rt, label``, or ``op rs, imm, label`` through $at.

    A comparison with the constant 0 uses $0 instead of $at.

    Example:
        >>> import io
        >>> from spimulator_py import parser, spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> parser_initialize(io.BytesIO(b"$t0, 5, done"), "example.s")
        >>> _parse_b2(Tok.BEQ_OPCODE)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_I op=ori rt=1 rs=0 imm=5
        INST_I op=beq rt=8 rs=1 imm=done-4194304 (pc-rel)
    """
    source_1: int = _parse_register()
    if scanner.peek() == TOKEN_REGISTER:
        source_2: int = _parse_register()
        emit_i(opcode, source_2, source_1, _parse_label())
        return
    immediate: ImmediateExpression = _parse_immediate_32()
    target: ImmediateExpression = _parse_label()
    if instruction_module.is_zero_immediate(immediate):
        emit_i(opcode, source_1, 0, target)
    else:
        emit_i(Tok.ORI_OPCODE, 1, 0, immediate)
        emit_i(opcode, source_1, 1, target)


def _parse_j(opcode: int) -> None:
    """``j``/``jal``/``jr``/``jalr``/``jalr.hb`` with a label or register(s); ``cop2`` is an error.

    ``jalr.hb`` keeps its own opcode (``jalr`` with the hazard-barrier bit) and takes registers
    only. ``cop2`` shares ``J_TYPE_INSTRUCTION``, but spim has no coprocessor 2.

    Example:
        >>> import io
        >>> from spimulator_py import parser, spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> parser_initialize(io.BytesIO(b"main ; $ra ; $t9"), "example.s")
        >>> _parse_j(Tok.JAL_OPCODE)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_j(Tok.J_OPCODE)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_j(Tok.JAL_OPCODE)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_J op=jal target=main-4194304 (pc-rel)
        INST_R op=jr rd=0 rs=31 rt=0
        INST_R op=jalr rd=31 rs=25 rt=0
    """
    if opcode == Tok.COP2_OPCODE:
        _parse_error_at("cop2 is not supported: spim has no coprocessor 2")
        return
    elif scanner.peek() == TOKEN_REGISTER:
        r1: int = _parse_register()
        if scanner.peek() == TOKEN_REGISTER:
            # DEST SRC1 form
            r2: int = _parse_register()
            match opcode:
                case Tok.J_OPCODE | Tok.JR_OPCODE:
                    emit_r(Tok.JR_OPCODE, 0, r2, 0)
                case Tok.JAL_OPCODE | Tok.JALR_OPCODE:
                    emit_r(Tok.JALR_OPCODE, r1, r2, 0)
                case Tok.JALR_HB_OPCODE:
                    emit_r(Tok.JALR_HB_OPCODE, r1, r2, 0)
                case _:
                    # Never reached: only J_TYPE_INSTRUCTION and DESTINATION_REGISTER_SOURCE_REGISTER_INSTRUCTION opcodes come here.
                    raise console.fatal_error(
                        f"internal error: parse_j: unexpected opcode {opcode}\n"
                    )
        else:
            # SRC1-only form
            match opcode:
                case Tok.J_OPCODE | Tok.JR_OPCODE:
                    emit_r(Tok.JR_OPCODE, 0, r1, 0)
                case Tok.JAL_OPCODE | Tok.JALR_OPCODE:
                    emit_r(Tok.JALR_OPCODE, 31, r1, 0)
                case Tok.JALR_HB_OPCODE:
                    emit_r(Tok.JALR_HB_OPCODE, 31, r1, 0)
                case _:
                    # Never reached: as in the DEST SRC1 form above.
                    raise console.fatal_error(
                        f"internal error: parse_j: unexpected opcode {opcode}\n"
                    )
    elif opcode == Tok.JALR_HB_OPCODE:
        _parse_error_at("jalr.hb needs a register operand")
    else:
        target: ImmediateExpression = _parse_label()
        match opcode:
            case Tok.J_OPCODE | Tok.JR_OPCODE:
                emit_j(Tok.J_OPCODE, target)
            case Tok.JAL_OPCODE | Tok.JALR_OPCODE:
                emit_j(Tok.JAL_OPCODE, target)
            case _:
                # Never reached: jalr.hb and cop2 are handled above.
                raise console.fatal_error(
                    f"internal error: parse_j: unexpected opcode {opcode}\n"
                )


def _parse_no_argument(opcode: int) -> None:
    """``op`` alone, or ``op N`` (``break N``: N goes in the rd byte).

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"; 7"), "example.s")
        >>> _parse_no_argument(Tok.SYSCALL_OPCODE)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_no_argument(Tok.BREAK_OPCODE)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_R op=syscall rd=0 rs=0 rt=0
        INST_R op=break rd=7 rs=0 rt=0
    """
    if scanner.peek() == TOKEN_INTEGER:
        scanner.advance()
        number: int = _integer_value()
        if opcode == Tok.BREAK_OPCODE and number == 1:
            _parse_error_at("Breakpoint 1 is reserved for debugger")
        emit_r(opcode, number, 0, 0)
    else:
        emit_r(opcode, 0, 0, 0)


def _parse_source_register_target_register(opcode: int) -> None:
    """mult/multu, the trap-on-compare ops, and 2- or 3-operand div/divu.

    ``div rs, rt`` is the machine instruction; ``div rd, rs, rt`` and
    ``div rd, rs, imm`` expand through ``pseudo_op.divide_instruction``.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$t0, $t1 ; $t0, $t1, 4"), "example.s")
        >>> _parse_source_register_target_register(Tok.MULT_OPCODE)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_source_register_target_register(Tok.DIVU_OPCODE)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_R op=mult rd=0 rs=8 rt=9
        INST_I op=ori rt=1 rs=0 imm=4
        INST_R op=divu rd=0 rs=9 rt=1
        INST_R op=mflo rd=8 rs=0 rt=0
    """
    r1: int = _parse_register()
    if scanner.peek() not in (TOKEN_REGISTER, TOKEN_INTEGER, TOKEN_IDENTIFIER):
        _parse_error_at("Expected operand for div/mult")
        return
    trap_opcodes: tuple[int, ...] = (Tok.TEQ_OPCODE, Tok.TGE_OPCODE, Tok.TGEU_OPCODE, Tok.TLT_OPCODE,
                  Tok.TLTU_OPCODE, Tok.TNE_OPCODE)  # fmt: skip
    if opcode in trap_opcodes:
        emit_r(opcode, 0, r1, _parse_register())
    elif opcode in (Tok.DIV_OPCODE, Tok.DIVU_OPCODE):
        r2: int = _parse_register()
        if scanner.peek() in (TOKEN_NEWLINE, TOKEN_EOF):
            emit_r(opcode, 0, r1, r2)
        elif scanner.peek() == TOKEN_REGISTER:
            pseudo_op.divide_instruction(opcode, r1, r2, _parse_register(), False)
        else:
            immediate: ImmediateExpression = _parse_immediate_32()
            if instruction_module.is_zero_immediate(immediate):
                _parse_error_at("Divide by zero")
            else:
                emit_i(Tok.ORI_OPCODE, 1, 0, immediate)
                pseudo_op.divide_instruction(opcode, r1, r2, 1, True)
    else:
        emit_r(opcode, 0, r1, _parse_register())


def _parse_coprocessor_register_operand() -> int:
    """A coprocessor register, written ``$fN`` or ``$N``.

    Example:
        >>> import io
        >>> parser_initialize(io.BytesIO(b"$f4 $12"), "example.s")
        >>> _parse_coprocessor_register_operand(), _parse_coprocessor_register_operand()
        (4, 12)
    """
    return (
        _parse_floating_point_register()
        if scanner.peek() == TOKEN_FLOATING_POINT_REGISTER
        else _parse_register()
    )


def _parse_assembly_code() -> None:
    """One instruction, dispatched on its operand shape.

    The mnemonic is the next token.  A mnemonic whose shape has no parser is
    reported as "Instruction not yet supported".

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> source: bytes = b"lw $t0, 8($sp) ; mfc1 $t0, $f2 ; c.lt.d $f2, $f4"
        >>> parser_initialize(io.BytesIO(source), "example.s")
        >>> _parse_assembly_code()
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_assembly_code()
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_assembly_code()
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_I op=lw rt=8 rs=29 imm=8
        INST_FP_R op=mfc1 fd=0 fs=2 ft=8
        INST_FP_COMPARE op=c.lt.d fs=2 ft=4 cc=0
    """
    opcode: int = scanner.advance()
    kind: int | None = instruction_module.kind_of(opcode)
    match kind:
        case OpType.NO_ARGUMENT_TYPE_INSTRUCTION:
            _parse_no_argument(opcode)
        case OpType.DESTINATION_REGISTER_SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION:
            _parse_r3(opcode)
        case OpType.DESTINATION_REGISTER_TARGET_REGISTER_SHIFT_AMOUNT_INSTRUCTION:
            _parse_two_registers_shift_amount(opcode)
        case OpType.SOURCE_REGISTER_INSTRUCTION:
            emit_r(opcode, 0, _parse_register(), 0)
        case OpType.TARGET_REGISTER_SOURCE_REGISTER_IMMEDIATE_INSTRUCTION:
            _parse_i2(opcode)
        case OpType.TARGET_REGISTER_IMMEDIATE_INSTRUCTION:
            target_register: int = _parse_register()
            emit_i(opcode, target_register, 0, _parse_unsigned_immediate_16())
        case (
            OpType.TARGET_REGISTER_ADDRESS_INSTRUCTION
            | OpType.FLOATING_POINT_TARGET_ADDRESS_INSTRUCTION
        ):
            register_number: int = (
                _parse_register()
                if kind == OpType.TARGET_REGISTER_ADDRESS_INSTRUCTION
                else _parse_floating_point_register()
            )
            address: AddressExpression = _parse_address()
            emit_i(opcode, register_number, address.register_no, address.immediate)
        case OpType.BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION:
            _parse_b2(opcode)
        case OpType.BRANCH_SOURCE_REGISTER_LABEL_INSTRUCTION:
            source_register: int = _parse_register()
            emit_i(opcode, 0, source_register, _parse_label())
        case (
            OpType.J_TYPE_INSTRUCTION
            | OpType.DESTINATION_REGISTER_SOURCE_REGISTER_INSTRUCTION
        ):
            _parse_j(opcode)
        case opcodes.PSEUDO_OP:
            _parse_pseudo(opcode)
        case (
            OpType.TARGET_REGISTER_COPROCESSOR_REGISTER_INSTRUCTION
            | OpType.FLOATING_POINT_TARGET_REGISTER_COPROCESSOR_REGISTER_INSTRUCTION
        ):
            register_number = _parse_register()
            emit_floating_point_r(
                opcode,
                0,
                _parse_coprocessor_register_operand(),
                register_number,
            )
        case OpType.SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION:
            _parse_source_register_target_register(opcode)
        case OpType.DESTINATION_REGISTER_INSTRUCTION:
            emit_r(opcode, _parse_register(), 0, 0)
        case OpType.DESTINATION_REGISTER_TARGET_REGISTER_SOURCE_REGISTER_INSTRUCTION:
            _parse_variable_shift(opcode)
        case OpType.SOURCE_REGISTER_IMMEDIATE_INSTRUCTION:
            source_register = _parse_register()
            emit_i(opcode, 0, source_register, _parse_immediate_16())
        case OpType.BRANCH_COPROCESSOR_CONDITION_INSTRUCTION:
            nullify_delay: int = (
                1 if instruction_module.opcode_is_nullified_branch(opcode) else 0
            )
            true_false: int = (
                1 if instruction_module.opcode_is_true_branch(opcode) else 0
            )
            condition_code: int = 0
            if scanner.peek() == TOKEN_INTEGER:
                scanner.advance()
                condition_code = _integer_value()
            target: ImmediateExpression = _parse_label()
            emit_i(
                opcode,
                (condition_code << 2) | (nullify_delay << 1) | true_false,
                0,
                target,
            )
        case OpType.MOVE_CONDITIONAL_TYPE_INSTRUCTION:
            destination_register: int = _parse_register()
            source_register = _parse_register()
            condition_code = 0
            if scanner.peek() == TOKEN_INTEGER:
                scanner.advance()
                condition_code = _integer_value()
            emit_r(
                opcode,
                destination_register,
                source_register,
                (condition_code & 7) << 2,
            )
        case OpType.FLOATING_POINT_DESTINATION_SOURCE_INSTRUCTION:
            floating_point_destination: int = _parse_floating_point_register()
            emit_floating_point_r(
                opcode,
                floating_point_destination,
                _parse_floating_point_register(),
                0,
            )
        case OpType.FLOATING_POINT_DESTINATION_SOURCE_TARGET_INSTRUCTION:
            floating_point_destination = _parse_floating_point_register()
            floating_point_source: int = _parse_floating_point_register()
            emit_floating_point_r(
                opcode,
                floating_point_destination,
                floating_point_source,
                _parse_floating_point_register(),
            )
        case OpType.FLOATING_POINT_COMPARE_SOURCE_TARGET_INSTRUCTION:
            condition_code = 0
            if scanner.peek() == TOKEN_INTEGER:
                scanner.advance()
                condition_code = _integer_value()
            floating_point_source = _parse_floating_point_register()
            emit_floating_point_compare(
                opcode,
                floating_point_source,
                _parse_floating_point_register(),
                condition_code,
            )
        case OpType.FLOATING_POINT_MOVE_CONDITIONAL_TYPE_INSTRUCTION:
            floating_point_destination = _parse_floating_point_register()
            floating_point_source = _parse_floating_point_register()
            if scanner.peek() == TOKEN_REGISTER:
                emit_floating_point_r(
                    opcode,
                    floating_point_destination,
                    floating_point_source,
                    _parse_register(),
                )
            elif scanner.peek() == TOKEN_INTEGER:
                scanner.advance()
                emit_floating_point_r(
                    opcode,
                    floating_point_destination,
                    floating_point_source,
                    (_integer_value() & 7) << 2,
                )
            else:
                emit_floating_point_r(
                    opcode,
                    floating_point_destination,
                    floating_point_source,
                    0,
                )
        case _:
            _parse_error_at("Instruction not yet supported")
            _sync_to_newline()


def _parse_variable_shift(opcode: int) -> None:
    """``sllv rd, rt, rs`` (note the order), or ``sllv rd, rt, INT``.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$t0, $t1, $t2 ; $t0, $t1, 3"), "example.s")
        >>> _parse_variable_shift(Tok.SLLV_OPCODE)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_variable_shift(Tok.SLLV_OPCODE)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_R op=sllv rd=8 rs=10 rt=9
        INST_R_SHIFT op=sll rd=8 rt=9 shamt=3
    """
    destination_register: int = _parse_register()
    source_register: int = _parse_register()
    if scanner.peek() == TOKEN_REGISTER:
        emit_r(opcode, destination_register, _parse_register(), source_register)
    elif scanner.peek() == TOKEN_INTEGER:
        scanner.advance()
        emit_r_shift(
            pseudo_op.opcode_to_immediate_opcode(opcode),
            destination_register,
            source_register,
            _integer_value(),
        )
    else:
        _parse_error_at("Expected register or integer shift")


# --- pseudo-instructions ----------------------------------------------------------


def _parse_pseudo(opcode: int) -> None:
    """A pseudo-instruction, wrapped in a PSEUDO node holding its expansion.

    The children take the PSEUDO node's line and columns.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$t0, $t1"), "example.s")
        >>> _parse_pseudo(Tok.MOVE_PSEUDO_OP)
        >>> pseudo: Node = parser._current_file.children[0]
        >>> ast_nodes._describe(pseudo)
        'PSEUDO mnemonic=move'
        >>> [ast_nodes._describe(child) for child in pseudo.children]
        ['INST_R op=addu rd=8 rs=0 rt=9']
    """
    global _current_pseudo
    node: Node = ast_nodes.make(Kind.PSEUDO, mnemonic=opcodes.name_of(opcode))
    saved: Node | None = _current_pseudo
    _current_pseudo = node
    _expand_pseudo(opcode)
    # The expansion is the pseudo-op's line, even when its last operand read
    # on to the newline before a child was built.
    _current_pseudo = saved
    _append(node)
    for child in node.children:
        child.source_line = node.source_line
        child.column_begin = node.column_begin
        child.column_end = node.column_end


def _expand_pseudo(opcode: int) -> None:
    """Parse a pseudo-instruction's operands and emit its expansion.

    The nodes go to the current PSEUDO node, or to the file when there is none.

    Example:
        ``li $t0, 5``, then ``abs $t0, $t1``:

        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$t0, 5 ; $t0, $t1"), "example.s")
        >>> _expand_pseudo(Tok.LI_PSEUDO_OP)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _expand_pseudo(Tok.ABS_PSEUDO_OP)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_I op=ori rt=8 rs=0 imm=5
        INST_R op=addu rd=8 rs=0 rt=9
        INST_I op=bgez rt=0 rs=9 imm=12
        INST_R op=sll rd=0 rs=0 rt=0
        INST_R op=sub rd=8 rs=0 rt=9
    """
    match opcode:
        case Tok.LI_PSEUDO_OP:
            target_register: int = _parse_register()
            emit_i(Tok.ORI_OPCODE, target_register, 0, _parse_immediate_32())
        case Tok.MOVE_PSEUDO_OP | Tok.NEG_PSEUDO_OP | Tok.NEGU_PSEUDO_OP:
            register_opcodes: dict[int, int] = {
                Tok.MOVE_PSEUDO_OP: Tok.ADDU_OPCODE,
                Tok.NEG_PSEUDO_OP: Tok.SUB_OPCODE,
                Tok.NEGU_PSEUDO_OP: Tok.SUBU_OPCODE,
            }
            real: int = register_opcodes[opcode]
            destination_register: int = _parse_register()
            emit_r(real, destination_register, 0, _parse_register())
        case Tok.NOT_PSEUDO_OP:
            destination_register = _parse_register()
            emit_r(Tok.NOR_OPCODE, destination_register, _parse_register(), 0)
        case Tok.ROR_PSEUDO_OP | Tok.ROL_PSEUDO_OP:
            _expand_rotate(opcode)
        case Tok.SLE_PSEUDO_OP | Tok.SLEU_PSEUDO_OP | Tok.SGT_PSEUDO_OP | Tok.SGTU_PSEUDO_OP | Tok.SGE_PSEUDO_OP | Tok.SGEU_PSEUDO_OP | Tok.SEQ_PSEUDO_OP | Tok.SNE_PSEUDO_OP:  # fmt: skip
            _expand_set(opcode)
        case Tok.ABS_PSEUDO_OP:
            destination_register = _parse_register()
            source_register: int = _parse_register()
            if destination_register != source_register:
                emit_r(Tok.ADDU_OPCODE, destination_register, 0, source_register)
            emit_i(Tok.BGEZ_OPCODE, 0, source_register, pseudo_op.branch_offset(3))
            pseudo_op.nop_instruction()
            emit_r(Tok.SUB_OPCODE, destination_register, 0, source_register)
        case Tok.NOP_PSEUDO_OP:
            pseudo_op.nop_instruction()
        case Tok.REM_PSEUDO_OP | Tok.REMU_PSEUDO_OP:
            destination_register = _parse_register()
            source_register = _parse_register()
            if scanner.peek() == TOKEN_REGISTER:
                pseudo_op.divide_instruction(
                    opcode,
                    destination_register,
                    source_register,
                    _parse_register(),
                    False,
                )
            else:
                immediate: ImmediateExpression = _parse_immediate_32()
                if instruction_module.is_zero_immediate(immediate):
                    _parse_error_at("Divide by zero")
                else:
                    emit_i(Tok.ORI_OPCODE, 1, 0, immediate)
                    pseudo_op.divide_instruction(
                        opcode,
                        destination_register,
                        source_register,
                        1,
                        True,
                    )
        case Tok.MULO_PSEUDO_OP | Tok.MULOU_PSEUDO_OP:
            destination_register = _parse_register()
            source_register = _parse_register()
            if scanner.peek() == TOKEN_REGISTER:
                pseudo_op.multiply_instruction(
                    opcode,
                    destination_register,
                    source_register,
                    _parse_register(),
                )
            else:
                immediate = _parse_immediate_32()
                if instruction_module.is_zero_immediate(immediate):
                    emit_i(
                        Tok.ORI_OPCODE,
                        destination_register,
                        0,
                        immediate,
                    )  # n * 0 is 0
                else:
                    emit_i(Tok.ORI_OPCODE, 1, 0, immediate)
                    pseudo_op.multiply_instruction(
                        opcode,
                        destination_register,
                        source_register,
                        1,
                    )
        case Tok.MFC1_D_PSEUDO_OP | Tok.MTC1_D_PSEUDO_OP:
            real = (
                Tok.MFC1_OPCODE if opcode == Tok.MFC1_D_PSEUDO_OP else Tok.MTC1_OPCODE
            )
            line: int = scanner.line_no  # the last operand can consume the newline
            register_number: int = _parse_register()
            coprocessor_register: int = _parse_coprocessor_register_operand()
            if 31 in (
                register_number,
                coprocessor_register,
            ):  # the pair's second register would be 32
                _parse_error_at("Register pair starts at the last register (31)", line)
                return
            emit_floating_point_r(real, 0, coprocessor_register, register_number)
            emit_floating_point_r(
                real,
                0,
                coprocessor_register + 1,
                register_number + 1,
            )
        case Tok.LI_D_PSEUDO_OP | Tok.LI_S_PSEUDO_OP:
            _expand_li_floating_point(opcode)
        case Tok.L_D_PSEUDO_OP | Tok.L_S_PSEUDO_OP | Tok.S_D_PSEUDO_OP | Tok.S_S_PSEUDO_OP:  # fmt: skip
            floating_point_memory_opcodes: dict[int, int] = {
                Tok.L_D_PSEUDO_OP: Tok.LDC1_OPCODE,
                Tok.L_S_PSEUDO_OP: Tok.LWC1_OPCODE,
                Tok.S_D_PSEUDO_OP: Tok.SDC1_OPCODE,
                Tok.S_S_PSEUDO_OP: Tok.SWC1_OPCODE,
            }
            real = floating_point_memory_opcodes[opcode]
            floating_point_addend: int = _parse_floating_point_register()
            address: AddressExpression = _parse_address()
            emit_i(real, floating_point_addend, address.register_no, address.immediate)
        case Tok.LD_PSEUDO_OP | Tok.SD_PSEUDO_OP:
            real = Tok.LW_OPCODE if opcode == Tok.LD_PSEUDO_OP else Tok.SW_OPCODE
            line = scanner.line_no  # the address can consume the newline
            target_register = _parse_register()
            address = _parse_address()
            if target_register == 31:  # the pair's second register would be 32
                _parse_error_at("Register pair starts at the last register (31)", line)
                return
            emit_i(real, target_register, address.register_no, address.immediate)
            emit_i(
                real,
                target_register + 1,
                address.register_no,
                instruction_module.increment_expression_offset(address.immediate, 4),
            )
        case Tok.ULW_PSEUDO_OP | Tok.USW_PSEUDO_OP:
            left: int = (
                Tok.LWL_OPCODE if opcode == Tok.ULW_PSEUDO_OP else Tok.SWL_OPCODE
            )
            right: int = (
                Tok.LWR_OPCODE if opcode == Tok.ULW_PSEUDO_OP else Tok.SWR_OPCODE
            )
            target_register = _parse_register()
            address = _parse_address()
            emit_i(
                left,
                target_register,
                address.register_no,
                instruction_module.increment_expression_offset(address.immediate, 3),
            )
            emit_i(right, target_register, address.register_no, address.immediate)
        case Tok.ULH_PSEUDO_OP | Tok.ULHU_PSEUDO_OP:
            high_load: int = (
                Tok.LB_OPCODE if opcode == Tok.ULH_PSEUDO_OP else Tok.LBU_OPCODE
            )
            target_register = _parse_register()
            address = _parse_address()
            emit_i(
                high_load,
                target_register,
                address.register_no,
                instruction_module.increment_expression_offset(address.immediate, 1),
            )
            emit_i(Tok.LBU_OPCODE, 1, address.register_no, address.immediate)
            emit_r_shift(Tok.SLL_OPCODE, target_register, target_register, 8)
            emit_r(Tok.OR_OPCODE, target_register, target_register, 1)
        case Tok.USH_PSEUDO_OP:
            target_register = _parse_register()
            address = _parse_address()
            emit_i(
                Tok.SB_OPCODE,
                target_register,
                address.register_no,
                address.immediate,
            )
            emit_r_shift(Tok.SLL_OPCODE, 1, target_register, 24)
            emit_r_shift(Tok.SRL_OPCODE, target_register, target_register, 8)
            emit_r(Tok.OR_OPCODE, target_register, target_register, 1)
            emit_i(
                Tok.SB_OPCODE,
                target_register,
                address.register_no,
                instruction_module.increment_expression_offset(address.immediate, 1),
            )
            emit_r_shift(Tok.SRL_OPCODE, 1, target_register, 24)
            emit_r_shift(Tok.SLL_OPCODE, target_register, target_register, 8)
            emit_r(Tok.OR_OPCODE, target_register, target_register, 1)
        case Tok.LA_PSEUDO_OP:
            target_register = _parse_register()
            address = _parse_address()
            if address.register_no:
                emit_i(
                    Tok.ADDI_OPCODE,
                    target_register,
                    address.register_no,
                    address.immediate,
                )
            else:
                emit_i(Tok.ORI_OPCODE, target_register, 0, address.immediate)
        case Tok.BEQZ_PSEUDO_OP | Tok.BNEZ_PSEUDO_OP:
            source_register = _parse_register()
            real = Tok.BEQ_OPCODE if opcode == Tok.BEQZ_PSEUDO_OP else Tok.BNE_OPCODE
            emit_i(real, 0, source_register, _parse_label())
        case Tok.B_PSEUDO_OP | Tok.BAL_PSEUDO_OP:
            real = Tok.BGEZAL_OPCODE if opcode == Tok.BAL_PSEUDO_OP else Tok.BGEZ_OPCODE
            emit_i(real, 0, 0, _parse_label())
        case Tok.BGT_PSEUDO_OP | Tok.BGTU_PSEUDO_OP | Tok.BGE_PSEUDO_OP | Tok.BGEU_PSEUDO_OP | Tok.BLT_PSEUDO_OP | Tok.BLTU_PSEUDO_OP | Tok.BLE_PSEUDO_OP | Tok.BLEU_PSEUDO_OP:  # fmt: skip
            _expand_compare_branch(opcode)
        case _:
            _parse_error_at("Pseudo-op not yet supported")
            _sync_to_newline()


def _expand_rotate(opcode: int) -> None:
    """``ror``/``rol`` by a register or by a constant.

    The bits shifted out one way are shifted in the other way through $at.

    Example:
        ``ror $t0, $t1, 4``:

        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$t0, $t1, 4"), "example.s")
        >>> _expand_rotate(Tok.ROR_PSEUDO_OP)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_R_SHIFT op=sll rd=1 rt=9 shamt=-4
        INST_R_SHIFT op=srl rd=8 rt=9 shamt=4
        INST_R op=or rd=8 rs=8 rt=1
    """
    is_right: bool = opcode == Tok.ROR_PSEUDO_OP
    destination_register: int = _parse_register()
    source_register: int = _parse_register()
    if scanner.peek() == TOKEN_REGISTER:
        target_register: int = _parse_register()
        emit_r(Tok.SUBU_OPCODE, 1, 0, target_register)
        if is_right:
            emit_r(Tok.SLLV_OPCODE, 1, 1, source_register)
            emit_r(
                Tok.SRLV_OPCODE,
                destination_register,
                target_register,
                source_register,
            )
        else:
            emit_r(Tok.SRLV_OPCODE, 1, 1, source_register)
            emit_r(
                Tok.SLLV_OPCODE,
                destination_register,
                target_register,
                source_register,
            )
        emit_r(Tok.OR_OPCODE, destination_register, destination_register, 1)
        return
    line: int = scanner.line_no  # as in _parse_immediate_16
    immediate: ImmediateExpression = _parse_immediate_32()
    distance: int = instruction_module.evaluate_immediate_expression(immediate)
    pseudo_op.check_immediate_range(immediate, 0, 31, line)
    first: int = Tok.SLL_OPCODE if is_right else Tok.SRL_OPCODE
    second: int = Tok.SRL_OPCODE if is_right else Tok.SLL_OPCODE
    emit_r_shift(first, 1, source_register, -distance)
    emit_r_shift(second, destination_register, source_register, distance)
    emit_r(Tok.OR_OPCODE, destination_register, destination_register, 1)


def _expand_set(opcode: int) -> None:
    """``sle sleu sgt sgtu sge sgeu seq sne rd, rs, (rt | imm)``.

    A nonzero constant is loaded into $at first; the constant 0 uses $0.

    Example:
        ``sgt $t0, $t1, 5``:

        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$t0, $t1, 5"), "example.s")
        >>> _expand_set(Tok.SGT_PSEUDO_OP)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_I op=ori rt=1 rs=0 imm=5
        INST_R op=slt rd=8 rs=1 rt=9
    """
    destination_register: int = _parse_register()
    source_register: int = _parse_register()
    target_register: int
    if scanner.peek() == TOKEN_REGISTER:
        target_register = _parse_register()
    else:
        immediate: ImmediateExpression = _parse_immediate_32()
        if instruction_module.is_zero_immediate(immediate):
            target_register = 0
        else:
            emit_i(Tok.ORI_OPCODE, 1, 0, immediate)
            target_register = 1
    match opcode:
        case Tok.SLE_PSEUDO_OP | Tok.SLEU_PSEUDO_OP:
            pseudo_op.set_less_or_equal_instruction(
                opcode,
                destination_register,
                source_register,
                target_register,
            )
        case Tok.SGT_PSEUDO_OP | Tok.SGTU_PSEUDO_OP:
            pseudo_op.set_greater_than_instruction(
                opcode,
                destination_register,
                source_register,
                target_register,
            )
        case Tok.SGE_PSEUDO_OP | Tok.SGEU_PSEUDO_OP:
            pseudo_op.set_greater_or_equal_instruction(
                opcode,
                destination_register,
                source_register,
                target_register,
            )
        case Tok.SEQ_PSEUDO_OP | Tok.SNE_PSEUDO_OP:
            pseudo_op.set_equal_instruction(
                opcode,
                destination_register,
                source_register,
                target_register,
            )
        case _:
            raise AssertionError(
                f"_expand_set: op {opcode} is not a set pseudo-op; only they reach here"
            )


def _expand_li_floating_point(opcode: int) -> None:
    """``li.d``/``li.s fd, FLOAT``: build the bits in $at, move with mtc1.

    Example:
        ``li.s $f2, 1.5`` (1.5 as a single is 0x3fc00000):

        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"$f2, 1.5"), "example.s")
        >>> _expand_li_floating_point(Tok.LI_S_PSEUDO_OP)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_I op=ori rt=1 rs=0 imm=1069547520
        INST_FP_R op=mtc1 fd=0 fs=2 ft=1
        >>> hex(1069547520)
        '0x3fc00000'
    """
    floating_point_destination: int = _parse_floating_point_register()
    if scanner.peek() != TOKEN_FLOATING_POINT:
        _parse_error_at("Expected FP literal")
        return
    scanner.advance()
    value: int | float | str = scanner.scan_value
    if not isinstance(value, float):
        raise TypeError(f"_expand_li_fp: expected float, got {type(value).__name__}")
    if opcode == Tok.LI_D_PSEUDO_OP:
        low: int
        high: int
        low, high = machine.double_words(value)
        emit_i(
            Tok.ORI_OPCODE,
            1,
            0,
            instruction_module.constant_immediate_expression(low),
        )
        emit_floating_point_r(Tok.MTC1_OPCODE, 0, floating_point_destination, 1)
        emit_i(
            Tok.ORI_OPCODE,
            1,
            0,
            instruction_module.constant_immediate_expression(high),
        )
        emit_floating_point_r(Tok.MTC1_OPCODE, 0, floating_point_destination + 1, 1)
    else:
        emit_i(
            Tok.ORI_OPCODE,
            1,
            0,
            instruction_module.constant_immediate_expression(machine.float_bits(value)),
        )
        emit_floating_point_r(Tok.MTC1_OPCODE, 0, floating_point_destination, 1)


def _expand_compare_branch(opcode: int) -> None:
    """``bgt bgtu bge bgeu blt bltu ble bleu rs, (rt | imm), label``.

    Each becomes a ``slt`` (or ``slti``) into $at and a branch on $at.

    Example:
        ``blt $t0, $t1, done``:

        >>> import io
        >>> from spimulator_py import parser, spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> parser_initialize(io.BytesIO(b"$t0, $t1, done"), "example.s")
        >>> _expand_compare_branch(Tok.BLT_PSEUDO_OP)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        INST_R op=slt rd=1 rs=8 rt=9
        INST_I op=bne rt=0 rs=1 imm=done-4194304 (pc-rel)
    """
    source_register: int = _parse_register()
    signed: bool = opcode in (
        Tok.BGT_PSEUDO_OP, Tok.BGE_PSEUDO_OP, Tok.BLT_PSEUDO_OP, Tok.BLE_PSEUDO_OP
    )  # fmt: skip
    slt: int = Tok.SLT_OPCODE if signed else Tok.SLTU_OPCODE
    slti: int = Tok.SLTI_OPCODE if signed else Tok.SLTIU_OPCODE
    greater: bool = opcode in (Tok.BGT_PSEUDO_OP, Tok.BGTU_PSEUDO_OP, Tok.BLE_PSEUDO_OP,
                           Tok.BLEU_PSEUDO_OP)  # fmt: skip
    # bgt/ble branch on $at != 0 / == 0 after slt $at, rt, rs; bge/blt after
    # slt $at, rs, rt.
    on_set: bool = opcode in (Tok.BGT_PSEUDO_OP, Tok.BGTU_PSEUDO_OP, Tok.BLT_PSEUDO_OP,
                          Tok.BLTU_PSEUDO_OP)  # fmt: skip
    branch: int = Tok.BNE_OPCODE if on_set else Tok.BEQ_OPCODE
    if scanner.peek() == TOKEN_REGISTER:
        target_register: int = _parse_register()
        target: ImmediateExpression = _parse_label()
        if greater:
            emit_r(slt, 1, target_register, source_register)
        else:
            emit_r(slt, 1, source_register, target_register)
        emit_i(branch, 0, 1, target)
        return
    immediate: ImmediateExpression = _parse_immediate_32()
    target = _parse_label()
    match opcode:
        case Tok.BGE_PSEUDO_OP | Tok.BGEU_PSEUDO_OP | Tok.BLT_PSEUDO_OP | Tok.BLTU_PSEUDO_OP:  # fmt: skip
            emit_i(slti, 1, source_register, immediate)
            emit_i(branch, 0, 1, target)
        case Tok.BGT_PSEUDO_OP | Tok.BLE_PSEUDO_OP:
            emit_i(
                Tok.SLTI_OPCODE,
                1,
                source_register,
                instruction_module.increment_expression_offset(immediate, 1),
            )
            emit_i(
                Tok.BEQ_OPCODE if opcode == Tok.BGT_PSEUDO_OP else Tok.BNE_OPCODE,
                0,
                1,
                target,
            )
        case Tok.BGTU_PSEUDO_OP:
            emit_i(Tok.ORI_OPCODE, 1, 0, immediate)
            emit_i(Tok.BEQ_OPCODE, source_register, 1, pseudo_op.branch_offset(3))
            emit_r(Tok.SLTU_OPCODE, 1, source_register, 1)
            emit_i(Tok.BEQ_OPCODE, 0, 1, target)
        case Tok.BLEU_PSEUDO_OP:
            emit_i(Tok.ORI_OPCODE, 1, 0, immediate)
            emit_i(Tok.BEQ_OPCODE, source_register, 1, target)
            emit_r(Tok.SLTU_OPCODE, 1, source_register, 1)
            emit_i(Tok.BNE_OPCODE, 0, 1, target)
        case _:
            raise AssertionError(
                f"_expand_compare_branch: op {opcode} is not a compare-branch pseudo-op;"
                " only they reach here"
            )


# --- directives -------------------------------------------------------------------


def _parse_segment(kind: Kind) -> None:
    """``.text/.data/.ktext/.kdata [ADDR]``.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"0x10000100"), "example.s")
        >>> _parse_segment(Kind.DIRECTIVE_DATA)
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DIR_DATA start=0x10000100']
        >>> parser_initialize(None, None)
    """
    has_address: bool = False
    address: int = 0
    if scanner.peek() == TOKEN_INTEGER:
        scanner.advance()
        has_address = True
        address = machine.u32(_integer_value())
    _emit_directive_segment(kind, has_address, address)


def _parse_named_size(kind: Kind) -> None:
    """``.extern NAME SIZE`` / ``.comm NAME SIZE``.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"buffer 64"), "example.s")
        >>> _parse_named_size(Kind.DIRECTIVE_EXTERN)
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DIR_EXTERN name=buffer size=64']
    """
    scanner.force_identifier()
    if scanner.peek() != TOKEN_IDENTIFIER:
        _parse_error_at("Expected ID")
        return
    scanner.advance()
    name: str = _string_value()
    size: int = _parse_expression()
    _append(ast_nodes.make(kind, name=name, number=size))


def _parse_expression_list() -> None:
    r"""The comma- (really white-space-) separated values of .word etc.

    A value that fails to parse ends the list and the line.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"1, 2, 3 + 4\n"), "example.s")
        >>> _data_integer_begin(Kind.DATA_WORD)
        >>> _parse_expression_list()
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DATA_WORD count=3 values=[1, 2, 7]']
    """
    while True:
        errors_before: int = pseudo_op.parse_errors_seen
        value: int = _parse_expression()
        if pseudo_op.parse_errors_seen != errors_before:
            # The bad token is still there: skip the line, don't loop on it.
            _sync_to_newline()
            break
        _data_integer_push(value)
        if scanner.peek() in (TOKEN_NEWLINE, TOKEN_EOF):
            break
    _data_integer_finalize()


def _align_labels_to(alignment: int) -> None:
    """Move the line's labels to where the alignment will put the data.

    Only in a data segment with automatic alignment on.

    Example:
        >>> from spimulator_py import parser
        >>> label: symbol_table.Label = symbol_table.Label("table", 0x10010001)
        >>> _this_line_labels.append(label)
        >>> data.set_data_location(0x10010001)
        >>> parser.data_directive = True
        >>> _align_labels_to(2)
        >>> hex(label.address)
        '0x10010004'
        >>> _this_line_labels.clear()
        >>> parser_initialize(None, None)
    """
    if not data_directive or not _auto_align or not _this_line_labels:
        return
    fix_current_label_address(
        (data.current_data_location() + (1 << alignment) - 1)
        & ((0xFFFFFFFF << alignment) & 0xFFFFFFFF)
    )


def _parse_floating_point_expression_list() -> None:
    r"""The floating-point literals of .float/.double.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"1.5, -2.25\n"), "example.s")
        >>> _data_floating_point_begin(Kind.DATA_DOUBLE)
        >>> _parse_floating_point_expression_list()
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DATA_DOUBLE count=2 values=[1.5, -2.25]']
    """
    while True:
        if scanner.peek() != TOKEN_FLOATING_POINT:
            _parse_error_at("Expected floating-point literal")
            return
        scanner.advance()
        value: int | float | str = scanner.scan_value
        if not isinstance(value, float):
            raise TypeError(
                f"_parse_fp_expr_list: expected float, got {type(value).__name__}"
            )
        _data_doubles.append(value)
        if scanner.peek() in (TOKEN_NEWLINE, TOKEN_EOF):
            break
    _data_floating_point_finalize()


def _parse_aligned_list(kind: Kind, alignment: int) -> None:
    r""".word/.half/.float/.double: align now (as the C parser does), then parse.

    Args:
        kind: DATA_WORD, DATA_HALF, DATA_FLOAT or DATA_DOUBLE.
        alignment: the power of two the data is aligned to.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"7, 8\n"), "example.s")
        >>> _parse_aligned_list(Kind.DATA_HALF, 1)
        >>> [ast_nodes._describe(node) for node in parser._current_file.children]
        ['DATA_HALF count=2 values=[7, 8]']
    """
    _align_labels_to(alignment)
    if data_directive:
        data.set_data_alignment(alignment)
    if kind in (Kind.DATA_FLOAT, Kind.DATA_DOUBLE):
        _data_floating_point_begin(kind)
        _parse_floating_point_expression_list()
    else:
        _data_integer_begin(kind)
        _parse_expression_list()


def _parse_string_list() -> None:
    r"""The strings of .ascii/.asciiz.

    One node per string.  In a text segment each string is an error.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b'.data\n.asciiz "hi" "there"\n'), "example.s")
        >>> _parse_line()
        >>> _parse_line()
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        DIR_DATA
        DATA_STRING len=2 null_term=yes value="hi"
        DATA_STRING len=5 null_term=yes value="there"
        >>> parser_initialize(None, None)
    """
    while True:
        if scanner.peek() != TOKEN_STRING:
            _parse_error_at("Expected string literal")
            return
        scanner.advance()
        # A \000 escape ends the string: C measures it with strlen.
        text: bytes = console.to_bytes(_string_value()).split(b"\0", 1)[0]
        if text_directive:
            _parse_error_at("Can't put data in text segment")
        else:
            _append(
                ast_nodes.make(Kind.DATA_STRING, string=text, null_terminate=_null_term)
            )
        if scanner.peek() in (TOKEN_NEWLINE, TOKEN_EOF):
            break


_IGNORED_DIRECTIVES: frozenset[int] = frozenset((
        Tok.FILE_DIRECTIVE, Tok.LOC_DIRECTIVE, Tok.FRAME_DIRECTIVE, Tok.MASK_DIRECTIVE,
        Tok.FMASK_DIRECTIVE, Tok.ENT_DIRECTIVE, Tok.END_DIRECTIVE, Tok.LABEL_DIRECTIVE,
        Tok.LIVEREG_DIRECTIVE, Tok.OPTIONS_DIRECTIVE, Tok.BGNB_DIRECTIVE, Tok.ENDB_DIRECTIVE,
        Tok.ENDR_DIRECTIVE, Tok.ASM0_DIRECTIVE, Tok.ALIAS_DIRECTIVE, Tok.SET_DIRECTIVE,
    ))  # fmt: skip


def _parse_directive(token: int) -> None:
    """One assembler directive.

    Args:
        token: the directive's token, already consumed.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"main ; 3 ; ignored operands"), "example.s")
        >>> _parse_directive(Tok.GLOBAL_DIRECTIVE)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_directive(Tok.ALIGN_DIRECTIVE)
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_directive(Tok.ENT_DIRECTIVE)
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        DIR_GLOBL name=main
        DIR_ALIGN n=3
    """
    global _null_term, _auto_align
    match token:
        case Tok.DATA_DIRECTIVE:
            _parse_segment(Kind.DIRECTIVE_DATA)
        case Tok.K_DATA_DIRECTIVE:
            _parse_segment(Kind.DIRECTIVE_KDATA)
        case Tok.TEXT_DIRECTIVE:
            _parse_segment(Kind.DIRECTIVE_TEXT)
        case Tok.K_TEXT_DIRECTIVE:
            _parse_segment(Kind.DIRECTIVE_KTEXT)
        case Tok.GLOBAL_DIRECTIVE:
            scanner.force_identifier()
            if scanner.peek() != TOKEN_IDENTIFIER:
                _parse_error_at("Expected identifier after .globl")
                return
            scanner.advance()
            _append(ast_nodes.make(Kind.DIRECTIVE_GLOBL, name=_string_value()))
        case Tok.WORD_DIRECTIVE:
            _parse_aligned_list(Kind.DATA_WORD, 2)
        case Tok.HALF_DIRECTIVE:
            _parse_aligned_list(Kind.DATA_HALF, 1)
        case Tok.BYTE_DIRECTIVE:
            _data_integer_begin(Kind.DATA_BYTE)
            _parse_expression_list()
        case Tok.ASCII_DIRECTIVE | Tok.ASCIIZ_DIRECTIVE:
            _null_term = token == Tok.ASCIIZ_DIRECTIVE
            _parse_string_list()
        case Tok.FLOAT_DIRECTIVE:
            _parse_aligned_list(Kind.DATA_FLOAT, 2)
        case Tok.DOUBLE_DIRECTIVE:
            _parse_aligned_list(Kind.DATA_DOUBLE, 3)
        case Tok.SPACE_DIRECTIVE:
            size: int = _parse_expression()
            if text_directive:
                _parse_error_at("Can't put data in text segment")
                return
            _append(ast_nodes.make(Kind.DIRECTIVE_SPACE, number=size))
        case Tok.ALIGN_DIRECTIVE:
            line: int = scanner.line_no  # the expression can consume the newline
            power: int = _parse_expression()
            if not 0 <= power <= 31:  # C shifts a 32-bit mask by it
                _parse_error_at("Alignment out of range (0 .. 31)", line)
                return
            if power == 0:
                _auto_align = False
            _append(ast_nodes.make(Kind.DIRECTIVE_ALIGN, number=power))
        case Tok.COMM_DIRECTIVE:
            _parse_named_size(Kind.DIRECTIVE_COMM)
        case Tok.EXTERN_DIRECTIVE:
            _parse_named_size(Kind.DIRECTIVE_EXTERN)
        case Tok.ERR_DIRECTIVE:
            _parse_error_at(".err directive")
        case _ if token in _IGNORED_DIRECTIVES:
            _sync_to_newline()
        case _:
            _parse_error_at("Directive not yet supported")
            _sync_to_newline()


# --- lines and files ----------------------------------------------------------------


def _parse_optional_label() -> None:
    """``NAME:`` or ``NAME = EXPR`` (the caller saw the ':' or '=').

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"main: ; SIZE = 4 * 8"), "example.s")
        >>> _parse_optional_label()
        >>> scanner.advance() == TOKEN_NEWLINE
        True
        >>> _parse_optional_label()
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        LABEL_DEF name=main (placement)
        LABEL_DEF name=SIZE = 32 (constant)
    """
    scanner.advance()
    name: str = _string_value()
    separator: int = scanner.advance()
    if separator == ord(":"):
        _append(ast_nodes.make(Kind.LABEL_DEFINITION, name=name))
        scanner.start_statement()
    else:
        value: int = _parse_expression()
        _append(
            ast_nodes.make(
                Kind.LABEL_DEFINITION,
                name=name,
                is_constant=True,
                number=value,
            )
        )


def _parse_line() -> None:
    r"""One line: optional label, then a directive or an instruction.

    After a parse error the rest of the line is skipped; tokens left over after
    a complete statement are an error.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> source: bytes = b"loop: addiu $t0, $t0, -1  # count down\n"
        >>> parser_initialize(io.BytesIO(source), "example.s")
        >>> _parse_line()
        >>> for node in parser._current_file.children:
        ...     print(ast_nodes._describe(node))
        LABEL_DEF name=loop (placement)
        INST_I op=addiu rt=8 rs=8 imm=-1
        >>> scanner.peek() == TOKEN_EOF
        True
    """
    if scanner.peek() == TOKEN_NEWLINE:
        scanner.advance()
        return
    elif scanner.peek() == TOKEN_EOF:
        return
    else:
        if scanner.peek() == TOKEN_IDENTIFIER and scanner.peek2() in (
            ord(":"),
            ord("="),
        ):
            _parse_optional_label()
        token: int = scanner.peek()
        if token == TOKEN_NEWLINE:
            scanner.advance()
            return
        elif token == TOKEN_EOF:
            return
        else:
            if instruction_module.kind_of(token) == opcodes.ASSEMBLER_DIRECTIVE:
                _parse_directive(scanner.advance())
            else:
                _parse_assembly_code()
            _clear_labels()
            if pseudo_op.parse_error_occurred:
                _sync_to_newline()
            elif scanner.peek() == TOKEN_NEWLINE:
                scanner.advance()
            elif scanner.peek() != TOKEN_EOF:
                _parse_error_at("Extra tokens after instruction")
                _sync_to_newline()
            else:
                pass  # at TOKEN_EOF: there is no newline to consume


def parser_initialize(source: BinaryIO | None, file_name: str | None) -> None:
    r"""Get ready to assemble source (named file_name in messages).

    Starts a new FILE tree, in the text segment, with no parse errors.

    Args:
        source: the assembly text, or None for an empty input.
        file_name: the name used in messages and in the tree.

    Example:
        >>> import io
        >>> from spimulator_py import parser
        >>> parser_initialize(io.BytesIO(b"nop\n"), "example.s")
        >>> parser.input_file_name, parser.text_directive, parser.data_directive
        ('example.s', True, False)
        >>> ast_nodes._describe(parser._current_file), parser._current_file.children
        ('FILE source=example.s', [])
    """
    global input_file_name, data_directive, text_directive, _current_file
    scanner.initialize(source)
    input_file_name = file_name
    pseudo_op.parse_errors_seen = 0
    pseudo_op.parse_error_occurred = False
    data_directive = False
    text_directive = True
    _current_file = ast_nodes.make(Kind.FILE, name=file_name)
    _current_file.column_begin = 0  # a file is not a statement: no columns


def parse_file() -> int:
    r"""Parse to the end of the input, print the requested views, and emit.

    Returns:
        int: the number of parse errors.

    Example:
        >>> import io
        >>> from spimulator_py import memory, parser, spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> parser_initialize(io.BytesIO(b"main: li $v0, 10\n syscall\n"), "example.s")
        >>> parse_file()
        0
        >>> [hex(instruction.encoding) for instruction in memory.text_segment[:2]]
        ['0x3402000a', '0xc']
        >>> hex(symbol_table.find_symbol_address("main"))
        '0x400000'
    """
    global data_directive, text_directive
    # Emit only what this call parses, starting in the segment that was
    # current when it began.  The REPL's `.` command parses one line onto the
    # tree of the file loaded last, whose nodes were emitted already; and the
    # parse moves data_directive/text_directive as it meets .data and .text, so the emit
    # pass must replay them from the start.
    already_emitted: int = len(_current_file.children) if _current_file else 0
    start_data_directive: bool = data_directive
    start_text_directive: bool = text_directive
    while scanner.peek() != TOKEN_EOF:
        pseudo_op.parse_error_occurred = False
        scanner.start_line()
        _parse_line()
    _clear_labels()
    if _current_file is not None:
        if print_ast:
            console.error(ast_nodes.format_tree(_current_file))
        if show_expansion:
            console.error(
                "".join(
                    ast_nodes.format_tree(child)
                    for child in _current_file.children
                    if child.kind == Kind.PSEUDO
                )
            )
        if print_ast_json:
            console.output(ast_nodes.format_json(_current_file))
        if not print_ast_only:
            data_directive = start_data_directive
            text_directive = start_text_directive
            emit_ast(_current_file, already_emitted)
    return pseudo_op.parse_errors_seen


# --- the emit pass --------------------------------------------------------------------


def emit_ast(file: Node, skip: int = 0) -> None:
    """Store the file's nodes after the first skip into memory, in order.

    Args:
        file: a FILE node.
        skip: how many of its children were emitted already.

    Example:
        >>> from spimulator_py import memory, spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> jr: Node = Node(Kind.INSTRUCTION_R, opcode=Tok.JR_OPCODE, source_register=31)
        >>> nop: Node = Node(Kind.INSTRUCTION_R, opcode=Tok.SLL_OPCODE)
        >>> emit_ast(Node(Kind.FILE, children=[nop, jr]), skip=1)
        >>> hex(memory.text_segment[0].encoding), memory.text_segment[1]
        ('0x3e00008', None)
    """
    for node in file.children[skip:]:
        _emit_one(node)
        if node.kind not in (Kind.LABEL_DEFINITION, Kind.DIRECTIVE_GLOBL):
            _clear_labels()
    _clear_labels()
    instruction_module.emit_source_clear()


def _emit_data_integers(node: Node, store: Callable[[int], None], width: int) -> None:
    """Store a .byte/.half/.word list, recording forward references.

    A value on a symbol with no address yet is stored as its offset alone, and
    the use is recorded so the definition can patch it.

    Args:
        node: a DATA_BYTE, DATA_HALF or DATA_WORD node.
        store: ``data.store_byte``, ``data.store_half`` or ``data.store_word``.
        width: the bytes each value takes: 1, 2 or 4.

    Example:
        >>> from spimulator_py import memory, spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> node: Node = Node(Kind.DATA_BYTE)
        >>> node.expressions = [ImmediateExpression(65), ImmediateExpression(66)]
        >>> start: int = data.current_data_location()
        >>> _emit_data_integers(node, data.store_byte, 1)
        >>> memory.read_byte(start), memory.read_byte(start + 1)
        (65, 66)
    """
    for expression in node.expressions:
        if expression.symbol is not None and not expression.symbol.is_defined():
            symbol_table.record_data_uses_symbol(
                data.current_data_location(),
                expression.symbol,
                expression.offset,
                width,
            )
            store(expression.offset)
        else:
            store(instruction_module.evaluate_immediate_expression(expression))


def _emit_one(node: Node) -> None:
    """Store one node, recording what a pseudo-op or an expanded instruction became.

    The C engine's emit_one: a pseudo-op, or a real I-type instruction the
    assembler may have to expand (a label or a wide immediate), is bracketed by
    ``expansion_begin`` and ``expansion_end``, so the teaching mode can name
    the line each stored instruction came from.

    Example:
        >>> from spimulator_py import memory, spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> pseudo: Node = Node(Kind.PSEUDO, mnemonic="nop")
        >>> pseudo.children = [Node(Kind.INSTRUCTION_R, opcode=Tok.SLL_OPCODE)]
        >>> _emit_one(pseudo)
        >>> memory.text_segment[0].expansion_of
        'nop'
    """
    match node.kind:
        case Kind.PSEUDO:
            instruction_module.expansion_begin(node.mnemonic or "", True)
            _emit_node(node)
            instruction_module.expansion_end()
        case Kind.INSTRUCTION_I:
            instruction_module.expansion_begin(opcodes.name_of(node.opcode), False)
            _emit_node(node)
            instruction_module.expansion_end()
        case _:
            _emit_node(node)


def _emit_node(node: Node) -> None:
    """Store one node: the action the C engine's emit_node takes for its kind.

    A PSEUDO node's children are stored in order.

    Raises:
        AssertionError: the node is a FILE, or an I- or J-type node without an
            immediate.

    Example:
        >>> from spimulator_py import memory, parser, spim_utils
        >>> spim_utils.initialize_world(None, False)
        >>> _emit_one(Node(Kind.DIRECTIVE_DATA))
        >>> parser.data_directive
        True
        >>> start: int = data.current_data_location()
        >>> _emit_one(Node(Kind.DATA_WORD, expressions=[ImmediateExpression(7)]))
        >>> memory.read_word(start), data.current_data_location() - start
        (7, 4)
        >>> parser_initialize(None, None)
    """
    global data_directive, text_directive, _auto_align
    scanner.line_no = node.source_line
    instruction_module.emit_source_set(node.source_text)
    match node.kind:
        case Kind.DIRECTIVE_TEXT | Kind.DIRECTIVE_KTEXT:
            instruction_module.user_kernel_text_segment(
                node.kind == Kind.DIRECTIVE_KTEXT
            )
            data_directive = False
            text_directive = True
            if node.has_start_address:
                instruction_module.set_text_location(node.start_address)
        case Kind.DIRECTIVE_DATA | Kind.DIRECTIVE_KDATA:
            data.user_kernel_data_segment(node.kind == Kind.DIRECTIVE_KDATA)
            data_directive = True
            text_directive = False
            data.enable_data_alignment()
            _auto_align = True
            if node.has_start_address:
                data.set_data_location(node.start_address)
        case Kind.DIRECTIVE_ALIGN:
            if node.number == 0:
                _auto_align = False
            if text_directive:
                instruction_module.align_text(node.number)
            else:
                data.align_data(node.number)
        case Kind.DIRECTIVE_SPACE:
            data.increment_data_location(node.number)
        case Kind.DIRECTIVE_GLOBL:
            symbol_table.make_label_global(node.name or "")
        case Kind.DIRECTIVE_EXTERN | Kind.DIRECTIVE_COMM:
            name: str = node.name or ""
            if node.kind == Kind.DIRECTIVE_EXTERN:
                symbol_table.make_label_global(name)
            else:
                data.align_data(2)
            if not symbol_table.lookup_label(name).is_defined():
                symbol_table.record_label(name, data.current_data_location(), True)
            data.increment_data_location(node.number)
        case Kind.DATA_BYTE:
            _emit_data_integers(node, data.store_byte, 1)
        case Kind.DATA_HALF | Kind.DATA_WORD | Kind.DATA_FLOAT | Kind.DATA_DOUBLE:
            alignment: int = {
                Kind.DATA_HALF: 1,
                Kind.DATA_WORD: 2,
                Kind.DATA_FLOAT: 2,
                Kind.DATA_DOUBLE: 3,
            }[node.kind]
            _align_labels_to(alignment)
            if data_directive:
                data.set_data_alignment(alignment)
            if node.kind == Kind.DATA_HALF:
                _emit_data_integers(node, data.store_half, 2)
            elif node.kind == Kind.DATA_WORD:
                _emit_data_integers(node, data.store_word, 4)
            else:
                store_floating_point: Callable[[float], None] = (
                    data.store_float
                    if node.kind == Kind.DATA_FLOAT
                    else data.store_double
                )
                for value in node.doubles:
                    store_floating_point(value)
        case Kind.DATA_STRING:
            if not text_directive:
                data.store_string(node.string, node.null_terminate)
        case Kind.LABEL_DEFINITION:
            if node.is_constant:
                symbol_table.record_constant(
                    node.name or "",
                    machine.u32(node.number),
                )
            else:
                address: int = (
                    instruction_module.current_text_location()
                    if text_directive
                    else data.current_data_location()
                )
                _this_line_labels.insert(
                    0,
                    symbol_table.record_label(node.name or "", address, False),
                )
        case Kind.INSTRUCTION_R:
            instruction_module.r_type(
                node.opcode,
                node.destination_register,
                node.source_register,
                node.target_register,
            )
        case Kind.INSTRUCTION_R_SHIFT:
            instruction_module.r_shift_amount_type(
                node.opcode,
                node.destination_register,
                node.target_register,
                node.shift_amount,
            )
        case Kind.INSTRUCTION_I:
            if node.immediate is None:
                raise AssertionError("_emit_one: node.imm is None")
            instruction_module.i_type(
                node.opcode,
                node.target_register,
                node.source_register,
                node.immediate.copy(),
            )
        case Kind.INSTRUCTION_J:
            if node.immediate is None:
                raise AssertionError("_emit_one: node.imm is None")
            instruction_module.j_type(node.opcode, node.immediate.copy())
        case Kind.INSTRUCTION_FLOATING_POINT_R:
            instruction_module.r_coprocessor_type(
                node.opcode,
                node.floating_point_destination,
                node.floating_point_source,
                node.floating_point_target,
            )
        case Kind.INSTRUCTION_FLOATING_POINT_COMPARE:
            instruction_module.r_condition_type(
                node.opcode,
                node.floating_point_source,
                node.floating_point_target,
                node.condition_code,
            )
        case Kind.PSEUDO:
            for child in node.children:
                _emit_one(child)
                if child.kind not in (Kind.LABEL_DEFINITION, Kind.DIRECTIVE_GLOBL):
                    _clear_labels()
        case Kind.FILE:
            raise AssertionError(
                "_emit_one: a FILE node is never a child; emit_ast walks its children"
            )
        case _:
            assert_never(node.kind)
