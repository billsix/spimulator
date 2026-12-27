"""Teaching mode: an instruction written as C (the C engine's explain-c.c).

The learner knows a little C, so every narrated step shows the instruction as
a C statement, with registers as variables.  A statement is a mnemonic and its
operands, either parsed from the line the student wrote or rebuilt from a real
instruction's fields; :data:`_FORMS` gives each mnemonic its C shape.  The
table is written by hand, as in C: it is keyed by mnemonic and operand count
and includes pseudo-instructions, which include/opcodes.tsv does not list.

C writes into fixed-size buffers with ``snprintf``, which cuts a string that
does not fit; :func:`fit` cuts the same way, where a buffer could overflow.

Example:
    >>> statement: Statement | None
    >>> shown: str
    >>> statement, shown = parse_statement("loop:  addi $t0, $t0, -8  # down")
    >>> shown, render_c(statement, 0, 0) if statement else None
    ('addi $t0, $t0, -8', 't0 = t0 - 8;')
"""

import enum
from dataclasses import dataclass, field

from . import explain_source
from .registers import INTEGER_REGISTER_NAMES

OPERAND_TEXT_SIZE: int = 64
OPERAND_MAX: int = 4
MNEMONIC_SIZE: int = 16


def fit(text: str, size: int) -> str:
    """Text as C's ``snprintf`` leaves it in a buffer of size bytes.

    Example:
        >>> fit("abcdef", 4), fit("ab", 4)
        ('abc', 'ab')
    """
    return text[: size - 1]


class OperandKind(enum.Enum):
    """What an operand is (C ``operand_kind``)."""

    REGISTER = enum.auto()  # $t0
    NUMBER = enum.auto()  # 10, 0x1f, 'a'
    MEMORY = enum.auto()  # -8($fp), ($t0), label($t0)
    LABEL = enum.auto()  # a name, or name+constant; also anything else


@dataclass
class Operand:
    """One operand (C ``operand``).

    Attributes:
        kind: what it is.
        text: as written, without spaces.
        register_number: REGISTER: the register; MEMORY: the base; else -1.
        number: NUMBER: its value; MEMORY: the offset.
        label: MEMORY: the label before ``(``, or "".
    """

    kind: OperandKind = OperandKind.LABEL
    text: str = ""
    register_number: int = -1
    number: int = 0
    label: str = ""


@dataclass
class Statement:
    """One instruction as its mnemonic and operands (C ``statement``).

    Attributes:
        mnemonic: the mnemonic.
        operands: at most OPERAND_MAX operands.
    """

    mnemonic: str = ""
    operands: list[Operand] = field(default_factory=list)

    @property
    def count(self) -> int:
        """The number of operands."""
        return len(self.operands)

    def operand(self, index: int) -> Operand:
        """Operand index, or a zeroed one past the last (C's zeroed array).

        C clears the step's facts before filling them, so an operand past the
        count reads as register 0 with no text.

        Example:
            >>> Statement("nop").operand(2)
            Operand(kind=<OperandKind.REGISTER: 1>, text='', register_number=0, number=0, label='')
        """
        if index < len(self.operands):
            return self.operands[index]
        return Operand(OperandKind.REGISTER, "", 0)


class StatementKind(enum.Enum):
    """What kind of step a statement is, for the outcome sentence."""

    PLAIN = enum.auto()  # computes or copies; falls through
    STORE = enum.auto()  # writes memory
    BRANCH = enum.auto()  # a conditional branch
    GOTO = enum.auto()  # an unconditional branch or jump to a label
    CALL = enum.auto()  # jal, bal, jalr
    RETURN = enum.auto()  # jr
    SYSCALL = enum.auto()  # syscall
    UNKNOWN = enum.auto()  # no C rendering


