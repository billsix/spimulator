#!/usr/bin/env python3
"""Generate every opcode table in the repo from include/opcodes.tsv.

``include/opcodes.tsv`` lists every MIPS instruction, assembler
pseudo-instruction, assembler directive and REPL command spimulator knows,
and ``include/opcode-types.tsv`` the operand-shape tags its rows carry. This
tool writes, from those two files, every table that needs them; the list is
``OUTPUTS`` below. The generated files are committed, so building needs no
generator; the image build and a meson test run this tool with ``--check``,
which fails when a committed file differs from what the data files produce.

Usage::

    tools/gen_opcodes.py           # rewrite every generated file
    tools/gen_opcodes.py --check   # exit 1 if any is out of date

Developers run it through ``make generate``. C output is formatted with
clang-format and the repo's ``.clang-format``; the other languages are
written in their final form.
"""

import argparse
import dataclasses
import difflib
import itertools
import json
import pathlib
import subprocess
import sys
from collections.abc import Callable, Iterator, Mapping, Sequence

REPO: pathlib.Path = pathlib.Path(__file__).resolve().parents[1]
OPCODES_TSV: pathlib.Path = REPO / "include" / "opcodes.tsv"
TYPES_TSV: pathlib.Path = REPO / "include" / "opcode-types.tsv"
# tokens.h numbers these structural/literal tokens from 256, then one per row.
STRUCTURAL_TOKENS: tuple[str, ...] = (
    "TOKEN_EOF",
    "TOKEN_NEWLINE",
    "TOKEN_INTEGER",
    "TOKEN_IDENTIFIER",
    "TOKEN_REGISTER",
    "TOKEN_FLOATING_POINT_REGISTER",
    "TOKEN_STRING",
    "TOKEN_FLOATING_POINT",
)
FIRST_KEYWORD_TOKEN: int = 256 + len(STRUCTURAL_TOKENS)
# The encoding of a directive or pseudo-instruction: no binary word decodes to it.
NO_ENCODING: int = -1
# Each comment in opcode-types.h is padded so the closing */ lines up.
TYPE_COMMENT_WIDTH: int = 26
DIFF_LINES_SHOWN: int = 40


def quoted(name: str) -> str:
    """A name as a double-quoted string literal, valid in C, Rust, Haskell and Python.

    Args:
        name: a printable-ASCII name (``read_table`` checks that).

    Returns:
        str: the literal, with ``\\`` and ``"`` escaped.

    Example:
        >>> quoted("add.s"), quoted('a"b')
        ('"add.s"', '"a\\\\"b"')
    """
    return '"' + name.replace("\\", "\\\\").replace('"', '\\"') + '"'


@dataclasses.dataclass(frozen=True, slots=True)
class Opcode:
    """One row of opcodes.tsv.

    Attributes:
        name: the mnemonic as written in assembly (``add``, ``.word``).
        symbol: the C token name (``TOKEN_ADD_OPCODE``).
        token: the token number, from the row's position.
        type_name: the operand-shape tag (``TARGET_REGISTER_ADDRESS_INSTRUCTION``).
        encoding_text: the fixed bits as the C source writes them
            (``0x00000020``, ``-1``).
        decodes: True on the row a shared encoding decodes to.
        comment: the row's note, or an empty string.
        group: the number of the blank-line-separated group it is in.
    """

    name: str
    symbol: str
    token: int
    type_name: str
    encoding_text: str
    decodes: bool
    comment: str
    group: int

    @property
    def encoding(self) -> int:
        """The fixed bits as a signed 32-bit value (-1 for no encoding).

        Returns:
            int: the value an ``int32_t`` holding the encoding has.
        """
        bits: int = int(self.encoding_text, 0) & 0xFFFFFFFF
        return bits - (1 << 32) if bits & 0x80000000 else bits


@dataclasses.dataclass(frozen=True, slots=True)
class OpType:
    """One row of opcode-types.tsv.

    Attributes:
        name: the tag (``TARGET_REGISTER_ADDRESS_INSTRUCTION``).
        value: its number.
        comment: an example of the operand list, or an empty string.
        category: the tree-sitter grammar's keyword category for the tag
            (``KEYWORDS.RT_ADDR`` in ``tree-sitter/grammar.js``).
        group: the number of the blank-line-separated group it is in.
    """

    name: str
    value: int
    comment: str
    category: str
    group: int


@dataclasses.dataclass(frozen=True, slots=True)
class Table:
    """Both data files, read and checked.

    Attributes:
        opcodes: every row of opcodes.tsv, in file order.
        types: every row of opcode-types.tsv, in file order.
    """

    opcodes: tuple[Opcode, ...]
    types: tuple[OpType, ...]

    def decode_rows(self) -> list[Opcode]:
        """One row per distinct encoding, sorted by encoding: the decode table.

        Where several rows share an encoding, the one marked in the decode
        column is chosen. Directives and pseudo-instructions (encoding -1) are
        left out: no decode key is -1.

        Returns:
            list[Opcode]: the rows a binary word can decode to.
        """
        return sorted(
            (
                row
                for row in self.opcodes
                if row.encoding != NO_ENCODING
                and (
                    row.decodes
                    or sum(other.encoding == row.encoding for other in self.opcodes)
                    == 1
                )
            ),
            key=lambda row: row.encoding,
        )


