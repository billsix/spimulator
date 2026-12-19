"""The abstract syntax tree the parser builds, and its printers (ast.c).

The parser turns a file into a tree of :class:`Node` s: one per instruction,
directive and label, with a pseudo-instruction (``li``, ``bge``, ...) as a
``PSEUDO`` node whose children are the real instructions it expands to.
``parser.emit_ast`` then walks the tree and stores each node into memory.

Three teaching views print the tree: ``-print-ast`` (indented text),
``-print-ast-json`` (one JSON line) and ``-show-expansion`` (just the
pseudo-instructions).  Their output matches the C engine byte for byte: the
text dumps name each instruction's mnemonic (``op=addu``), the JSON dump its
opcode token number.

Like the C ``ast_node`` (a tagged union), one class holds every kind's
fields; each kind uses only some of them.

Example:
    ``move $t0, $t1`` as a tree: a PSEUDO node over the ``addu`` it becomes.

    >>> addu: Node = Node(
    ...     Kind.INSTRUCTION_R,
    ...     opcode=opcodes.TOKEN["ADDU_OPCODE"],
    ...     destination_register=8,
    ...     target_register=9,
    ... )
    >>> move: Node = Node(Kind.PSEUDO, source_line=3, mnemonic="move", children=[addu])
    >>> print(format_tree(move), end="")
    [line 3, col 0-0] PSEUDO mnemonic=move
      [line 0, col 0-0] INST_R op=addu rd=8 rs=0 rt=9
"""

from dataclasses import dataclass, field
from enum import Enum, auto
from typing import Any, assert_never

from . import opcodes, scanner
from .cformat import c_format
from .inst import ImmediateExpression


class Kind(Enum):
    """The kinds of node.

    Six instruction shapes, a pseudo-instruction, the data directives, the
    other directives, a label definition, and the file.

    Example:
        >>> Kind.PSEUDO.name, len(Kind)
        ('PSEUDO', 24)
    """

    INSTRUCTION_R = auto()
    INSTRUCTION_R_SHIFT = auto()
    INSTRUCTION_I = auto()
    INSTRUCTION_J = auto()
    INSTRUCTION_FLOATING_POINT_R = auto()
    INSTRUCTION_FLOATING_POINT_COMPARE = auto()
    PSEUDO = auto()
    DATA_BYTE = auto()
    DATA_HALF = auto()
    DATA_WORD = auto()
    DATA_FLOAT = auto()
    DATA_DOUBLE = auto()
    DATA_STRING = auto()
    DIRECTIVE_TEXT = auto()
    DIRECTIVE_DATA = auto()
    DIRECTIVE_KTEXT = auto()
    DIRECTIVE_KDATA = auto()
    DIRECTIVE_ALIGN = auto()
    DIRECTIVE_SPACE = auto()
    DIRECTIVE_GLOBL = auto()
    DIRECTIVE_EXTERN = auto()
    DIRECTIVE_COMM = auto()
    LABEL_DEFINITION = auto()
    FILE = auto()


# The name each kind prints as in -print-ast and -print-ast-json: the C engine's
# spelling (src/ast.c), which the parity tests compare. A kind not listed prints its
# own name.
_PRINTED_NAME: dict[Kind, str] = {
    Kind.INSTRUCTION_R: "INST_R",
    Kind.INSTRUCTION_R_SHIFT: "INST_R_SHIFT",
    Kind.INSTRUCTION_I: "INST_I",
    Kind.INSTRUCTION_J: "INST_J",
    Kind.INSTRUCTION_FLOATING_POINT_R: "INST_FP_R",
    Kind.INSTRUCTION_FLOATING_POINT_COMPARE: "INST_FP_COMPARE",
    Kind.DIRECTIVE_TEXT: "DIR_TEXT",
    Kind.DIRECTIVE_DATA: "DIR_DATA",
    Kind.DIRECTIVE_KTEXT: "DIR_KTEXT",
    Kind.DIRECTIVE_KDATA: "DIR_KDATA",
    Kind.DIRECTIVE_ALIGN: "DIR_ALIGN",
    Kind.DIRECTIVE_SPACE: "DIR_SPACE",
    Kind.DIRECTIVE_GLOBL: "DIR_GLOBL",
    Kind.DIRECTIVE_EXTERN: "DIR_EXTERN",
    Kind.DIRECTIVE_COMM: "DIR_COMM",
    Kind.LABEL_DEFINITION: "LABEL_DEF",
}