class _Shape(enum.Enum):
    """The C a mnemonic becomes."""

    BINARY = enum.auto()  # d = a OP b;
    NOR = enum.auto()  # d = ~(a | b);
    COMPARE = enum.auto()  # d = (a OP b);
    COPY = enum.auto()  # d = a;
    UNARY = enum.auto()  # d = OPa;
    ABSOLUTE = enum.auto()  # d = abs(a);
    LOAD_UPPER = enum.auto()  # d = a << 16;
    LOAD = enum.auto()  # d = memory;
    STORE = enum.auto()  # memory = a;
    BRANCH_TWO = enum.auto()  # if (a OP b) goto label;
    BRANCH_ZERO = enum.auto()  # if (a OP 0) goto label;
    GOTO = enum.auto()  # goto label;
    CALL = enum.auto()  # label();
    JUMP_REGISTER = enum.auto()  # return;  or  goto *a;
    CALL_REGISTER = enum.auto()  # (*a)();
    MULTIPLY = enum.auto()  # lo = a * b;
    DIVIDE = enum.auto()  # lo = a / b; hi = a % b;
    FROM_HIGH_LOW = enum.auto()  # d = hi;
    TO_HIGH_LOW = enum.auto()  # hi = a;
    NOTHING = enum.auto()  # ;


@dataclass(frozen=True)
class _Form:
    """The C shape of one mnemonic with one operand count (C ``c_form``).

    Attributes:
        mnemonic: the mnemonic.
        operand_count: how many operands it is written with.
        shape: the C it becomes.
        operator_text: the C operator, or the hi/lo name.
        type: LOAD/STORE: the C type of the memory.
        is_unsigned: the operands are compared or shifted unsigned.
    """

    mnemonic: str
    operand_count: int
    shape: _Shape
    operator_text: str = ""
    type: str | None = None
    is_unsigned: bool = False