def read_table() -> Table:
    """Read both data files and check the rules the generated code relies on.

    Returns:
        Table: the checked rows.

    Raises:
        ValueError: when a row is malformed, the names are not in strictly
            increasing byte order (the scanner searches them with bsearch),
            a name, token or tag repeats, a row names an unknown tag, or a
            shared encoding does not have exactly one row marked to decode.
    """

    def data_lines(path: pathlib.Path) -> Iterator[tuple[int, list[str]]]:
        """The rows of a data file as (group, fields), skipping ``#`` comment lines.

        Args:
            path: a ``.tsv`` data file.

        Yields:
            tuple[int, list[str]]: the group number and the tab-separated fields
            of each row; an empty line starts the next group.
        """
        group: int = 0
        for line in path.read_text().split("\n"):
            if line.startswith("#"):
                continue
            elif not line:
                group += 1
                continue
            else:
                yield group, line.split("\t")

    types: list[OpType] = []
    for group, fields in data_lines(TYPES_TSV):
        match fields:
            case [name, value, comment, category]:
                types.append(OpType(name, int(value), comment, category, group))
            case _:
                raise ValueError(f"{TYPES_TSV.name}: bad row {fields!r}")
    known: set[str] = {t.name for t in types}
    opcodes: list[Opcode] = []
    for group, fields in data_lines(OPCODES_TSV):
        match fields:
            case [name, symbol, type_name, encoding_text, decode, comment] if (
                decode in ("", "*")
            ):
                if type_name not in known:
                    raise ValueError(
                        f"{OPCODES_TSV.name}: {name}: unknown type {type_name}"
                    )
                opcodes.append(
                    Opcode(
                        name,
                        symbol,
                        FIRST_KEYWORD_TOKEN + len(opcodes),
                        type_name,
                        encoding_text,
                        decode == "*",
                        comment,
                        group,
                    )
                )
            case _:
                raise ValueError(f"{OPCODES_TSV.name}: bad row {fields!r}")
    names: list[bytes] = [row.name.encode() for row in opcodes]
    if any(a >= b for a, b in itertools.pairwise(names)):
        raise ValueError(
            f"{OPCODES_TSV.name}: names are not in strictly increasing order"
        )
    elif len({row.symbol for row in opcodes}) != len(opcodes) or len(known) != len(
        types
    ):
        raise ValueError("a token or a type tag is listed twice")
    elif len({t.value for t in types}) != len(types):
        # Python's IntEnum would make the second of two equal values an alias.
        raise ValueError(f"{TYPES_TSV.name}: a type value is listed twice")
    elif any(not row.name.isascii() or not row.name.isprintable() for row in opcodes):
        raise ValueError(f"{OPCODES_TSV.name}: a name is not printable ASCII")
    else:
        for encoding, rows in itertools.groupby(
            sorted(opcodes, key=lambda row: row.encoding),
            key=lambda row: row.encoding,
        ):
            group_rows: list[Opcode] = list(rows)
            marked: int = sum(row.decodes for row in group_rows)
            if encoding == NO_ENCODING:
                if marked:
                    raise ValueError(
                        f"{OPCODES_TSV.name}: a row with encoding -1 is marked '*';"
                        " no binary word decodes to a directive or pseudo-instruction"
                    )
            elif (len(group_rows) > 1 and marked != 1) or (
                len(group_rows) == 1 and marked
            ):
                raise ValueError(
                    f"{OPCODES_TSV.name}: encoding {encoding:#x} needs exactly one row marked"
                    f" '*' in the decode column when rows share it, and none otherwise"
                )
        return Table(tuple(opcodes), tuple(types))


def clang_format(text: str, path: str) -> str:
    """Format C text with clang-format and the repo's style, as if it were at path.

    Args:
        text: the C source.
        path: the repo-relative path it will be written to.

    Returns:
        str: the formatted source.
    """
    done: subprocess.CompletedProcess[str] = subprocess.run(
        ["clang-format", f"--assume-filename={path}"],
        input=text,
        capture_output=True,
        text=True,
        cwd=REPO,
        check=True,
    )
    return done.stdout


def ruff_format(text: str, path: str) -> str:
    """Format Python text with ruff and the Python port's settings, as if it were at path.

    Args:
        text: the Python source.
        path: the repo-relative path it will be written to.

    Returns:
        str: the formatted source.
    """
    done: subprocess.CompletedProcess[str] = subprocess.run(
        ["ruff", "format", f"--stdin-filename={path}", "-"],
        input=text,
        capture_output=True,
        text=True,
        cwd=REPO / "port" / "python",
        check=True,
    )
    return done.stdout


