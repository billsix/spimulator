#!/usr/bin/env python3
"""Generate the explanation pages of the graphical front ends.

A page explains one thing: an instruction, a register, a system call, a field of an
instruction, a term, a directive, or a whole table of these.  The front ends
(``gui``, ``port/python/spimulator_gui`` and ``port/rust/tauri``) show the same pages,
and they can be read in a browser with no program running.  The text comes from:

- ``port/gui/instructions.txt``: what each instruction does, in one sentence
- ``include/opcodes.tsv`` and ``opcode-types.tsv``: the names, operands and bits
- the Python port's teaching mode: the glossary, the field names, the classes of
  instruction, the letters in their names, and what a pseudo-instruction expands to
- the ``BUILD AND RUN`` comments in ``examples/src``: how each demo is started

It writes ``port/gui/pages.json``, ``port/gui/pages.html``, ``port/gui/demos.json`` and
``gui/pages.c`` (the pages and the demos as C data), which are committed.

Usage::

    tools/gen_gui_pages.py           # rewrite the generated files
    tools/gen_gui_pages.py --check   # exit 1 if any is out of date
"""

import argparse
import ast
import dataclasses
import html
import json
import pathlib
import re
import shlex
import sys
from typing import Any

REPO: pathlib.Path = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "port" / "python"))

from spimulator_py import console, explain, explain_views, opcodes  # noqa: E402
from spimulator_py.registers import INTEGER_REGISTER_NAMES  # noqa: E402

GUI: pathlib.Path = REPO / "port" / "gui"
EXAMPLES: pathlib.Path = REPO / "examples" / "src"

# A link in a page's text: [[page id|the words shown]].
LINK: re.Pattern[str] = re.compile(r"\[\[([^]|]+)\|([^]]+)\]\]")

DIRECTIVE: str = "ASSEMBLER_DIRECTIVE"
PSEUDO: str = "PSEUDO_OP"


@dataclasses.dataclass
class Page:
    """One explanation.

    Attributes:
        title: what it explains.
        summary: one sentence.
        text: the paragraphs, whose links are written ``[[id|words]]``.
        table: rows of cells, the first row the headings; empty for none.
        see: the ids of related pages.
    """

    title: str
    summary: str
    text: list[str] = dataclasses.field(default_factory=list)
    table: list[list[str]] = dataclasses.field(default_factory=list)
    see: list[str] = dataclasses.field(default_factory=list)


@dataclasses.dataclass(frozen=True)
class Entry:
    """A line of instructions.txt."""

    title: str
    summary: str
    c: str


@dataclasses.dataclass(frozen=True)
class Opcode:
    """A row of opcodes.tsv, with its operands as the student writes them."""

    name: str
    shape: str
    operands: str
    encoding: str


def plain(text: str) -> str:
    """The engine's text (a character per byte, laid out for a terminal) as a paragraph."""
    decoded: str = console.to_bytes(text).decode()
    return re.sub(r"\s+", " ", decoded).strip()


def without_citation(text: str) -> str:
    """Text without the textbook sections in parentheses at its end."""
    return re.sub(r"\s*\(COD [^)]*\)$", "", text)


def rows_of(path: pathlib.Path) -> list[list[str]]:
    """The rows of a tab-separated data file."""
    return [
        line.split("\t")
        for line in path.read_text().splitlines()
        if line and not line.startswith("#")
    ]


def read_entries() -> dict[str, Entry]:
    """The entries of instructions.txt by name."""
    entries: dict[str, Entry] = {}
    for line in (GUI / "instructions.txt").read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        # The added space ends a line whose C column is empty.
        name, title, summary, c = (part.strip() for part in f"{line} ".split(" | ", 3))
        entries[name] = Entry(title, summary, c)
    return entries


def read_opcodes() -> list[Opcode]:
    """The instructions, pseudo-instructions and directives of opcodes.tsv."""
    shapes: dict[str, str] = {}
    for row in rows_of(REPO / "include" / "opcode-types.tsv"):
        # The comment is an example: a name, then its operands.
        example: str = re.sub(r"\s*\(.*\)|\s*/.*", "", row[2])
        shapes[row[0]] = " ".join(example.split()[1:])
    return [
        Opcode(row[0], row[2], shapes.get(row[2], ""), row[3])
        for row in rows_of(REPO / "include" / "opcodes.tsv")
        if row[2] in shapes
    ]


# --- floating point -------------------------------------------------------------------