_FORMS: list[_Form] = [
    _Form("add", 3, _Shape.BINARY, "+"),
    _Form("addu", 3, _Shape.BINARY, "+"),
    _Form("addi", 3, _Shape.BINARY, "+"),
    _Form("addiu", 3, _Shape.BINARY, "+"),
    _Form("sub", 3, _Shape.BINARY, "-"),
    _Form("subu", 3, _Shape.BINARY, "-"),
    _Form("and", 3, _Shape.BINARY, "&"),
    _Form("andi", 3, _Shape.BINARY, "&"),
    _Form("or", 3, _Shape.BINARY, "|"),
    _Form("ori", 3, _Shape.BINARY, "|"),
    _Form("xor", 3, _Shape.BINARY, "^"),
    _Form("xori", 3, _Shape.BINARY, "^"),
    _Form("sll", 3, _Shape.BINARY, "<<"),
    _Form("sllv", 3, _Shape.BINARY, "<<"),
    _Form("sra", 3, _Shape.BINARY, ">>"),
    _Form("srav", 3, _Shape.BINARY, ">>"),
    _Form("srl", 3, _Shape.BINARY, ">>", is_unsigned=True),
    _Form("srlv", 3, _Shape.BINARY, ">>", is_unsigned=True),
    _Form("mul", 3, _Shape.BINARY, "*"),
    _Form("div", 3, _Shape.BINARY, "/"),
    _Form("divu", 3, _Shape.BINARY, "/", is_unsigned=True),
    _Form("rem", 3, _Shape.BINARY, "%"),
    _Form("remu", 3, _Shape.BINARY, "%", is_unsigned=True),
    _Form("nor", 3, _Shape.NOR),
    _Form("slt", 3, _Shape.COMPARE, "<"),
    _Form("slti", 3, _Shape.COMPARE, "<"),
    _Form("sltu", 3, _Shape.COMPARE, "<", is_unsigned=True),
    _Form("sltiu", 3, _Shape.COMPARE, "<", is_unsigned=True),
    _Form("seq", 3, _Shape.COMPARE, "=="),
    _Form("sne", 3, _Shape.COMPARE, "!="),
    _Form("sge", 3, _Shape.COMPARE, ">="),
    _Form("sgeu", 3, _Shape.COMPARE, ">=", is_unsigned=True),
    _Form("sgt", 3, _Shape.COMPARE, ">"),
    _Form("sgtu", 3, _Shape.COMPARE, ">", is_unsigned=True),
    _Form("sle", 3, _Shape.COMPARE, "<="),
    _Form("sleu", 3, _Shape.COMPARE, "<=", is_unsigned=True),
    _Form("li", 2, _Shape.COPY),
    _Form("la", 2, _Shape.COPY),
    _Form("move", 2, _Shape.COPY),
    _Form("neg", 2, _Shape.UNARY, "-"),
    _Form("negu", 2, _Shape.UNARY, "-"),
    _Form("not", 2, _Shape.UNARY, "~"),
    _Form("abs", 2, _Shape.ABSOLUTE),
    _Form("lui", 2, _Shape.LOAD_UPPER),
    _Form("lw", 2, _Shape.LOAD, type="int32_t"),
    _Form("lh", 2, _Shape.LOAD, type="int16_t"),
    _Form("lhu", 2, _Shape.LOAD, type="uint16_t"),
    _Form("lb", 2, _Shape.LOAD, type="int8_t"),
    _Form("lbu", 2, _Shape.LOAD, type="uint8_t"),
    _Form("sw", 2, _Shape.STORE, type="int32_t"),
    _Form("sh", 2, _Shape.STORE, type="int16_t"),
    _Form("sb", 2, _Shape.STORE, type="int8_t"),
    _Form("beq", 3, _Shape.BRANCH_TWO, "=="),
    _Form("bne", 3, _Shape.BRANCH_TWO, "!="),
    _Form("blt", 3, _Shape.BRANCH_TWO, "<"),
    _Form("bltu", 3, _Shape.BRANCH_TWO, "<", is_unsigned=True),
    _Form("ble", 3, _Shape.BRANCH_TWO, "<="),
    _Form("bleu", 3, _Shape.BRANCH_TWO, "<=", is_unsigned=True),
    _Form("bgt", 3, _Shape.BRANCH_TWO, ">"),
    _Form("bgtu", 3, _Shape.BRANCH_TWO, ">", is_unsigned=True),
    _Form("bge", 3, _Shape.BRANCH_TWO, ">="),
    _Form("bgeu", 3, _Shape.BRANCH_TWO, ">=", is_unsigned=True),
    _Form("beqz", 2, _Shape.BRANCH_ZERO, "=="),
    _Form("bnez", 2, _Shape.BRANCH_ZERO, "!="),
    _Form("bltz", 2, _Shape.BRANCH_ZERO, "<"),
    _Form("blez", 2, _Shape.BRANCH_ZERO, "<="),
    _Form("bgtz", 2, _Shape.BRANCH_ZERO, ">"),
    _Form("bgez", 2, _Shape.BRANCH_ZERO, ">="),
    _Form("b", 1, _Shape.GOTO),
    _Form("j", 1, _Shape.GOTO),
    _Form("jal", 1, _Shape.CALL),
    _Form("bal", 1, _Shape.CALL),
    _Form("jr", 1, _Shape.JUMP_REGISTER),
    _Form("jr.hb", 1, _Shape.JUMP_REGISTER),
    _Form("jalr", 1, _Shape.CALL_REGISTER),
    _Form("jalr", 2, _Shape.CALL_REGISTER),
    _Form("jalr.hb", 1, _Shape.CALL_REGISTER),
    _Form("jalr.hb", 2, _Shape.CALL_REGISTER),
    _Form("mult", 2, _Shape.MULTIPLY),
    _Form("multu", 2, _Shape.MULTIPLY, is_unsigned=True),
    _Form("div", 2, _Shape.DIVIDE),
    _Form("divu", 2, _Shape.DIVIDE, is_unsigned=True),
    _Form("mfhi", 1, _Shape.FROM_HIGH_LOW, "hi"),
    _Form("mflo", 1, _Shape.FROM_HIGH_LOW, "lo"),
    _Form("mthi", 1, _Shape.TO_HIGH_LOW, "hi"),
    _Form("mtlo", 1, _Shape.TO_HIGH_LOW, "lo"),
    _Form("nop", 0, _Shape.NOTHING),
]