def rustfmt(text: str) -> str:
    """Format Rust text with rustfmt and the Rust port's settings.

    Args:
        text: the Rust source.

    Returns:
        str: the formatted source.
    """
    done: subprocess.CompletedProcess[str] = subprocess.run(
        ["rustfmt", "--edition", "2021", "--emit", "stdout"],
        input=text,
        capture_output=True,
        text=True,
        cwd=REPO / "port" / "rust",
        check=True,
    )
    return done.stdout


OPCODE_TYPES_H_PREAMBLE: str = """/* SPIM S20 MIPS simulator.
   Operand-shape type tags of the opcode table.
   GENERATED by tools/gen_opcodes.py from include/opcode-types.tsv -- do
   not edit; change the .tsv and run `make generate`.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef OP_TYPES_H
#define OP_TYPES_H

#include <stdint.h>

/* Each row of include/opcodes.tsv carries one of these tags in its type
   column.  The tables generated from it (opcode-tables.h) key
   per-instruction handling on the value.  uint8_t-backed — values fit in
   0..42.

   Naming scheme: each tag spells the operand list as the student
   writes it in assembly, left to right, with each MIPS register field
   written out (rd is the destination register, rs the source register,
   rt the target register; for floating point fd, fs, ft and fr):

       DESTINATION_REGISTER_SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION
           add   rd, rs, rt
       TARGET_REGISTER_SOURCE_REGISTER_IMMEDIATE_INSTRUCTION
           addiu rt, rs, imm16
       TARGET_REGISTER_ADDRESS_INSTRUCTION
           lw    rt, address
       DESTINATION_REGISTER_TARGET_REGISTER_SHIFT_AMOUNT_INSTRUCTION
           sll   rd, rt, shamt
       BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION
           beq   rs, rt, label

   COPROCESSOR_REGISTER is a coprocessor register operand (the
   mfc0/mtc1 family). MOVE_CONDITIONAL and FLOATING_POINT_MOVE_CONDITIONAL
   are the conditional moves on the floating-point condition code;
   J_TYPE covers `<op> label` or `<op> reg` jumps; NO_ARGUMENT covers
   `<op>` alone (syscall, nop) or `<op> imm` (break N). */
typedef enum opcode_type : uint8_t {
"""


def opcode_types_h(table: Table) -> str:
    """``include/opcode-types.h``: the C ``opcode_type`` enum.

    Args:
        table: the data.

    Returns:
        str: the file's text.
    """

    def grouped[T: (Opcode, OpType)](
        rows: Sequence[T], render: Callable[[T], str]
    ) -> list[str]:
        """Render rows one per line, with a blank line between groups.

        Args:
            rows: the rows, in file order.
            render: the text of one row.

        Returns:
            list[str]: the lines.
        """
        return [
            line
            for index, row in enumerate(rows)
            for line in ([""] if index and row.group != rows[index - 1].group else [])
            + [render(row)]
        ]

    def entry_line(entry: OpType) -> str:
        """One enumerator, with its padded comment.

        Args:
            entry: the tag.

        Returns:
            str: the line, before formatting.
        """
        comment: str = (
            f" /* {entry.comment.ljust(TYPE_COMMENT_WIDTH)} */" if entry.comment else ""
        )
        return f"  {entry.name} = {entry.value},{comment}"

    return clang_format(
        OPCODE_TYPES_H_PREAMBLE
        + "\n".join(grouped(table.types, entry_line))
        + "\n} opcode_type;\n\n#endif /* OP_TYPES_H */\n",
        "include/opcode-types.h",
    )