FORMATS: dict[str, str] = {
    "s": "single-precision",
    "d": "double-precision",
    "w": "32-bit integer",
    "l": "64-bit integer",
}
ARITHMETIC: dict[str, tuple[str, str, str]] = {
    "add": ("add", "Adds two {0} numbers.", "fd = fs + ft;"),
    "sub": ("subtract", "Subtracts one {0} number from another.", "fd = fs - ft;"),
    "mul": ("multiply", "Multiplies two {0} numbers.", "fd = fs * ft;"),
    "div": ("divide", "Divides one {0} number by another.", "fd = fs / ft;"),
    "abs": (
        "absolute value",
        "Writes a {0} number without its sign.",
        "fd = fabs(fs);",
    ),
    "neg": ("negate", "Changes the sign of a {0} number.", "fd = -fs;"),
    "mov": ("move", "Copies a {0} number.", "fd = fs;"),
    "sqrt": (
        "square root",
        "Writes the square root of a {0} number.",
        "fd = sqrt(fs);",
    ),
    "recip": ("reciprocal", "Divides 1 by a {0} number.", "fd = 1 / fs;"),
    "rsqrt": (
        "reciprocal square root",
        "Divides 1 by the square root of a {0} number.",
        "fd = 1 / sqrt(fs);",
    ),
    "madd": (
        "multiply and add",
        "Multiplies two {0} numbers and adds a third.",
        "fd = fs * ft + fr;",
    ),
    "msub": (
        "multiply and subtract",
        "Multiplies two {0} numbers and subtracts a third.",
        "fd = fs * ft - fr;",
    ),
    "nmadd": (
        "negative multiply and add",
        "Multiplies two {0} numbers, adds a third, and changes the sign.",
        "fd = -(fs * ft + fr);",
    ),
    "nmsub": (
        "negative multiply and subtract",
        "Multiplies two {0} numbers, subtracts a third, and changes the sign.",
        "fd = -(fs * ft - fr);",
    ),
    "movf": (
        "move if false",
        "Copies a {0} number if the last floating-point comparison was false.",
        "",
    ),
    "movt": (
        "move if true",
        "Copies a {0} number if the last floating-point comparison was true.",
        "",
    ),
    "movn": ("move if not zero", "Copies a {0} number if a register is not 0.", ""),
    "movz": ("move if zero", "Copies a {0} number if a register is 0.", ""),
}
ROUNDING: dict[str, tuple[str, str]] = {
    "ceil": ("ceiling", "upward"),
    "floor": ("floor", "downward"),
    "round": ("round", "to the nearest"),
    "trunc": ("truncate", "toward 0"),
}
# The conditions of c.COND.FMT: whether it is true for less than, equal, and unordered
# (one of the numbers is not a number, NaN).
CONDITIONS: dict[str, tuple[bool, bool, bool]] = {
    "f": (False, False, False),
    "un": (False, False, True),
    "eq": (False, True, False),
    "ueq": (False, True, True),
    "olt": (True, False, False),
    "ult": (True, False, True),
    "ole": (True, True, False),
    "ule": (True, True, True),
    "sf": (False, False, False),
    "ngle": (False, False, True),
    "seq": (False, True, False),
    "ngl": (False, True, True),
    "lt": (True, False, False),
    "nge": (True, False, True),
    "le": (True, True, False),
    "ngt": (True, True, True),
}


def floating_point_entry(name: str) -> Entry | None:
    """The entry of a floating-point instruction, made from its name.

    Example:
        >>> floating_point_entry("mul.d").summary
        'Multiplies two double-precision numbers.'
        >>> floating_point_entry("c.ule.s").summary[-44:]
        'than, equal to or unordered with the second.'
        >>> floating_point_entry("lw") is None
        True
    """
    parts: list[str] = name.split(".")
    if parts[0] == "c" and len(parts) == 3 and parts[1] in CONDITIONS:
        less: bool
        equal: bool
        unordered: bool
        less, equal, unordered = CONDITIONS[parts[1]]
        cases: list[str] = [
            text
            for text, holds in [
                ("less than", less),
                ("equal to", equal),
                ("unordered with", unordered),
            ]
            if holds
        ]
        kind: str = FORMATS[parts[2]]
        test: str = (
            "never true"
            if not cases
            else f"true if the first is {', '.join(cases[:-1])}"
            f"{' or ' if len(cases) > 1 else ''}{cases[-1]} the second"
        )
        c: dict[tuple[bool, bool, bool], str] = {
            (False, True, False): "cond = fs == ft;",
            (True, False, False): "cond = fs < ft;",
            (True, True, False): "cond = fs <= ft;",
        }
        return Entry(
            f"compare, {parts[1]}",
            f"Compares two {kind} numbers; the result, which `bc1t` and `bc1f` test, "
            f"is {test}.",
            c.get((less, equal, unordered), ""),
        )
    elif parts[0] in ARITHMETIC and len(parts) == 2 and parts[1] in FORMATS:
        title: str
        summary: str
        expression: str
        title, summary, expression = ARITHMETIC[parts[0]]
        return Entry(
            f"{title}, {parts[1] == 's' and 'single' or 'double'}",
            summary.format(FORMATS[parts[1]]),
            expression,
        )
    elif parts[0] in ROUNDING and len(parts) == 3:
        word: str
        way: str
        word, way = ROUNDING[parts[0]]
        return Entry(
            f"{word} to {FORMATS[parts[1]]}",
            f"Rounds a {FORMATS[parts[2]]} number {way}, to a {FORMATS[parts[1]]}.",
            "",
        )
    elif parts[0] == "cvt" and len(parts) == 3:
        return Entry(
            f"convert to {FORMATS[parts[1]]}",
            f"Converts a {FORMATS[parts[2]]} to a {FORMATS[parts[1]]}.".replace(
                "precision to", "precision number to"
            ).replace("precision.", "precision number."),
            "",
        )
    else:
        return None