_FORM_BY_KEY: dict[tuple[str, int], _Form] = {}
for _each in _FORMS:
    _FORM_BY_KEY.setdefault((_each.mnemonic, _each.operand_count), _each)

# The C type of the memory a load or store names: the last row with a type wins,
# as C's search keeps overwriting.
_MEMORY_TYPE: dict[str, str] = {
    form.mnemonic: form.type for form in _FORMS if form.type is not None
}


def _find_form(statement: Statement) -> _Form | None:
    """The form of statement's mnemonic and operand count, or None."""
    return _FORM_BY_KEY.get((statement.mnemonic, statement.count))


def register_name(number: int) -> str:
    """The ``$``-less name of integer register number ("zero" for register 0).

    Example:
        >>> register_name(0), register_name(29)
        ('zero', 'sp')
    """
    return "zero" if number == 0 else INTEGER_REGISTER_NAMES[number]


def _register_number_of(name: str) -> int:
    """The number of the integer register name (without its ``$``), or -1.

    Example:
        >>> _register_number_of("t0"), _register_number_of("31"), _register_number_of("f2")
        (8, 31, -1)
    """
    if name[:1].isdigit():
        if not name.isascii() or not name.isdigit():
            return -1
        number: int = int(name)
        return number if number < 32 else -1
    elif name == "zero":
        return 0
    elif name == "s8":
        return 30
    elif name in INTEGER_REGISTER_NAMES:
        return INTEGER_REGISTER_NAMES.index(name)
    else:
        return -1


def _character_at(text: str, index: int) -> str:
    r"""Text[index], or "\0" past the end (C's terminating null)."""
    return text[index] if index < len(text) else "\0"


def _strtoll(token: str) -> int | None:
    """C ``strtoll(token, &end, 0)`` that must use the whole token, or None.

    The base is 16 after ``0x``, 8 after a leading ``0``, else 10; the value
    saturates at the 64-bit limits.

    Example:
        >>> _strtoll("0x1f"), _strtoll("-010"), _strtoll("12a"), _strtoll("0x")
        (31, -8, None, None)
    """
    text: str = token.lstrip(" \t\n\v\f\r")
    negative: bool = text[:1] == "-"
    if text[:1] in "+-" and text:
        text = text[1:]
    base: int = 10
    digits: str = text
    if (
        text[:2] in ("0x", "0X")
        and text[2:3] != ""
        and text[2] in "0123456789abcdefABCDEF"
    ):
        base, digits = 16, text[2:]
    elif text[:1] == "0":
        base = 8
    allowed: str = "0123456789abcdefABCDEF"[: base + (6 if base == 16 else 0)]
    if digits == "" or any(character not in allowed for character in digits):
        return None
    value: int = int(digits, base)
    value = -value if negative else value
    return max(-(2**63), min(2**63 - 1, value))


def _parse_number(token: str) -> int | None:
    r"""The value of a whole number or a character constant, or None.

    Example:
        >>> _parse_number("'a'"), _parse_number("'\\n'"), _parse_number("0xffffffff")
        (97, 10, -1)
        >>> _parse_number(""), _parse_number("label")
        (None, None)
    """
    if token[:1] == "'" and _character_at(token, 1) != "\0":
        if token[1] == "\\":
            escaped: str = _character_at(token, 2)
            match escaped:
                case "n":
                    return 10
                case "t":
                    return 9
                case "0":
                    return 0
                case _:
                    # Any other escaped character stands for itself.
                    return ord(escaped)
        else:
            return ord(token[1])
    elif token == "":
        return None
    else:
        # Wide enough for 0xffffffff, which a 32-bit register holds.
        number: int | None = _strtoll(token)
        if number is None:
            return None
        number &= 0xFFFFFFFF
        return number - (1 << 32) if number & 0x80000000 else number