def haskell_opcodes(table: Table) -> str:
    """``port/haskell/src/Opcodes.hs``: the Haskell port's opcode table.

    Args:
        table: the data.

    Returns:
        str: the module's text.
    """

    def haskell_encoding(row: Opcode) -> str:
        """A row's encoding as a Haskell ``Int32`` expression.

        The C source writes encodings as unsigned hex, which wrap as an int32_t.

        Args:
            row: the row.

        Returns:
            str: ``(-1)`` or ``(fromIntegral (0x... :: Integer))``.
        """
        return (
            "(-1)"
            if row.encoding_text == "-1"
            else f"(fromIntegral ({row.encoding_text} :: Integer))"
        )

    def signed_encoding(row: Opcode) -> int:
        """A row's encoding as the ``Int32`` that GHCi shows.

        Args:
            row: the row.

        Returns:
            int: the encoding, wrapped to a signed 32-bit value.
        """
        unsigned: int = int(row.encoding_text, 0) & 0xFFFFFFFF
        return unsigned - (1 << 32) if unsigned >= 1 << 31 else unsigned

    rows: tuple[Opcode, ...] = table.opcodes
    decode: list[Opcode] = table.decode_rows()

    def row_text(row: Opcode) -> str:
        """One ``OpRow`` value.

        Args:
            row: the row.

        Returns:
            str: the Haskell expression.
        """
        return f"OpRow {quoted(row.name)} {row.symbol} {row.type_name} {haskell_encoding(row)}"

    lines: list[str] = [
        "-- | GENERATED by tools/gen_opcodes.py from include/opcodes.tsv -- do not edit.",
        "--",
        "-- Regenerate (from the repo root): make generate",
        "--",
        "-- Every keyword the C engine knows -- instructions, pseudo-instructions",
        "-- and assembler directives -- in the order of opcodes.tsv.  The C engine",
        "-- numbers these tokens from 264 upward in this order (tokens.h); the",
        "-- numbers appear in the -print-ast output, so 'opcodeToken' keeps them.",
        "module Opcodes",
        "  ( Opcode (..)",
        "  , OpRow (..)",
        "  , opcodeRows",
        "  , opcodeDecodeRows",
        "  , opcodeToken",
        "  , firstOpcodeToken",
        "  ) where",
        "",
        "import Data.Int (Int32)",
        "import OpcodeTypes (OpType (..))",
        "",
        "-- | One constructor per row of opcodes.tsv, named like the C token.",
        "--",
        "-- >>> [minBound, maxBound] :: [Opcode]",
        f"-- [{rows[0].symbol},{rows[-1].symbol}]",
        "-- >>> length [minBound .. maxBound :: Opcode]",
        f"-- {len(rows)}",
        "data Opcode",
        *[
            ("  = " if i == 0 else "  | ") + f"{row.symbol} -- ^ @{row.name}@"
            for i, row in enumerate(rows)
        ],
        "  deriving (Eq, Ord, Show, Enum, Bounded)",
        "",
        "-- | A row of the table: the mnemonic, its token, its operand shape,",
        "-- and its binary encoding (-1 for directives and pseudo-ops).",
        "--",
        "-- >>> [(rowName row, rowOpcode row, rowType row, rowEncoding row) | row <- take 1 opcodeRows]",
        f"-- [({quoted(rows[0].name)},{rows[0].symbol},{rows[0].type_name},{signed_encoding(rows[0])})]",
        "data OpRow = OpRow",
        "  { rowName :: String -- ^ the mnemonic as written in assembly",
        "  , rowOpcode :: Opcode -- ^ its token",
        "  , rowType :: OpType -- ^ the shape of its operands",
        "  , rowEncoding :: Int32 -- ^ its fixed bits, -1 if it has none",
        "  }",
        "",
        "-- | The token number of the first row (tokens.h: 256 + 8 structural tokens).",
        "--",
        "-- >>> firstOpcodeToken",
        f"-- {FIRST_KEYWORD_TOKEN}",
        "firstOpcodeToken :: Int",
        f"firstOpcodeToken = {FIRST_KEYWORD_TOKEN}",
        "",
        "-- | The C engine's integer token for an opcode.",
        "--",
        "-- >>> map opcodeToken [minBound, maxBound]",
        f"-- [{rows[0].token},{rows[-1].token}]",
        "opcodeToken :: Opcode -> Int",
        "opcodeToken op = firstOpcodeToken + fromEnum op",
        "",
        "-- | All rows, in the order of opcodes.tsv (which is alphabetical).",
        "--",
        "-- >>> length opcodeRows",
        f"-- {len(rows)}",
        "-- >>> map rowOpcode opcodeRows == [minBound .. maxBound]",
        "-- True",
        "opcodeRows :: [OpRow]",
        "opcodeRows =",
        *[("  [ " if i == 0 else "  , ") + row_text(row) for i, row in enumerate(rows)],
        "  ]",
        "",
        "-- | The decode table: one row per binary encoding, sorted by encoding as",
        "-- a signed 32-bit value.  Where several rows share an encoding, it holds",
        "-- the one opcodes.tsv's decode column marks.",
        "--",
        "-- >>> length opcodeDecodeRows",
        f"-- {len(decode)}",
        "-- >>> let encodings = map rowEncoding opcodeDecodeRows :: [Int32]",
        "-- >>> and (zipWith (<) encodings (drop 1 encodings))",
        "-- True",
        "opcodeDecodeRows :: [OpRow]",
        "opcodeDecodeRows =",
        *[
            ("  [ " if i == 0 else "  , ") + row_text(row)
            for i, row in enumerate(decode)
        ],
        "  ]",
    ]
    return "\n".join(lines) + "\n"