def entry_of(name: str, entries: dict[str, Entry]) -> Entry | None:
    """The entry for name: written, made from the name, or from the plain branch."""
    likely: str = name.removesuffix("l")
    if name in entries:
        return entries[name]
    elif name.startswith("b") and name != likely and likely in entries:
        # beql and its like: the plain branch, with one difference.
        plain_branch: Entry = entries[likely]
        return Entry(
            f"{plain_branch.title}, likely", plain_branch.summary, plain_branch.c
        )
    else:
        return floating_point_entry(name)


# --- the pages ------------------------------------------------------------------------

# The page id of each glossary term, whose names are the engine's.
TERM_IDS: dict[str, str] = {
    "PROGRAM_COUNTER": "program-counter",
    "PSEUDO_INSTRUCTION": "pseudo-instruction",
    "EXPANDED": "expanded-instruction",
    "LABEL": "label",
    "BASE_OFFSET": "base-offset",
    "SIZED_TYPE": "sized-types",
    "SYSCALL": "syscall",
    "HIGH_LOW": "hi-lo",
    "SIGN_EXTENSION": "sign-extension",
    "OVERFLOW_TRAP": "overflow-trap",
    "ALIGNMENT": "alignment",
    "DELAY_SLOT": "delay-slot",
    "OPERAND_NAMES": "operand-names",
    "TEXTBOOK": "textbook",
}
# What the glossary leaves for a picture or a second paragraph.
TERM_DETAILS: dict[str, tuple[list[str], list[str]]] = {
    "program-counter": (
        [
            "Each instruction is 4 bytes, so after most instructions the program "
            "counter grows by 4. A branch or a jump puts another address in it.",
        ],
        ["term:label", "reg:ra", "table:instructions"],
    ),
    "sized-types": (
        [
            "The number in the name is the number of bits, and it says which "
            "instruction moves the value: [[instr:lw]] for 32, [[instr:lh]] and "
            "[[instr:lhu]] for 16, [[instr:lb]] and [[instr:lbu]] for 8. The names come "
            "from C's `<stdint.h>`.",
        ],
        ["term:sign-extension", "instr:lw", "instr:lb"],
    ),
    "pseudo-instruction": (
        [
            "The processor never sees one. The assembler often needs a register for its "
            "own use, and takes [[reg:at|$at]] for that.",
        ],
        ["term:expanded-instruction", "reg:at", "instr:li", "instr:la"],
    ),
    "expanded-instruction": (
        ["An instruction has room for a constant of 16 bits, and an address has 32."],
        ["instr:lui", "instr:ori", "term:pseudo-instruction"],
    ),
    "label": (
        ["The assembler replaces each label with its address before the program runs."],
        ["dir:.globl", "instr:la", "term:program-counter"],
    ),
    "base-offset": (
        [
            "`-8($fp)` means: the memory 8 bytes below the address in $fp. A function "
            "finds each of its variables this way, because $fp stays put while the "
            "function runs.",
        ],
        ["reg:fp", "term:stack", "instr:lw", "instr:sw"],
    ),
    "syscall": (
        [
            "Put the number of the service in $v0 and its arguments in $a0 to $a3; "
            "then `syscall` does it. A result comes back in $v0.",
        ],
        ["table:syscalls", "reg:v0", "reg:a0"],
    ),
    "hi-lo": ([], ["instr:mult", "instr:div", "instr:mflo", "instr:mfhi"]),
    "sign-extension": (
        [
            "The byte 11111111 is -1. As 32 bits it is 32 ones with sign extension, and "
            "255 with zero extension."
        ],
        ["instr:lb", "instr:lbu", "field:immediate"],
    ),
    "overflow-trap": ([], ["instr:add", "instr:addu"]),
    "alignment": ([], ["instr:lw", "instr:lh", "dir:.align"]),
    "delay-slot": ([], ["instr:beq", "instr:j"]),
    "operand-names": ([], ["field:rs", "field:rt", "field:rd"]),
    "textbook": ([], []),
}
MORE_TERMS: dict[str, Page] = {
    "term:stack": Page(
        "the stack",
        "The memory where each running function keeps its variables and the address to "
        "go back to.",
        [
            "The stack **grows downward**, toward lower addresses. A function makes room "
            "by subtracting from [[reg:sp|$sp]], and gives the room back by adding.",
            "```\n"
            "  higher addresses   +-----------------+\n"
            "                     | the caller's    |\n"
            "                     | variables       |\n"
            "                     +-----------------+ <- $sp before the call\n"
            "                     | this function's |\n"
            "        it grows     | variables       |\n"
            "           |         +-----------------+ <- $sp now\n"
            "           v         | not in use      |\n"
            "  lower addresses    +-----------------+\n"
            "```",
            "The memory window draws it the same way, with the highest address on top.",
        ],
        [],
        ["reg:sp", "reg:fp", "reg:ra", "term:base-offset"],
    ),
    "term:immediate": Page(
        "a constant (immediate)",
        "A number written in the instruction itself, not read from a register or memory.",
        [
            "An instruction has 16 bits for it: -32768 to 32767, or 0 to 65535 for `andi`, "
            "`ori` and `xori`. A bigger one takes two instructions.",
        ],
        [],
        ["field:immediate", "instr:li", "instr:lui", "term:sign-extension"],
    ),
    "term:segments": Page(
        "where things are in memory",
        "A program's memory is divided into parts, each with its own addresses.",
        [
            "A program that reads or writes outside them raises an exception.",
        ],
        [
            ["From", "Part", "What is there"],
            ["0x00400000", "text", "the program's instructions"],
            ["0x10010000", "data", "strings, global variables and arrays"],
            [
                "0x7fffffff, downward",
                "stack",
                "[[term:stack|the functions' variables]]",
            ],
            ["0x80000000", "kernel text", "the exception handler"],
            ["0x90000000", "kernel data", "the exception handler's data"],
        ],
        ["term:stack", "dir:.data", "dir:.text"],
    ),
}
SYSCALLS: dict[int, tuple[str, str, str]] = {
    1: ("print_int", "Prints the number in $a0.", "print_int(a0);"),
    2: ("print_float", "Prints the float in $f12.", ""),
    3: ("print_double", "Prints the double in $f12 and $f13.", ""),
    4: (
        "print_string",
        "Prints the string whose address is in $a0.",
        "print_string(a0);",
    ),
    5: ("read_int", "Reads a line and puts its number in $v0.", "v0 = read_int();"),
    6: ("read_float", "Reads a line and puts its number in $f0.", ""),
    7: ("read_double", "Reads a line and puts its number in $f0 and $f1.", ""),
    8: (
        "read_string",
        "Reads a line into the memory at $a0, at most $a1 bytes with the zero byte.",
        "read_string(a0, a1);",
    ),
    9: (
        "sbrk",
        "Makes the data segment $a0 bytes bigger; $v0 is where the new part begins.",
        "v0 = sbrk(a0);",
    ),
    10: ("exit", "Ends the program with status 0.", "os_exit(0);"),
    11: ("print_char", "Prints the character in $a0.", "print_char(a0);"),
    12: (
        "read_char",
        "Reads one character into $v0; -1 means there is no more.",
        "v0 = read_char();",
    ),
    13: (
        "open",
        "Opens the file named at $a0; $v0 is its number, or -1.",
        "v0 = open(a0, a1, a2);",
    ),
    14: (
        "read",
        "Reads up to $a2 bytes from file $a0 to the memory at $a1; $v0 is how many.",
        "v0 = read(a0, a1, a2);",
    ),
    15: (
        "write",
        "Writes $a2 bytes from the memory at $a1 to file $a0; $v0 is how many.",
        "v0 = write(a0, a1, a2);",
    ),
    16: ("close", "Closes file $a0.", "close(a0);"),
    17: ("exit2", "Ends the program with the status in $a0.", "os_exit(a0);"),
}
REGISTER_GROUPS: list[tuple[range, str, list[str]]] = [
    (range(2, 4), "Holds a function's return value.", ["reg:a0", "term:syscall"]),
    (
        range(4, 8),
        "Carries an argument of a function call or a system call.",
        ["reg:v0"],
    ),
    (
        range(8, 16),
        "Holds a value for a moment; a function you call may change it.",
        ["reg:s0"],
    ),
    (
        range(16, 24),
        "Holds a value across function calls; a function that uses it must put the old "
        "value back.",
        ["reg:t0", "term:stack"],
    ),
    (
        range(24, 26),
        "Holds a value for a moment; a function you call may change it.",
        ["reg:s0"],
    ),
    (range(26, 28), "Belongs to the exception handler; a program must not use it.", []),
]
FIELD_BITS: dict[str, list[tuple[str, int]]] = {
    "R": [("opcode", 6), ("rs", 5), ("rt", 5), ("rd", 5), ("shamt", 5), ("funct", 6)],
    "I": [("opcode", 6), ("rs", 5), ("rt", 5), ("immediate", 16)],
    "J": [("opcode", 6), ("target", 26)],
}