def printed_name(kind: Kind) -> str:
    """The name a kind prints as, as the C engine prints it.

    Example:
        >>> printed_name(Kind.INSTRUCTION_FLOATING_POINT_R), printed_name(Kind.PSEUDO)
        ('INST_FP_R', 'PSEUDO')
    """
    return _PRINTED_NAME.get(kind, kind.name)


@dataclass(eq=False)
class Node:
    """One node of the tree.

    Attributes:
        kind: what the node is.
        source_line: the line number when the node was built.
        column_begin, column_end: the statement's columns on that line,
            1-based, the end just past its last character; a pseudo-op's
            expansion carries the pseudo-op's.
        source_text: the source line ("NNN: text") when the node was built;
            emit_ast gives it to the instructions the node stores.
        opcode: an instruction's opcode token.
        destination_register, source_register, target_register,
            shift_amount: an integer instruction's rd, rs, rt and shamt.
        floating_point_destination, floating_point_source,
            floating_point_target, condition_code: an FP instruction's fd,
            fs, ft and cc.
        immediate: an I-type immediate or a J-type target.
        children: a FILE's statements or a PSEUDO's expansion.
        mnemonic: a PSEUDO's name.
        expressions: a .byte/.half/.word list.
        doubles: a .float/.double list.
        string: a .ascii/.asciiz string's bytes.
        null_terminate: the string is .asciiz.
        has_start_address, start_address: a segment directive's address.
        number: .align's power, .space's or .extern/.comm's size, a
            constant label's value.
        name: a label, .globl, .extern or .comm name; a FILE's source.
        is_constant: a LABEL_DEFINITION is ``NAME = EXPR``, not ``NAME:``.

    Example:
        >>> align: Node = Node(Kind.DIRECTIVE_ALIGN, source_line=2, number=3)
        >>> align.kind.name, align.number, align.children, align.name
        ('DIRECTIVE_ALIGN', 3, [], None)
        >>> align == Node(Kind.DIRECTIVE_ALIGN, source_line=2, number=3)
        False
    """

    kind: Kind
    source_line: int = 0
    column_begin: int = 0
    column_end: int = 0
    source_text: str | None = None
    opcode: int = 0
    destination_register: int = 0
    source_register: int = 0
    target_register: int = 0
    shift_amount: int = 0
    floating_point_destination: int = 0
    floating_point_source: int = 0
    floating_point_target: int = 0
    condition_code: int = 0
    immediate: ImmediateExpression | None = None
    children: list["Node"] = field(default_factory=list)
    mnemonic: str = ""
    expressions: list[ImmediateExpression] = field(default_factory=list)
    doubles: list[float] = field(default_factory=list)
    string: bytes = b""
    null_terminate: bool = False
    has_start_address: bool = False
    start_address: int = 0
    number: int = 0
    name: str | None = None
    is_constant: bool = False


def make(kind: Kind, **fields: Any) -> Node:
    r"""A new node, stamped with its statement's line (C ``new_node``).

    The line, the statement's first column and the source text come from
    the scanner; the parser sets ``column_end`` when the statement ends.

    Args:
        kind: the node's kind.
        **fields: the other fields, by name.

    Example:
        >>> import io
        >>> scanner.initialize(io.BytesIO(b"  .align 2\n"))
        >>> scanner.start_line()
        >>> scanner.advance() == opcodes.TOKEN["ALIGN_DIRECTIVE"]
        True
        >>> node: Node = make(Kind.DIRECTIVE_ALIGN, number=2)
        >>> node.source_line, node.column_begin, node.source_text, node.number
        (1, 3, '1:   .align 2', 2)
    """
    node: Node = Node(kind, **fields)
    node.source_line = scanner.statement_line_no
    node.column_begin = scanner.statement_column_begin()
    node.source_text = scanner.source_line()
    return node