def _classify_operand(token: str) -> Operand:
    """The operand token, written without spaces, stands for.

    Example:
        >>> _classify_operand("-8($fp)")
        Operand(kind=<OperandKind.MEMORY: 3>, text='-8($fp)', register_number=30, number=-8, label='')
        >>> _classify_operand("$f2").kind, _classify_operand("x+4").kind
        (<OperandKind.LABEL: 4>, <OperandKind.LABEL: 4>)
    """
    out: Operand = Operand(text=fit(token, OPERAND_TEXT_SIZE))
    parenthesis: int = token.find("(")
    number: int | None
    if parenthesis >= 0:
        inside: str = fit(token[parenthesis + 1 :], OPERAND_TEXT_SIZE)
        close: int = inside.find(")")
        if close >= 0:
            inside = inside[:close]
        base: int = _register_number_of(inside[1:]) if inside[:1] == "$" else -1
        if base >= 0:
            out.kind = OperandKind.MEMORY
            out.register_number = base
            before: str = fit(token[:parenthesis], OPERAND_TEXT_SIZE)
            if before != "":
                number = _parse_number(before)
                if number is None:
                    out.label = before
                else:
                    out.number = number
        else:
            pass  # not base + offset addressing: leave it a label
    elif token[:1] == "$":
        register: int = _register_number_of(token[1:])
        if register >= 0:
            out.kind = OperandKind.REGISTER
            out.register_number = register
        else:
            pass  # a floating-point or coprocessor register: no C rendering
    else:
        number = _parse_number(token)
        if number is not None:
            out.kind = OperandKind.NUMBER
            out.number = number
        else:
            pass  # a label, or label+constant
    return out


def _is_label_character(character: str) -> bool:
    """True for a character a label may hold (C ``isalnum`` or ``_.$``)."""
    return (character.isascii() and character.isalnum()) or character in "_.$"


def parse_statement(text: str) -> tuple[Statement | None, str]:
    r"""Parse the instruction on a source line.

    The line's labels and trailing comment are dropped.

    Args:
        text: the line, without its "N: " line number prefix.

    Returns:
        tuple[Statement | None, str]: the statement (None for a line with no
        instruction) and the instruction as written, single-spaced.

    Example:
        >>> parse_statement("\tlw $t0,  -8( $fp )")[1]
        'lw $t0, -8($fp)'
        >>> parse_statement("main:   # nothing")
        (None, '')
    """
    shown_size: int = 160
    at: int = 0
    # Step over the labels defined on the line.
    while True:
        while _character_at(text, at) in " \t" and at < len(text):
            at += 1
        stop: int = at
        while stop < len(text) and _is_label_character(text[stop]):
            stop += 1
        if stop > at and _character_at(text, stop) == ":":
            at = stop + 1
        else:
            break

    # The mnemonic.
    length: int = 0
    while at + length < len(text) and text[at + length] not in " \t\n\v\f\r#":
        length += 1
    if length == 0 or length >= MNEMONIC_SIZE:
        return None, ""
    statement: Statement = Statement(text[at : at + length])
    at += length
    shown: str = statement.mnemonic
    shown_length: int = len(shown)

    # The operands: separated by commas or spaces, outside parentheses and
    # quotes; a `#` outside quotes starts the comment.
    while statement.count < OPERAND_MAX:
        while at < len(text) and text[at] in " \t,\r":
            at += 1
        if at >= len(text) or text[at] in "#\n":
            break
        token: str = ""
        depth: int = 0
        quoted: bool = False
        while at < len(text) and text[at] not in "\n\r":
            character: str = text[at]
            if character == "'":
                quoted = not quoted
            if not quoted and (
                character == "#" or (depth == 0 and character in ", \t")
            ):
                break
            if not quoted and character == "(":
                depth += 1
            elif not quoted and character == ")":
                depth -= 1
            else:
                pass  # any other character changes no state
            if (quoted or character not in " \t") and len(
                token
            ) + 1 < OPERAND_TEXT_SIZE:
                token += character
            at += 1
        statement.operands.append(_classify_operand(token))
        if shown_length < shown_size:
            piece: str = (" " if statement.count == 1 else ", ") + token
            shown += piece
            shown_length += len(piece)
    return statement, fit(shown, shown_size)