def format_of(encoding: int) -> str:
    """The layout of an instruction with these fixed bits: R, I, J, or "" for another.

    Example:
        >>> [format_of(bits) for bits in (0x20, 0x24000000, 0x0C000000, 0x46200002)]
        ['R', 'I', 'J', '']
    """
    match encoding >> 26:
        case 0x00 | 0x1C | 0x1F:
            return "R"
        case 0x02 | 0x03:
            return "J"
        case 0x10 | 0x11 | 0x12 | 0x13:
            return ""  # a coprocessor's own layouts
        case _:
            return "I"


def operand_links(operands: str) -> str:
    """The operands, each field linked to its page."""
    return re.sub(
        r"\b(rs|rt|rd|shamt|imm16|label|address)\b",
        lambda found: {
            "imm16": "[[field:immediate|imm]]",
            "label": "[[term:label|label]]",
            "address": "[[term:base-offset|address]]",
        }.get(found[0], f"[[field:{found[0]}|{found[0]}]]"),
        operands,
    )


def instruction_page(opcode: Opcode, entry: Entry) -> Page:
    """The page of an instruction or a pseudo-instruction."""
    name: str = opcode.name
    text: list[str] = []
    see: list[str] = []
    if entry.c != "":
        text.append(f"In C: `{entry.c}`")
    if opcode.shape == PSEUDO:
        description: str | None = explain.pseudo_description(name)
        if description is not None:
            text.append(plain(description))
        text.append(
            "It is a [[term:pseudo-instruction|pseudo-instruction]]: the assembler "
            "writes real instructions in its place. The program window shows them as you "
            "step.",
        )
    else:
        text.append(f"Written: `{name}` {operand_links(opcode.operands)}".rstrip())
        encoding: int = int(opcode.encoding, 0) & 0xFFFFFFFF
        layout: str = format_of(encoding)
        if layout != "":
            fields: str = " ".join(
                f"[[field:{field}|{field}]] ({bits})"
                for field, bits in FIELD_BITS[layout]
            )
            text.append(
                f"Its 32 bits are laid out as [[format:{layout}|{layout}-type]], with "
                f"this many bits for each field: {fields}.",
            )
        else:
            text.append(
                "It is an instruction for a coprocessor, which lays out its 32 bits in a "
                "way of its own.",
            )
        text.append(f"The bits that are always the same: `0x{encoding:08x}`.")
    if (
        name.startswith("b")
        and name.endswith("l")
        and name not in ("bal", "bgezal", "bltzal")
    ):
        text.append(
            "The `l` at the end means *likely*: with [[term:delay-slot|delayed "
            "branches]], the instruction after it is skipped when the branch is not "
            "taken.",
        )
    token: int | None = opcodes.keyword_token(name)
    classified: tuple[str, list[tuple[str, str]]] | None = (
        None if token is None else explain._CLASSIFICATION.get(token)
    )
    if classified is not None:
        category: str
        letters: list[tuple[str, str]]
        category, letters = classified
        text.append(
            f"{category} instruction: "
            f"{without_citation(plain(explain._CATEGORY_DESCRIPTIONS[category]))}",
        )
        text.extend(
            f"The letter {letter} in its name: {plain(what)}"
            for letter, what in letters
        )
        see = [
            f"instr:{opcodes.name_of(other)}"
            for other, (kind, _) in explain._CLASSIFICATION.items()
            if kind == category and other != token
        ][:8]
    if opcode.operands.endswith("address"):
        see = ["term:base-offset", "term:alignment", *see]
    if name in ("mult", "multu", "div", "divu", "mfhi", "mflo"):
        see = ["term:hi-lo", *see]
    if name == "syscall":
        see = ["table:syscalls", "term:syscall", *see]
    return Page(
        f"{name}: {entry.title}", entry.summary, text, [], [*see, "table:instructions"]
    )