def haskell_opcode_types(table: Table) -> str:
    """``port/haskell/src/OpcodeTypes.hs``: the operand-shape tags as a Haskell type.

    Args:
        table: the data.

    Returns:
        str: the module's text.
    """
    lines: list[str] = [
        "-- | GENERATED by tools/gen_opcodes.py from include/opcode-types.tsv -- do not edit.",
        "--",
        "-- Operand-shape tags for the rows of the opcode table (C: include/opcode-types.h).",
        "-- Each tag spells the operand list as the student writes it, left to right:",
        "-- 'TARGET_REGISTER_ADDRESS_INSTRUCTION' is @lw rt, address@.",
        "-- The constructor names are the C enumerator names, so the two sources can",
        "-- be read side by side.",
        "module OpcodeTypes (OpType (..)) where",
        "",
        "-- | The operand shape of one keyword.",
        "--",
        f"-- >>> [{table.types[0].name}, {table.types[1].name}]",
        f"-- [{table.types[0].name},{table.types[1].name}]",
        f"-- >>> {table.types[0].name} == {table.types[1].name}",
        "-- False",
        "data OpType",
        *[
            ("  = " if i == 0 else "  | ")
            + entry.name
            + (f" -- ^ @{entry.comment}@" if entry.comment else "")
            for i, entry in enumerate(table.types)
        ],
        "  deriving (Eq, Show)",
    ]
    return "\n".join(lines) + "\n"


def rust_variant(name: str) -> str:
    """A C enumerator name as a Rust enum variant.

    ``TARGET_REGISTER_ADDRESS_INSTRUCTION`` is ``TargetRegisterAddressInstruction``.

    Args:
        name: the C name.

    Returns:
        str: the CamelCase name.
    """
    return "".join(part.capitalize() for part in name.split("_"))


def rust_opcodes_table(table: Table) -> str:
    """``port/rust/src/opcodes_table.rs``: the Rust port's opcode table.

    Args:
        table: the data.

    Returns:
        str: the module's text.
    """
    rows: tuple[Opcode, ...] = table.opcodes
    decode: list[Opcode] = table.decode_rows()
    lines: list[str] = [
        "// GENERATED by tools/gen_opcodes.py from include/opcodes.tsv.",
        "// Do not edit by hand: change opcodes.tsv and run `make generate`.",
        "",
        "//! The opcode table: every instruction, pseudo-instruction and",
        "//! directive the assembler knows, in the order of `include/opcodes.tsv`.",
        "",
        "use crate::opcode_types::OpType;",
        "use crate::opcodes::OpcodeRow;",
        "",
        "/// Every row of `include/opcodes.tsv`: mnemonic, token, operand shape and",
        "/// binary encoding (`-1` for directives and pseudo-instructions).  The",
        "/// token of row `i` is `FIRST_KEYWORD_TOKEN + i`, as in `tokens.h`.",
        "///",
        "/// # Examples",
        "///",
        "/// ```",
        "/// use spimulator::opcodes::{FIRST_KEYWORD_TOKEN, OPCODE_ROWS};",
        f"/// assert_eq!(OPCODE_ROWS.len(), {len(rows)});",
        f"/// assert_eq!(OPCODE_ROWS[0].name, {quoted(rows[0].name)});",
        "/// assert_eq!(OPCODE_ROWS[0].token, FIRST_KEYWORD_TOKEN);",
        f"/// assert_eq!(OPCODE_ROWS[{len(rows) - 1}].name, {quoted(rows[-1].name)});",
        "/// ```",
        "#[rustfmt::skip]",
        f"pub const OPCODE_ROWS: [OpcodeRow; {len(rows)}] = [",
        *[
            f"    OpcodeRow {{ name: {quoted(row.name)}, token: {row.token}, op_type: OpType::"
            f"{rust_variant(row.type_name)}, encoding: {row.encoding} }},"
            for row in rows
        ],
        "];",
        "",
        *[
            line
            for row in rows
            for line in (
                f"/// The token of `{row.name}`.",
                f"pub const {row.symbol}: i32 = {row.token};",
            )
        ],
        "",
        "/// Binary encoding -> token, one entry per encoding, sorted by encoding.",
        "/// Where several rows share an encoding, the entry is the row",
        "/// `include/opcodes.tsv`'s decode column marks.",
        "///",
        "/// # Examples",
        "///",
        "/// ```",
        f"/// use spimulator::opcodes::{{DECODE_TABLE, {decode[0].symbol}}};",
        f"/// assert_eq!(DECODE_TABLE.len(), {len(decode)});",
        f"/// assert_eq!(DECODE_TABLE[0], ({decode[0].encoding}, {decode[0].symbol})); // {decode[0].name}",
        "/// assert!(DECODE_TABLE.windows(2).all(|pair: &[(i32, i32)]| pair[0].0 < pair[1].0));",
        "/// ```",
        "#[rustfmt::skip]",
        f"pub const DECODE_TABLE: [(i32, i32); {len(decode)}] = [",
        *[f"    ({row.encoding}, {row.token}), // {row.name}" for row in decode],
        "];",
    ]
    return "\n".join(lines) + "\n"