# --- the indented text printer (-print-ast, -show-expansion) -----------------


def _immediate_text(expression: ImmediateExpression | None) -> str:
    """An immediate as ``-print-ast`` shows it.

    Example:
        >>> from spimulator_py.symbol_table import Label
        >>> _immediate_text(None), _immediate_text(ImmediateExpression(-4))
        ('(null)', '-4')
        >>> loop: Label = Label("loop")
        >>> _immediate_text(ImmediateExpression(8, loop))
        'loop+8'
        >>> _immediate_text(ImmediateExpression(0, loop, program_counter_relative=True))
        'loop (pc-rel)'
    """
    if expression is None:
        return "(null)"
    elif expression.symbol is None:
        return str(expression.offset)
    else:
        text: str = expression.symbol.name
        if expression.offset > 0:
            text += f"+{expression.offset}"
        elif expression.offset < 0:
            text += str(expression.offset)
        else:
            pass  # a zero offset prints as the bare name
        return text + (" (pc-rel)" if expression.program_counter_relative else "")


def _string_text(data: bytes) -> str:
    r"""A string's bytes with C-style escapes, as ``-print-ast`` shows them.

    Example:
        >>> print(_string_text(b'a\tb "c"\n\x00\xff'))
        a\tb \"c\"\n\x00\xff
    """
    out: str = ""
    for byte in data:
        if byte == 10:
            out += "\\n"
        elif byte == 9:
            out += "\\t"
        elif byte in b'\\"':
            out += "\\" + chr(byte)
        elif 0x20 <= byte < 0x7F:
            out += chr(byte)
        else:
            out += f"\\x{byte:02x}"
    return out


_SEGMENT_TAGS: dict[Kind, str] = {
    Kind.DIRECTIVE_TEXT: "DIR_TEXT",
    Kind.DIRECTIVE_DATA: "DIR_DATA",
    Kind.DIRECTIVE_KTEXT: "DIR_KTEXT",
    Kind.DIRECTIVE_KDATA: "DIR_KDATA",
}