def register_page(number: int, name: str) -> Page:
    """The page of a register."""
    named: dict[int, explain_views._Term] = explain_views._ROLE_TERMS
    see: list[str] = ["term:stack"] if number in (29, 30, 31) else []
    summary: str = "Points at the middle of the program's small global data."
    if number in named and number not in (2, 4):
        summary = plain(explain_views._GLOSSARY[named[number]][2])
        summary = summary[0].upper() + summary[1:]
    for numbers, what, related in REGISTER_GROUPS:
        if number in numbers:
            summary, see = what, related
    first: str = re.split(r"(?<=\.) ", summary, maxsplit=1)[0]
    rest: str = summary[len(first) :].strip()
    text: list[str] = [rest] if rest else []
    if number == 2:
        text.append("Before a `syscall` it holds the number of the service.")
    text.append(
        f"It is register number {number}, which is what the instruction's bits hold."
    )
    # The engine calls register 0 $r0; programs write $zero.
    title: str = "$zero" if number == 0 else f"${name}"
    return Page(title, first, text, [], [*see, "table:registers"])


def table(headings: list[str], rows: list[list[str]]) -> list[list[str]]:
    """A page's table: the headings, then the rows."""
    return [headings, *rows]


def build_pages() -> dict[str, Page]:
    """Every page by its id.

    Raises:
        SystemExit: an instruction has no text, or a link leads nowhere.
    """
    entries: dict[str, Entry] = read_entries()
    all_opcodes: list[Opcode] = read_opcodes()
    pages: dict[str, Page] = dict(MORE_TERMS)
    problems: list[str] = []
    for opcode in all_opcodes:
        entry: Entry | None = entry_of(opcode.name, entries)
        if opcode.shape == DIRECTIVE:
            if entry is None:
                entry = Entry(
                    "directive",
                    "Accepted for programs written for other assemblers.",
                    "",
                )
            pages[f"dir:{opcode.name}"] = Page(
                f"{opcode.name}: {entry.title}",
                entry.summary,
                [
                    "A directive is an order to the assembler; it is not an instruction, and "
                    "nothing of it is left when the program runs."
                ],
                [],
                ["term:segments", "table:directives"],
            )
        elif entry is None:
            problems.append(f"instructions.txt has no entry for {opcode.name}")
        else:
            pages[f"instr:{opcode.name}"] = instruction_page(opcode, entry)
    problems.extend(
        f"instructions.txt: {name} is not in opcodes.tsv"
        for name in entries.keys() - {opcode.name for opcode in all_opcodes}
    )
    for number, name in enumerate(INTEGER_REGISTER_NAMES):
        pages[f"reg:{name}"] = register_page(number, name)
    for number, (name, summary, c) in SYSCALLS.items():
        pages[f"syscall:{number}"] = Page(
            f"system call {number}: {name}",
            summary,
            [f"In C, with the demos' `io.h` and `os.h`: `{c}`"] if c else [],
            [],
            ["term:syscall", "table:syscalls", "instr:syscall"],
        )
    for term, (_, name, text) in explain_views._GLOSSARY.items():
        if term.name in TERM_IDS:
            identifier: str = TERM_IDS[term.name]
            more: list[str]
            see: list[str]
            more, see = TERM_DETAILS[identifier]
            written: str = plain(text)
            pages[f"term:{identifier}"] = Page(
                plain(name),
                written[0].upper() + written[1:],
                more,
                [],
                [*see, "table:terms"],
            )
    for field, text in explain_views._FIELD_TEXTS.items():
        what: str
        name, _, what = plain(text).partition(": ")
        if field.name.endswith("_TYPE"):
            letter: str = field.name[0]
            pages[f"format:{letter}"] = Page(
                f"{letter}-type",
                what[0].upper() + what[1:],
                [],
                table(
                    ["Field", "Bits"],
                    [
                        [f"[[field:{f}|{f}]]", str(bits)]
                        for f, bits in FIELD_BITS[letter]
                    ],
                ),
                [f"format:{other}" for other in "RIJ" if other != letter],
            )
        else:
            identifier = name.split(" ")[0]
            what = what.replace(
                " The `here` line under the fields says which.",
                "",
            )
            pages[f"field:{identifier}"] = Page(
                f"the field {name}",
                what[0].upper() + what[1:],
                [],
                [],
                ["format:R", "format:I", "format:J", "table:fields"],
            )
    pages.update(table_pages(pages, all_opcodes))
    for identifier, page in pages.items():
        parts: list[str] = [
            page.summary,
            *page.text,
            *(c for row in page.table for c in row),
        ]
        targets: list[str] = [t for part in parts for t, _ in LINK.findall(part)]
        problems.extend(
            f"{identifier} links to {target}, which is no page"
            for target in [*targets, *page.see]
            if target not in pages
        )
    if problems:
        raise SystemExit("\n".join(problems))
    return pages