def rust_opcode_types(table: Table) -> str:
    """``port/rust/src/opcode_types.rs``: the operand-shape tags as a Rust enum.

    Args:
        table: the data.

    Returns:
        str: the module's text.
    """
    # The row the enum's example looks up: the first instruction, not a directive.
    first_row: Opcode = next(row for row in table.opcodes if row.encoding != -1)
    lines: list[str] = [
        "// GENERATED by tools/gen_opcodes.py from include/opcode-types.tsv.",
        "// Do not edit by hand: change opcode-types.tsv and run `make generate`.",
        "",
        "//! Operand-shape tags of the opcode table (`include/opcode-types.h`).",
        "//!",
        "//! Every row of the opcode table carries one of these tags.  The parser",
        "//! uses it to know which operands to read, the encoder and decoder to know",
        "//! where each field lives in the 32-bit word, and the disassembler to know",
        "//! how to print the instruction.  Each name spells the operand list as the",
        "//! student writes it: `DestinationRegisterSourceRegisterTargetRegisterInstruction`",
        "//! is `add rd, rs, rt`.",
        "",
        "/// The operand shape of an opcode-table row.",
        "///",
        "/// # Examples",
        "///",
        "/// ```",
        "/// use spimulator::opcode_types::OpType;",
        f"/// use spimulator::opcodes::{{token_type, {first_row.symbol}}};",
        f"/// let shape: Option<OpType> = token_type({first_row.symbol}); // {first_row.name}",
        f"/// assert_eq!(shape, Some(OpType::{rust_variant(first_row.type_name)}));",
        "/// ```",
        "#[derive(Clone, Copy, Debug, PartialEq, Eq)]",
        "pub enum OpType {",
        *[
            line
            for entry in table.types
            for line in ([f"    /// `{entry.comment}`."] if entry.comment else [])
            + [f"    {rust_variant(entry.name)},"]
        ],
        "}",
    ]
    return "\n".join(lines) + "\n"


def python_opcode_table(table: Table) -> str:
    """``port/python/spimulator_py/opcode_table.py``: the Python port's opcode table.

    Args:
        table: the data.

    Returns:
        str: the module's text, as ruff formats it.
    """
    first_type: OpType = table.types[0]
    second_type: OpType = table.types[1]
    first_row: Opcode = table.opcodes[0]
    last_row: Opcode = table.opcodes[-1]
    lines: list[str] = [
        '"""The opcode table: GENERATED by tools/gen_opcodes.py -- do not edit.',
        "",
        "Generated from include/opcodes.tsv and include/opcode-types.tsv; regenerate",
        "from the repo root with ``make generate``. ``Tok`` numbers the keyword tokens",
        "as include/tokens.h does (the eight structural tokens come first, from 256).",
        "",
        "Example:",
        "    >>> len(ROWS), len(DECODE)",
        f"    ({len(table.opcodes)}, {len(table.decode_rows())})",
        '"""',
        "",
        "import enum",
        "",
        "",
        "class OpType(enum.IntEnum):",
        '    """The operand-shape tags (C: include/opcode-types.h).',
        "",
        "    Example:",
        f"        >>> OpType.{second_type.name}.value, OpType({first_type.value}).name",
        f"        ({second_type.value}, '{first_type.name}')",
        '    """',
        "",
        *[
            f"    {entry.name} = {entry.value}"
            + (f"  # {entry.comment}" if entry.comment else "")
            for entry in table.types
        ],
        "",
        "",
        "class Tok(enum.IntEnum):",
        '    """The keyword tokens, named like the C tokens without ``TOKEN_``.',
        "",
        "    Example:",
        f"        >>> Tok.{first_row.symbol.removeprefix('TOKEN_')}.value, Tok({last_row.token}).name",
        f"        ({first_row.token}, '{last_row.symbol.removeprefix('TOKEN_')}')",
        '    """',
        "",
        *[
            f"    {row.symbol.removeprefix('TOKEN_')} = {row.token}"
            for row in table.opcodes
        ],
        "",
        "",
        "ROWS: tuple[tuple[str, Tok, OpType, int], ...] = (",
        *[
            f"    ({quoted(row.name)}, Tok.{row.symbol.removeprefix('TOKEN_')}, OpType.{row.type_name}, {row.encoding}),"
            for row in table.opcodes
        ],
        ")",
        '"""Every row, in file order: mnemonic, token, operand shape, encoding (-1: none)."""',
        "",
        "DECODE: tuple[tuple[int, Tok], ...] = (",
        *[
            f"    ({row.encoding}, Tok.{row.symbol.removeprefix('TOKEN_')}),"
            for row in table.decode_rows()
        ],
        ")",
        '"""Encoding -> token, one entry per encoding, sorted; ties as the decode column marks."""',
    ]
    return "\n".join(lines) + "\n"