def _describe(node: Node) -> str:
    r"""The text after ``[line N] `` for one node, without its children.

    Example:
        >>> from spimulator_py.symbol_table import Label
        >>> branch: Node = Node(
        ...     Kind.INSTRUCTION_I,
        ...     opcode=opcodes.TOKEN["BNE_OPCODE"],
        ...     source_register=8,
        ...     immediate=ImmediateExpression(0, Label("loop"), 0, True),
        ... )
        >>> _describe(branch)
        'INST_I op=bne rt=0 rs=8 imm=loop (pc-rel)'
        >>> _describe(Node(Kind.DATA_DOUBLE, doubles=[1.5, 1e100]))
        'DATA_DOUBLE count=2 values=[1.5, 1e+100]'
        >>> print(_describe(Node(Kind.DATA_STRING, string=b"hi\n", null_terminate=True)))
        DATA_STRING len=3 null_term=yes value="hi\n"
        >>> _describe(Node(Kind.DIRECTIVE_DATA, has_start_address=True, start_address=16))
        'DIR_DATA start=0x00000010'
        >>> _describe(Node(Kind.LABEL_DEFINITION, name="SIZE", number=5, is_constant=True))
        'LABEL_DEF name=SIZE = 5 (constant)'
    """
    match node.kind:
        case Kind.FILE:
            return f"FILE source={node.name if node.name is not None else '(stdin)'}"
        case Kind.INSTRUCTION_R:
            return f"INST_R op={opcodes.name_of(node.opcode)} rd={node.destination_register} rs={node.source_register} rt={node.target_register}"
        case Kind.INSTRUCTION_R_SHIFT:
            return (
                f"INST_R_SHIFT op={opcodes.name_of(node.opcode)} rd={node.destination_register} rt={node.target_register}"
                f" shamt={node.shift_amount}"
            )
        case Kind.INSTRUCTION_I:
            return (
                f"INST_I op={opcodes.name_of(node.opcode)} rt={node.target_register} rs={node.source_register}"
                f" imm={_immediate_text(node.immediate)}"
            )
        case Kind.INSTRUCTION_J:
            return f"INST_J op={opcodes.name_of(node.opcode)} target={_immediate_text(node.immediate)}"
        case Kind.INSTRUCTION_FLOATING_POINT_R:
            return f"INST_FP_R op={opcodes.name_of(node.opcode)} fd={node.floating_point_destination} fs={node.floating_point_source} ft={node.floating_point_target}"
        case Kind.INSTRUCTION_FLOATING_POINT_COMPARE:
            return f"INST_FP_COMPARE op={opcodes.name_of(node.opcode)} fs={node.floating_point_source} ft={node.floating_point_target} cc={node.condition_code}"
        case Kind.PSEUDO:
            return f"PSEUDO mnemonic={node.mnemonic}"
        case Kind.DATA_BYTE | Kind.DATA_HALF | Kind.DATA_WORD:
            values: str = ", ".join(_immediate_text(e) for e in node.expressions)
            return f"{printed_name(node.kind)} count={len(node.expressions)} values=[{values}]"
        case Kind.DATA_FLOAT | Kind.DATA_DOUBLE:
            numbers: str = ", ".join(c_format("%g", d) for d in node.doubles)
            return f"{printed_name(node.kind)} count={len(node.doubles)} values=[{numbers}]"
        case Kind.DATA_STRING:
            return (
                f"DATA_STRING len={len(node.string)}"
                f" null_term={'yes' if node.null_terminate else 'no'}"
                f' value="{_string_text(node.string)}"'
            )
        case (
            Kind.DIRECTIVE_TEXT
            | Kind.DIRECTIVE_DATA
            | Kind.DIRECTIVE_KTEXT
            | Kind.DIRECTIVE_KDATA
        ):
            tag: str = _SEGMENT_TAGS[node.kind]
            if node.has_start_address:
                return f"{tag} start=0x{node.start_address:08x}"
            return tag
        case Kind.DIRECTIVE_ALIGN:
            return f"DIR_ALIGN n={node.number}"
        case Kind.DIRECTIVE_SPACE:
            return f"DIR_SPACE size={node.number}"
        case Kind.DIRECTIVE_GLOBL:
            return f"DIR_GLOBL name={node.name}"
        case Kind.DIRECTIVE_EXTERN | Kind.DIRECTIVE_COMM:
            return f"{printed_name(node.kind)} name={node.name} size={node.number}"
        case Kind.LABEL_DEFINITION:
            if node.is_constant:
                return f"LABEL_DEF name={node.name} = {node.number} (constant)"
            return f"LABEL_DEF name={node.name} (placement)"
        case _:
            assert_never(node.kind)


def format_tree(node: Node, depth: int = 0) -> str:
    """The indented text dump of node and its descendants (C ``ast_print``).

    Args:
        node: the root of the dump.
        depth: its indentation, two spaces per level.

    Returns:
        str: one line per node; only a FILE's and a PSEUDO's children are
        printed.

    Example:
        >>> label: Node = Node(Kind.LABEL_DEFINITION, 1, 1, 6, name="main")
        >>> word: Node = Node(Kind.DATA_WORD, 2, 3, 11)
        >>> word.expressions = [ImmediateExpression(7)]
        >>> tree: Node = Node(Kind.FILE, name="example.s", children=[label, word])
        >>> print(format_tree(tree), end="")
        [line 0, col 0-0] FILE source=example.s
          [line 1, col 1-6] LABEL_DEF name=main (placement)
          [line 2, col 3-11] DATA_WORD count=1 values=[7]
    """
    text: str = "  " * depth + (
        f"[line {node.source_line}, col {node.column_begin}-{node.column_end}] "
        f"{_describe(node)}\n"
    )
    if node.kind in (Kind.FILE, Kind.PSEUDO):
        text += "".join(format_tree(child, depth + 1) for child in node.children)
    return text