def table_pages(pages: dict[str, Page], all_opcodes: list[Opcode]) -> dict[str, Page]:
    """The pages that list the others."""

    def listed(prefix: str) -> list[list[str]]:
        """A row for each page whose id starts with prefix."""
        return [
            [f"[[{identifier}|{page.title}]]", page.summary]
            for identifier, page in pages.items()
            if identifier.startswith(prefix)
        ]

    def bits(opcode: Opcode) -> str:
        """The fixed bits of a real instruction."""
        return (
            "pseudo"
            if opcode.shape == PSEUDO
            else f"0x{int(opcode.encoding, 0) & 0xFFFFFFFF:08x}"
        )

    instructions: list[list[str]] = [
        [
            f"[[instr:{opcode.name}|{opcode.name}]]",
            pages[f"instr:{opcode.name}"].summary,
            bits(opcode),
        ]
        for opcode in all_opcodes
        if opcode.shape != DIRECTIVE
    ]
    return {
        "table:start": Page(
            "Explanations",
            "Every page, by what it explains.",
            [
                "[[table:instructions|instructions]], [[table:registers|registers]], "
                "[[table:syscalls|system calls]], [[table:fields|the fields of an "
                "instruction]], [[table:terms|terms]], [[table:directives|directives]], "
                "[[term:segments|where things are in memory]].",
            ],
        ),
        "table:instructions": Page(
            "All instructions",
            "Every instruction and pseudo-instruction, with its fixed bits.",
            [],
            table(["Name", "What it does", "Bits"], instructions),
        ),
        "table:registers": Page(
            "All registers",
            "The 32 registers the instructions can name.",
            [],
            table(["Name", "What it is for"], listed("reg:")),
        ),
        "table:syscalls": Page(
            "All system calls",
            "Put the number in $v0, then `syscall`.",
            [],
            table(["Call", "What it does"], listed("syscall:")),
            ["term:syscall"],
        ),
        "table:fields": Page(
            "The fields of an instruction",
            "An instruction is 32 bits, cut into fields in one of three ways.",
            [],
            table(["Field", "What it is"], [*listed("format:"), *listed("field:")]),
        ),
        "table:terms": Page(
            "Terms",
            "The words the explanations use.",
            [],
            table(["Term", "What it means"], listed("term:")),
        ),
        "table:directives": Page(
            "All directives",
            "Orders to the assembler.",
            [],
            table(["Name", "What it does"], listed("dir:")),
        ),
    }