def tree_sitter_keyword_lists(table: Table) -> str:
    """``tree-sitter/scripts/keyword-lists.js``: the grammar's keywords, by category.

    Each operand-shape tag has a category, the fourth column of opcode-types.tsv
    (``TARGET_REGISTER_ADDRESS_INSTRUCTION`` is ``RT_ADDR``, ``PSEUDO_OP`` is
    ``PSEUDO``). The categories are listed in name order, each with its
    mnemonics in name order; ``grammar.js`` builds its keyword rules from them.

    Args:
        table: the data.

    Returns:
        str: the module's text.
    """
    category_of: dict[str, str] = {entry.name: entry.category for entry in table.types}

    def category(type_name: str) -> str:
        """The grammar's name for an operand-shape tag.

        Args:
            type_name: the tag.

        Returns:
            str: the category name.
        """
        return category_of[type_name]

    used: list[str] = sorted(
        {row.type_name for row in table.opcodes},
        key=lambda name: category_of[name],
    )
    lines: list[str] = [
        "/* Generated from include/opcodes.tsv by tools/gen_opcodes.py",
        " * (make generate) — do not edit by hand. */",
        "",
        "module.exports = {",
        *[
            f"  {category(type_name)}: ["
            + ", ".join(
                json.dumps(row.name)
                for row in sorted(table.opcodes, key=lambda r: r.name)
                if row.type_name == type_name
            )
            + "],"
            for type_name in used
        ],
        "};",
    ]
    return "\n".join(lines) + "\n"


C_LICENSE: str = """   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */
"""


def tokens_h(table: Table) -> str:
    """``include/tokens.h``: the C engine's ``TOKEN_*`` token enum.

    Args:
        table: the data.

    Returns:
        str: the file's text.
    """
    text: str = (
        "/* SPIM S20 MIPS simulator.\n"
        "   TOKEN_* token enum shared by the scanner, parser, and runtime.\n"
        "   GENERATED by tools/gen_opcodes.py from include/opcodes.tsv -- do not\n"
        "   edit; change the .tsv and run `make generate`.\n"
        "\n"
        "   Eight structural/literal tokens come first, from 256, so they don't\n"
        "   collide with single-character punctuation tokens like '+', ',', '('\n"
        "   which the scanner returns as their own ASCII value.  Then one keyword\n"
        "   token per row of opcodes.tsv, in its order.  The numbers appear in\n"
        "   -print-ast output (INST_R op=268), and the ports number their tokens\n"
        "   the same way.\n" + C_LICENSE + "\n"
        "#ifndef TOKENS_H\n#define TOKENS_H\n\n#include <stdint.h>\n\nenum : int32_t {\n"
        "  /* Structural / literal tokens. */\n"
        + f"  {STRUCTURAL_TOKENS[0]} = 256,\n"
        + "".join(f"  {name},\n" for name in STRUCTURAL_TOKENS[1:])
        + "\n"
        "  /* One keyword token per row of opcodes.tsv. */\n"
        + "".join(f"  {row.symbol},\n" for row in table.opcodes)
        + "};\n\n#endif /* TOKENS_H */\n"
    )
    return clang_format(text, "include/tokens.h")


def opcode_tables_h(table: Table) -> str:
    """``include/opcode-tables.h``: the declarations of the C engine's opcode tables.

    Args:
        table: the data.

    Returns:
        str: the file's text.
    """
    text: str = (
        "/* SPIM S20 MIPS simulator.\n"
        "   The opcode tables: every instruction, pseudo-instruction, directive\n"
        "   and REPL command, as the scanner, parser, assembler and disassembler\n"
        "   look them up (with map_string_to_name_value_value and\n"
        "   map_integer_to_name_value_value, which bsearch them).\n"
        "   GENERATED by tools/gen_opcodes.py from include/opcodes.tsv -- do not\n"
        "   edit; change the .tsv and run `make generate`.\n" + C_LICENSE + "\n"
        "#ifndef OPCODE_TABLES_H\n#define OPCODE_TABLES_H\n\n"
        '#include "spim-utils.h" /* name_value_value */\n\n'
        "/* The number of rows of opcodes.tsv. */\n"
        f"constexpr int OPCODE_COUNT = {len(table.opcodes)};\n\n"
        "/* The number of distinct encodings: the rows of opcode_decode_table. */\n"
        f"constexpr int OPCODE_DECODE_COUNT = {len(table.decode_rows())};\n\n"
        "/* {name, token, opcode_type} per row, in opcodes.tsv's order, which is sorted\n"
        "   both by name (the scanner's keyword search) and by token (a token's\n"
        "   mnemonic and operand shape). */\n"
        "extern const name_value_value opcode_table[OPCODE_COUNT];\n\n"
        "/* {name, token, encoding}: the fixed bits the assembler emits for a\n"
        "   token, sorted by token. */\n"
        "extern const name_value_value opcode_encoding_table[OPCODE_COUNT];\n\n"
        "/* {name, encoding, token}: the token a binary encoding decodes to, one\n"
        "   row per encoding, sorted by encoding.  Where several rows share an\n"
        "   encoding, opcodes.tsv's decode column picks the row. */\n"
        "extern const name_value_value opcode_decode_table[OPCODE_DECODE_COUNT];\n\n"
        "#endif /* OPCODE_TABLES_H */\n"
    )
    return clang_format(text, "include/opcode-tables.h")