# --- the JSON printer (-print-ast-json) -------------------------------------


def _json_string(text: bytes) -> str:
    r"""A JSON string literal of text, escaped as the C printer escapes it.

    Example:
        >>> print(_json_string(b'say "hi"\n\x01'))
        "say \"hi\"\n\u0001"
    """
    out: str = '"'
    escapes: dict[int, str] = {
        34: '\\"',
        92: "\\\\",
        10: "\\n",
        13: "\\r",
        9: "\\t",
        8: "\\b",
        12: "\\f",
    }
    for byte in text:
        if byte in escapes:
            out += escapes[byte]
        elif byte < 0x20:
            out += f"\\u{byte:04x}"
        else:
            out += chr(byte)
    return out + '"'


def _json_name(text: str) -> str:
    """A JSON string literal of a one-char-per-byte name.

    Example:
        >>> _json_name("main")
        '"main"'
    """
    return _json_string(text.encode("latin-1"))


def _json_immediate(expression: ImmediateExpression | None) -> str:
    """An immediate as a JSON object, or ``null``.

    Example:
        >>> _json_immediate(None)
        'null'
        >>> _json_immediate(ImmediateExpression(-4))
        '{"offset":-4,"symbol":null,"pc_relative":false}'
    """
    if expression is None:
        return "null"
    symbol: str = (
        _json_name(expression.symbol.name) if expression.symbol is not None else "null"
    )
    program_counter_relative: str = (
        "true" if expression.program_counter_relative else "false"
    )
    return f'{{"offset":{expression.offset},"symbol":{symbol},"pc_relative":{program_counter_relative}}}'


def _json_fields(node: Node) -> str:
    """The JSON members after ``kind``, the line and the columns for one node.

    Example:
        >>> _json_fields(Node(Kind.DIRECTIVE_SPACE, number=16))
        ',"size":16'
        >>> _json_fields(Node(Kind.DATA_DOUBLE, doubles=[0.1]))
        ',"count":1,"values":[0.10000000000000001]'
        >>> jr: Node = Node(
        ...     Kind.INSTRUCTION_R,
        ...     opcode=opcodes.TOKEN["JR_OPCODE"],
        ...     source_register=31,
        ... )
        >>> _json_fields(jr) == (
        ...     f',"op":{jr.opcode},"mnemonic":"jr","rd":0,"rs":31,"rt":0'
        ... )
        True
    """
    mnemonic: str = _json_name(opcodes.name_of(node.opcode))
    match node.kind:
        case Kind.FILE:
            source: str = (
                f',"source_file":{_json_name(node.name)}'
                if node.name is not None
                else ""
            )
            return f'{source},"children":{_json_chain(node.children)}'
        case Kind.INSTRUCTION_R:
            return (
                f',"op":{node.opcode},"mnemonic":{mnemonic},'
                f'"rd":{node.destination_register},"rs":{node.source_register},"rt":{node.target_register}'
            )
        case Kind.INSTRUCTION_R_SHIFT:
            return (
                f',"op":{node.opcode},"mnemonic":{mnemonic},'
                f'"rd":{node.destination_register},"rt":{node.target_register},"shamt":{node.shift_amount}'
            )
        case Kind.INSTRUCTION_I:
            return (
                f',"op":{node.opcode},"mnemonic":{mnemonic},'
                f'"rt":{node.target_register},"rs":{node.source_register},"imm":{_json_immediate(node.immediate)}'
            )
        case Kind.INSTRUCTION_J:
            return f',"op":{node.opcode},"mnemonic":{mnemonic},"target":{_json_immediate(node.immediate)}'
        case Kind.INSTRUCTION_FLOATING_POINT_R:
            return (
                f',"op":{node.opcode},"mnemonic":{mnemonic},'
                f'"fd":{node.floating_point_destination},"fs":{node.floating_point_source},"ft":{node.floating_point_target}'
            )
        case Kind.INSTRUCTION_FLOATING_POINT_COMPARE:
            return (
                f',"op":{node.opcode},"mnemonic":{mnemonic},'
                f'"fs":{node.floating_point_source},"ft":{node.floating_point_target},"cc":{node.condition_code}'
            )
        case Kind.PSEUDO:
            return (
                f',"mnemonic":{_json_name(node.mnemonic)},'
                f'"children":{_json_chain(node.children)}'
            )
        case Kind.DATA_BYTE | Kind.DATA_HALF | Kind.DATA_WORD:
            values: str = ",".join(_json_immediate(e) for e in node.expressions)
            return f',"count":{len(node.expressions)},"values":[{values}]'
        case Kind.DATA_FLOAT | Kind.DATA_DOUBLE:
            numbers: str = ",".join(c_format("%.17g", d) for d in node.doubles)
            return f',"count":{len(node.doubles)},"values":[{numbers}]'
        case Kind.DATA_STRING:
            null_terminate: str = "true" if node.null_terminate else "false"
            return (
                f',"length":{len(node.string)},"null_terminate":{null_terminate},'
                f'"value":{_json_string(node.string)}'
            )
        case (
            Kind.DIRECTIVE_TEXT
            | Kind.DIRECTIVE_DATA
            | Kind.DIRECTIVE_KTEXT
            | Kind.DIRECTIVE_KDATA
        ):
            return (
                f',"start_addr":{node.start_address}' if node.has_start_address else ""
            )
        case Kind.DIRECTIVE_ALIGN:
            return f',"n":{node.number}'
        case Kind.DIRECTIVE_SPACE:
            return f',"size":{node.number}'
        case Kind.DIRECTIVE_GLOBL:
            return f',"name":{_json_name(node.name or "")}'
        case Kind.DIRECTIVE_EXTERN | Kind.DIRECTIVE_COMM:
            return f',"name":{_json_name(node.name or "")},"size":{node.number}'
        case Kind.LABEL_DEFINITION:
            kind: str = "constant" if node.is_constant else "placement"
            value: str = f',"value":{node.number}' if node.is_constant else ""
            return f',"name":{_json_name(node.name or "")},"label_kind":"{kind}"{value}'
        case _:
            assert_never(node.kind)