# --- the browser page -----------------------------------------------------------------


def markup(text: str) -> str:
    """A paragraph as HTML: links, `code`, **bold**, *emphasis* and ``` blocks."""
    if text.startswith("```"):
        return f"<pre>{html.escape(text.strip('`').strip(chr(10)))}</pre>"
    escaped: str = html.escape(text, quote=False)
    escaped = LINK.sub(r'<a href="#\1">\2</a>', escaped)
    escaped = re.sub(r"`([^`]+)`", r"<code>\1</code>", escaped)
    escaped = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", escaped)
    # Emphasis: a star against a word on both sides, so C's `rs * rt` is left alone.
    return re.sub(r"(?<![\w(])\*(\w[^*<]*\w)\*(?!\w)", r"<em>\1</em>", escaped)


def as_html(pages: dict[str, Page]) -> str:
    """All the pages as one HTML document, whose sections are the page ids."""
    sections: list[str] = []
    for identifier, page in pages.items():
        lines: list[str] = [
            f'<section id="{html.escape(identifier)}">',
            f"<h2>{html.escape(page.title, quote=False)}</h2>",
            f"<p>{markup(page.summary)}</p>",
        ]
        for paragraph in page.text:
            body: str = markup(paragraph)
            lines.append(body if body.startswith("<pre>") else f"<p>{body}</p>")
        for index, row in enumerate(page.table):
            tag: str = "th" if index == 0 else "td"
            cells: str = "".join(f"<{tag}>{markup(cell)}</{tag}>" for cell in row)
            lines.append(("<table>" if index == 0 else "") + f"<tr>{cells}</tr>")
        if page.table:
            lines.append("</table>")
        if page.see:
            links: str = ", ".join(
                f'<a href="#{html.escape(other)}">'
                f"{html.escape(pages[other].title.split(':')[0], quote=False)}</a>"
                for other in page.see
            )
            lines.append(f"<p>See also: {links}</p>")
        sections.append("\n".join([*lines, "</section>"]))
    return (
        "<!DOCTYPE html>\n"
        "<!-- Generated by tools/gen_gui_pages.py; run `make generate`. -->\n"
        '<html lang="en">\n<head>\n<meta charset="utf-8">\n'
        "<title>MIPS explained</title>\n<style>\n"
        ":root { color-scheme: light dark; }\n"
        "body { font: 1rem/1.5 system-ui, sans-serif; max-width: 48rem; "
        "margin: 2rem auto; padding: 0 1rem; }\n"
        "section { display: none; }\n"
        "section:target { display: block; }\n"
        "body:not(:has(section:target)) section[id='table:start'] { display: block; }\n"
        "table { border-collapse: collapse; }\n"
        "td, th { text-align: left; vertical-align: top; padding: 0.2rem 0.8rem 0.2rem 0; "
        "}\n</style>\n</head>\n<body>\n"
        '<nav><a href="#table:start">All explanations</a></nav>\n'
        + "\n".join(sections)
        + "\n</body>\n</html>\n"
    )


# --- the demos ------------------------------------------------------------------------


def build_demos() -> list[dict[str, Any]]:
    """How each demo is started, from the command in its C file's comment.

    Returns:
        list[dict[str, Any]]: each has its ``topic``, ``name``, ``files`` (the
        assembly files to load, from ``examples/src``) and ``arguments``.
    """
    command: re.Pattern[str] = re.compile(
        r"^ \*     \$ (?:.*\| )?spimulator (-f .*)$", re.MULTILINE
    )
    demos: list[dict[str, Any]] = []
    for source in sorted(EXAMPLES.rglob("*.c")):
        for found in command.findall(source.read_text()):
            words: list[str] = shlex.split(found.split(" < ")[0], comments=True)
            files: list[str] = []
            while words[:1] == ["-f"]:
                path: pathlib.Path = (source.parent / words[1]).resolve()
                files.append(path.relative_to(EXAMPLES).as_posix())
                words = words[2:]
            demo: dict[str, Any] = {
                "topic": source.relative_to(EXAMPLES).parts[0],
                "name": pathlib.Path(files[-1]).stem,
                "files": files,
                "arguments": words,
            }
            if demo not in demos:  # two C files may share an assembly file
                demos.append(demo)
    return demos