def opcode_tables_c(table: Table) -> str:
    """``src/opcode-tables.c``: the C engine's opcode tables.

    Args:
        table: the data.

    Returns:
        str: the file's text.
    """

    def c_encoding(row: Opcode) -> str:
        """A row's encoding as a C ``int`` expression, as the C source writes it.

        Args:
            row: the row.

        Returns:
            str: ``-1`` or ``(int)0x...``.
        """
        return "-1" if row.encoding_text == "-1" else f"(int){row.encoding_text}"

    text: str = (
        "/* SPIM S20 MIPS simulator.\n"
        "   The opcode tables (declared and described in opcode-tables.h).\n"
        "   GENERATED by tools/gen_opcodes.py from include/opcodes.tsv -- do not\n"
        "   edit; change the .tsv and run `make generate`.\n" + C_LICENSE + "\n"
        '#include "opcode-tables.h"\n#include "opcode-types.h"\n#include "tokens.h"\n\n'
        "const name_value_value opcode_table[OPCODE_COUNT] = {\n"
        + "".join(
            f"    {{.name = {quoted(row.name)}, .value1 = {row.symbol}, .value2 = {row.type_name}}},\n"
            for row in table.opcodes
        )
        + "};\n\nconst name_value_value opcode_encoding_table[OPCODE_COUNT] = {\n"
        + "".join(
            f"    {{.name = {quoted(row.name)}, .value1 = {row.symbol}, .value2 = {c_encoding(row)}}},\n"
            for row in table.opcodes
        )
        + "};\n\nconst name_value_value opcode_decode_table[OPCODE_DECODE_COUNT] = {\n"
        + "".join(
            f"    {{.name = {quoted(row.name)}, .value1 = {c_encoding(row)}, .value2 = {row.symbol}}},\n"
            for row in table.decode_rows()
        )
        + "};\n"
    )
    return clang_format(text, "src/opcode-tables.c")


OUTPUTS: Mapping[str, Callable[[Table], str]] = {
    "include/tokens.h": tokens_h,
    "include/opcode-types.h": opcode_types_h,
    "include/opcode-tables.h": opcode_tables_h,
    "src/opcode-tables.c": opcode_tables_c,
    "port/haskell/src/Opcodes.hs": haskell_opcodes,
    "port/haskell/src/OpcodeTypes.hs": haskell_opcode_types,
    "port/rust/src/opcodes_table.rs": lambda table: rustfmt(rust_opcodes_table(table)),
    "port/rust/src/opcode_types.rs": lambda table: rustfmt(rust_opcode_types(table)),
    "port/python/spimulator_py/opcode_table.py": lambda table: ruff_format(
        python_opcode_table(table),
        "spimulator_py/opcode_table.py",
    ),
    "tree-sitter/scripts/keyword-lists.js": tree_sitter_keyword_lists,
}


def main() -> int:
    """Write every generated file, or with --check report the stale ones.

    Returns:
        int: 0, or 1 when --check found a file that differs.
    """
    parser: argparse.ArgumentParser = argparse.ArgumentParser(
        description=__doc__.split("\n")[0]
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="compare instead of writing",
    )
    options: argparse.Namespace = parser.parse_args()
    table: Table = read_table()
    stale: list[str] = []
    for path, render in OUTPUTS.items():
        wanted: str = render(table)
        target: pathlib.Path = REPO / path
        current: str = target.read_text() if target.exists() else ""
        if wanted == current:
            continue
        elif not options.check:
            target.write_text(wanted)
            print(f"wrote {path}")
            continue
        else:
            stale.append(path)
            diff: list[str] = list(
                difflib.unified_diff(
                    current.splitlines(),
                    wanted.splitlines(),
                    f"{path} (committed)",
                    f"{path} (generated)",
                    lineterm="",
                )
            )
            print(f"stale: {path}", file=sys.stderr)
            print("\n".join(diff[:DIFF_LINES_SHOWN]), file=sys.stderr)
            if len(diff) > DIFF_LINES_SHOWN:
                print(
                    f"... {len(diff) - DIFF_LINES_SHOWN} more diff lines",
                    file=sys.stderr,
                )
    if stale:
        print(
            f"{len(stale)} generated file(s) differ from include/opcodes.tsv and"
            " include/opcode-types.tsv. Run `make generate` and commit the result;"
            " never edit a generated file by hand.",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