def _json_chain(nodes: list[Node]) -> str:
    """A JSON array of nodes.

    Example:
        >>> _json_chain([])
        '[]'
        >>> _json_chain([Node(Kind.DIRECTIVE_TEXT), Node(Kind.DIRECTIVE_ALIGN)]) == (
        ...     '[{"kind":"DIR_TEXT","source_line":0,"col_begin":0,"col_end":0},'
        ...     '{"kind":"DIR_ALIGN","source_line":0,"col_begin":0,"col_end":0,"n":0}]'
        ... )
        True
    """
    return "[" + ",".join(_json_node(n) for n in nodes) + "]"


def _json_node(node: Node) -> str:
    """One node as a JSON object.

    Example:
        >>> _json_node(Node(Kind.DIRECTIVE_GLOBL, 4, 3, 15, name="main")) == (
        ...     '{"kind":"DIR_GLOBL","source_line":4,"col_begin":3,"col_end":15,'
        ...     '"name":"main"}'
        ... )
        True
    """
    return (
        f'{{"kind":"{printed_name(node.kind)}","source_line":{node.source_line}'
        f',"col_begin":{node.column_begin},"col_end":{node.column_end}'
        f"{_json_fields(node)}}}"
    )


def format_json(node: Node) -> str:
    r"""The tree as one line of JSON (C ``ast_print_json``).

    Example:
        >>> import json
        >>> label: Node = Node(Kind.LABEL_DEFINITION, 1, 1, 6, name="main")
        >>> tree: Node = Node(Kind.FILE, name="example.s", children=[label])
        >>> text: str = format_json(tree)
        >>> text.endswith("}\n"), text.count("\n")
        (True, 1)
        >>> json.loads(text)["children"][0]["label_kind"]
        'placement'
        >>> json.loads(text)["source_file"]
        'example.s'
    """
    return _json_node(node) + "\n"