def statement_kind(statement: Statement) -> StatementKind:
    """The kind of statement, by its mnemonic and operand count.

    Example:
        >>> statement_kind(Statement("syscall")), statement_kind(Statement("nop"))
        (<StatementKind.SYSCALL: 7>, <StatementKind.PLAIN: 1>)
    """
    if statement.mnemonic == "syscall":
        return StatementKind.SYSCALL
    form: _Form | None = _find_form(statement)
    if form is None:
        return StatementKind.UNKNOWN
    match form.shape:
        case _Shape.STORE:
            return StatementKind.STORE
        case _Shape.BRANCH_TWO | _Shape.BRANCH_ZERO:
            return StatementKind.BRANCH
        case _Shape.GOTO:
            return StatementKind.GOTO
        case _Shape.CALL | _Shape.CALL_REGISTER:
            return StatementKind.CALL
        case _Shape.JUMP_REGISTER:
            return StatementKind.RETURN
        case _:
            return StatementKind.PLAIN


def _c_value(operand: Operand) -> str:
    """Operand as a C value: a register is a variable named without its ``$``.

    Register 0 is the constant 0.
    """
    if operand.kind == OperandKind.REGISTER:
        return (
            "0"
            if operand.register_number == 0
            else INTEGER_REGISTER_NAMES[operand.register_number]
        )
    return operand.text


def render_memory(mnemonic: str, operand: Operand, file: int, line: int) -> str:
    """Operand, the memory operand of a load or store, as a C lvalue.

    Args:
        mnemonic: the load or store.
        operand: its memory operand.
        file: the source file, for the SYMBOL TABLE's variable names.
        line: the source line.

    Returns:
        str: the SYMBOL TABLE's variable when it has one, else a pointer
        expression.

    Example:
        >>> explain_source.reset()
        >>> render_memory("lh", _classify_operand("-6($fp)"), 0, 0)
        '*(int16_t *)(fp - 6)'
        >>> render_memory("lw", _classify_operand("table+8"), 0, 0)
        '*(int32_t *)((char *)&table + 8)'
    """
    variable: str | None = explain_source.variable(file, line, operand.text)
    memory_type: str = _MEMORY_TYPE.get(mnemonic, "int32_t")
    if variable is not None:
        return variable
    elif operand.kind != OperandKind.MEMORY:
        # A data label names the variable there; with a constant added it is
        # that many bytes past the label.
        plus: int = operand.text.find("+")
        if plus < 0:
            return operand.text
        return (
            f"*({memory_type} *)((char *)&{operand.text[:plus]} + "
            f"{operand.text[plus + 1 :]})"
        )
    elif operand.label != "":
        return (
            f"*({memory_type} *)((char *)&{operand.label} + "
            f"{INTEGER_REGISTER_NAMES[operand.register_number]})"
        )
    elif operand.number == 0:
        return f"*({memory_type} *){INTEGER_REGISTER_NAMES[operand.register_number]}"
    else:
        sign: str = "-" if operand.number < 0 else "+"
        return (
            f"*({memory_type} *)({INTEGER_REGISTER_NAMES[operand.register_number]} "
            f"{sign} {abs(operand.number)})"
        )