def build_c_programs(demos: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The demos whose C is in SpimC, so that spimcc can compile them.

    Args:
        demos: what build_demos returned.

    Returns:
        list[dict[str, Any]]: each has its ``topic``, ``file`` (the C, from
        ``examples/src``) and ``arguments``.
    """
    # Which C is outside SpimC is written down once, where spimcc is tested.
    path: pathlib.Path = EXAMPLES / "lang" / "spimcc" / "test_spimcc.py"
    refused: set[str] = {
        ast.literal_eval(key)
        for node in ast.parse(path.read_text()).body
        if isinstance(node, ast.AnnAssign)
        and isinstance(node.target, ast.Name)
        and node.target.id == "REFUSED"
        and isinstance(node.value, ast.Dict)
        for key in node.value.keys
        if key is not None
    }
    programs: dict[str, dict[str, Any]] = {}
    for demo in demos:
        # The demo's own assembly has its C beside it; a later step of the same demo
        # ("subrountines-2.asm") does not.
        file: str = str(pathlib.PurePosixPath(demo["files"][-1]).with_suffix(".c"))
        if file not in refused and (EXAMPLES / file).exists():
            programs.setdefault(
                file,
                {
                    "topic": demo["topic"],
                    "file": file,
                    "arguments": demo["arguments"],
                },
            )
    return list(programs.values())


def c_string(text: str) -> str:
    r"""Text as a C string literal.

    Example:
        >>> print(c_string('a "b"\n'))
        "a \"b\"\n"
    """
    escaped: str = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


def c_strings(texts: list[str]) -> str:
    """An array of C strings with a null after the last."""
    items: str = "".join(f"{c_string(text)}, " for text in texts)
    return f"(const char* const[]){{{items}nullptr}}"


def as_c(pages: dict[str, Page], demos: list[dict[str, Any]]) -> str:
    """The pages and the demos as the C source ``gui/pages.h`` declares."""
    lines: list[str] = [
        "/* GENERATED by tools/gen_gui_pages.py -- do not edit; run `make generate`.",
        "   The explanation pages and the list of demos (pages.h). */",
        "",
        "/* clang-format off */",
        "",
        '#include "pages.h"',
        "",
        "const explanation_page explanation_pages[] = {",
    ]
    for name, page in sorted(pages.items(), key=lambda item: item[0].encode()):
        cells: list[str] = [cell for row in page.table for cell in row]
        lines += [
            f"    {{.id = {c_string(name)},",
            f"     .title = {c_string(page.title)},",
            f"     .summary = {c_string(page.summary)},",
            f"     .paragraphs = {c_strings(page.text)},",
            f"     .cells = {c_strings(cells)},",
            f"     .row_count = {len(page.table)},",
            f"     .column_count = {len(page.table[0]) if page.table else 0},",
            f"     .see = {c_strings(page.see)}}},",
        ]
    lines += [
        "};",
        "const int explanation_page_count =",
        "    (int)(sizeof explanation_pages / sizeof explanation_pages[0]);",
        "",
        "const demo_program demo_programs[] = {",
    ]
    for demo in demos:
        lines += [
            f"    {{.topic = {c_string(demo['topic'])},",
            f"     .name = {c_string(demo['name'])},",
            f"     .files = {c_strings(demo['files'])},",
            f"     .file_count = {len(demo['files'])},",
            f"     .arguments = {c_strings(demo['arguments'])},",
            f"     .argument_count = {len(demo['arguments'])}}},",
        ]
    lines += [
        "};",
        "const int demo_program_count =",
        "    (int)(sizeof demo_programs / sizeof demo_programs[0]);",
        "",
        "const c_program c_programs[] = {",
    ]
    for program in build_c_programs(demos):
        lines += [
            f"    {{.topic = {c_string(program['topic'])},",
            f"     .file = {c_string(program['file'])},",
            f"     .arguments = {c_strings(program['arguments'])},",
            f"     .argument_count = {len(program['arguments'])}}},",
        ]
    lines += [
        "};",
        "const int c_program_count =",
        "    (int)(sizeof c_programs / sizeof c_programs[0]);",
    ]
    return "\n".join(lines) + "\n"


def main() -> int:
    """Write the files, or compare them.

    Returns:
        int: the exit status.
    """
    parser: argparse.ArgumentParser = argparse.ArgumentParser(
        description=__doc__.splitlines()[0],
    )
    parser.add_argument("--check", action="store_true", help="write nothing; compare")
    check: bool = parser.parse_args().check
    pages: dict[str, Page] = build_pages()
    demos: list[dict[str, Any]] = build_demos()
    outputs: dict[pathlib.Path, str] = {
        GUI / "pages.json": json.dumps(
            {name: dataclasses.asdict(page) for name, page in pages.items()},
            ensure_ascii=False,
            indent=1,
        )
        + "\n",
        GUI / "pages.html": as_html(pages),
        GUI / "demos.json": json.dumps(demos, ensure_ascii=False, indent=1) + "\n",
        REPO / "gui" / "pages.c": as_c(pages, demos),
    }
    status: int = 0
    for path, content in outputs.items():
        if check and (not path.exists() or path.read_text() != content):
            print(f"{path.relative_to(REPO)} is out of date: run `make generate`")
            status = 1
        elif not check:
            path.write_text(content)
        else:
            pass  # up to date
    return status


if __name__ == "__main__":
    sys.exit(main())