def render_c(statement: Statement, file: int, line: int) -> str | None:
    """Statement as a C statement, or None when its mnemonic has none.

    Args:
        statement: the statement.
        file: the source file, for the SYMBOL TABLE's variable names.
        line: the source line.

    Returns:
        str | None: the C, cut to C's 160-byte buffer.

    Example:
        >>> render_c(parse_statement("bgeu $t0, $t1, done")[0], 0, 0)
        'if ((uint32_t)t0 >= (uint32_t)t1) goto done;'
        >>> render_c(parse_statement("div $t0, $t1")[0], 0, 0)
        'lo = t0 / t1; hi = t0 % t1;'
    """
    form: _Form | None = _find_form(statement)
    if form is None:
        return None
    first: str = _c_value(statement.operands[0]) if statement.count > 0 else ""
    second: str = _c_value(statement.operands[1]) if statement.count > 1 else ""
    third: str = _c_value(statement.operands[2]) if statement.count > 2 else ""
    cast: str = "(uint32_t)" if form.is_unsigned else ""
    operator: str = form.operator_text
    out: str
    match form.shape:
        case _Shape.BINARY:
            right: Operand = statement.operand(2)
            # `a + -8` reads better as `a - 8`.
            if (
                operator == "+"
                and right.kind == OperandKind.NUMBER
                and right.number < 0
            ):
                out = f"{first} = {second} - {-right.number};"
            else:
                out = f"{first} = {cast}{second} {operator} {third};"
        case _Shape.NOR:
            out = f"{first} = ~({second} | {third});"
        case _Shape.COMPARE:
            out = f"{first} = ({cast}{second} {operator} {cast}{third});"
        case _Shape.COPY:
            out = f"{first} = {second};"
        case _Shape.UNARY:
            out = f"{first} = {operator}{second};"
        case _Shape.ABSOLUTE:
            out = f"{first} = abs({second});"
        case _Shape.LOAD_UPPER:
            out = f"{first} = {second} << 16;"
        case _Shape.LOAD:
            memory: str = fit(
                render_memory(statement.mnemonic, statement.operand(1), file, line),
                2 * OPERAND_TEXT_SIZE,
            )
            out = f"{first} = {memory};"
        case _Shape.STORE:
            stored: str = fit(
                render_memory(statement.mnemonic, statement.operand(1), file, line),
                2 * OPERAND_TEXT_SIZE,
            )
            out = f"{stored} = {first};"
        case _Shape.BRANCH_TWO:
            out = f"if ({cast}{first} {operator} {cast}{second}) goto {third};"
        case _Shape.BRANCH_ZERO:
            out = f"if ({first} {operator} 0) goto {second};"
        case _Shape.GOTO:
            out = f"goto {first};"
        case _Shape.CALL:
            out = f"{first}();"
        case _Shape.JUMP_REGISTER:
            target: Operand = statement.operand(0)
            if target.kind == OperandKind.REGISTER and target.register_number == 31:
                out = "return;"
            else:
                out = f"goto *{first};"
        case _Shape.CALL_REGISTER:
            # With two operands the first is where the return address goes.
            out = f"(*{second if statement.count == 2 else first})();"
        case _Shape.MULTIPLY:
            out = f"lo = {cast}{first} * {cast}{second};"
        case _Shape.DIVIDE:
            out = (
                f"lo = {cast}{first} / {cast}{second}; "
                f"hi = {cast}{first} % {cast}{second};"
            )
        case _Shape.FROM_HIGH_LOW:
            out = f"{first} = {operator};"
        case _Shape.TO_HIGH_LOW:
            out = f"{operator} = {first};"
        case _Shape.NOTHING:
            out = ";"
        case _:
            raise AssertionError(f"render_c: unknown shape {form.shape}")
    return fit(out, 160)


def _operand_value(operand: Operand, registers: list[int]) -> int | None:
    """Operand's value when it is known: a register's, or a number's own."""
    match operand.kind:
        case OperandKind.REGISTER:
            return (
                0
                if operand.register_number == 0
                else registers[operand.register_number]
            )
        case OperandKind.NUMBER:
            return operand.number
        case OperandKind.MEMORY | OperandKind.LABEL:
            return None
        case _:
            raise AssertionError(f"_operand_value: unknown operand kind {operand.kind}")


def _value_text(operand: Operand, value: int, is_unsigned: bool, named: bool) -> str:
    """Operand with its value: "3", or "t0 (3)" when named and a register.

    Example:
        >>> _value_text(_classify_operand("$t0"), 3, False, True)
        't0 (3)'
        >>> _value_text(_classify_operand("$t0"), -1, True, False)
        '0xffffffff'
        >>> _value_text(_classify_operand("$t0"), 65535, True, False)
        '65535'
        >>> _value_text(_classify_operand("$t0"), -1, False, False)
        '-1'
        >>> _value_text(_classify_operand("$t0"), -40000, False, False)
        '0xffff63c0'
    """
    number: str
    # A value too large to be a count is an address or a bit pattern.  An
    # unsigned value is measured as unsigned, so -1 is 0xffffffff there.
    is_count: bool = (
        value & 0xFFFFFFFF <= 65535 if is_unsigned else -32768 <= value <= 65535
    )
    if not is_count:
        number = f"0x{value & 0xFFFFFFFF:08x}"
    elif is_unsigned:
        number = str(value & 0xFFFFFFFF)
    else:
        number = str(value)
    if named and operand.kind == OperandKind.REGISTER and operand.register_number != 0:
        return f"{INTEGER_REGISTER_NAMES[operand.register_number]} ({number})"
    return number


def branch_condition(
    statement: Statement,
    registers: list[int],
    named: bool,
) -> tuple[str, bool] | None:
    """A branch's condition with values in place of names, and whether it holds.

    Args:
        statement: the branch.
        registers: the register values to read.
        named: write "t0 (3)" rather than "3".

    Returns:
        tuple[str, bool] | None: ("3 > 10", False), or None when the statement
        is not a conditional branch or an operand's value is unknown.

    Example:
        >>> registers: list[int] = [0] * 32
        >>> registers[8] = 3
        >>> branch_condition(parse_statement("bgt $t0, 10, done")[0], registers, True)
        ('t0 (3) > 10', False)
    """
    form: _Form | None = _find_form(statement)
    if form is None or form.shape not in (_Shape.BRANCH_TWO, _Shape.BRANCH_ZERO):
        return None
    left: int | None = _operand_value(statement.operand(0), registers)
    right: int | None = (
        _operand_value(statement.operand(1), registers)
        if form.shape == _Shape.BRANCH_TWO
        else 0
    )
    if left is None or right is None:
        return None
    # Compared as 64-bit numbers so one comparison serves both signs.
    a: int = left & 0xFFFFFFFF if form.is_unsigned else left
    b: int = right & 0xFFFFFFFF if form.is_unsigned else right
    holds: bool
    match form.operator_text:
        case "==":
            holds = a == b
        case "!=":
            holds = a != b
        case "<":
            holds = a < b
        case "<=":
            holds = a <= b
        case ">":
            holds = a > b
        case ">=":
            holds = a >= b
        case _:
            raise AssertionError(
                f"branch_condition: unknown operator {form.operator_text}"
            )
    left_text: str = fit(
        _value_text(statement.operand(0), left, form.is_unsigned, named),
        OPERAND_TEXT_SIZE,
    )
    if form.shape == _Shape.BRANCH_TWO:
        right_text: str = fit(
            _value_text(statement.operand(1), right, form.is_unsigned, named),
            OPERAND_TEXT_SIZE,
        )
        return f"{left_text} {form.operator_text} {right_text}", holds
    return f"{left_text} {form.operator_text} 0", holds


def statement_target(statement: Statement) -> str | None:
    """The label a branch, goto or call statement names, or None.

    Example:
        >>> statement_target(parse_statement("beqz $t0, done")[0])
        'done'
    """
    form: _Form | None = _find_form(statement)
    if form is None:
        return None
    match form.shape:
        case _Shape.BRANCH_TWO:
            return statement.operand(2).text
        case _Shape.BRANCH_ZERO:
            return statement.operand(1).text
        case _Shape.GOTO | _Shape.CALL:
            return statement.operand(0).text
        case _:
            return None
