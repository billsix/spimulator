#!/usr/bin/env python3
"""Rewrite the plain integer types in the examples' assembly comments as sized ones.

The C that a comment quotes changes as ``convert_c.py`` changes a C comment, and so does
the "C type" column of each SYMBOL TABLE, whose columns are lined up again.  ``argc``
stays an ``int``, which C fixes.  Instructions are never touched.  A second run changes
nothing.

Usage:
    convert_asm.py FILE...
"""

import pathlib
import re
import sys

import convert_c

# A plain type's name in the "C type" column, where every word is C, and its sized name.
CELL: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"\b(?:unsigned char|uchar)\b"), "uint8_t"),
    (re.compile(r"\b(?:unsigned int|unsigned|uint)\b"), "uint32_t"),
    (re.compile(r"\b(?:int|long)\b"), "int32_t"),
]
# "#  -----+------+-----", the rule under a table's header.
RULE: re.Pattern[str] = re.compile(r"#\s*-+(\+-+)+$")


# "#  SYMBOL TABLE (routine: strcmp)": group 1 is the routine.
ROUTINE: re.Pattern[str] = re.compile(r"SYMBOL TABLE \(routine: (\w+)")
# In a standard function's table, the rows whose types its signature fixes.
SIGNATURE: set[str] = {
    "(return)",
    "byte",
    "character",
    "element_count",
    "element_size",
    "status",
    "value",
}


def convert_table(rows: list[str], fixed: set[str]) -> list[str]:
    """Rewrite one SYMBOL TABLE and line its columns up.

    Args:
        rows: The table's lines: the header, the rule, and each row.
        fixed: The variables whose types stay.

    Returns:
        The new lines; the same ones when no type changed.
    """
    cells: list[list[str]] = [row.split("|", 5) for row in rows]
    column: int = [cell.strip() for cell in cells[0]].index("C type")
    changed: bool = False
    for row in cells[2:]:
        if len(row) <= column:
            continue
        row[-1] = convert_c.replace(row[-1], convert_c.COMMENT)
        if row[0].strip("# ") in fixed:
            continue
        old: str = row[column]
        for pattern, sized in CELL:
            row[column] = pattern.sub(sized, row[column])
        changed = changed or row[column] != old
    if not changed:
        return ["|".join(row) for row in cells]
    width: int = max(len(row[column].strip()) for row in cells if len(row) > column) + 2
    for row in cells:
        if len(row) > column:
            row[column] = f" {row[column].strip()} ".ljust(width)
    out: list[str] = ["|".join(row) for row in cells]
    dashes: list[str] = rows[1].split("+")
    dashes[column] = "-" * width
    out[1] = "+".join(dashes)
    return out


def convert(text: str) -> str:
    """Rewrite one assembly file.

    Args:
        text: The file.

    Returns:
        The new file.
    """
    lines: list[str] = text.split("\n")
    fixed: set[str] = {"argc"}
    out: list[str] = []
    at: int = 0
    while at < len(lines):
        if at + 1 < len(lines) and "| C type" in lines[at] and RULE.match(lines[at + 1]):
            end: int = at + 2
            # A "#" alone or another "|" layout ends the table; a line of words does not.
            while (
                end < len(lines)
                and lines[end].startswith("#")
                and lines[end].strip("# ")
                and lines[end].find("|") in {-1, lines[at].find("|")}
            ):
                end += 1
            out += convert_table(lines[at:end], fixed)
            at = end
        else:
            routine: re.Match[str] | None = ROUTINE.search(lines[at])
            if routine:
                standard: bool = routine[1] != "main" and bool(
                    re.fullmatch(convert_c.STANDARD, routine[1]),
                )
                fixed = {"argc"} | (SIGNATURE if standard else set())
            code, mark, comment = lines[at].partition("#")
            out.append(code + mark + convert_c.replace(comment, convert_c.COMMENT))
            at += 1
    return "\n".join(out)


def main() -> None:
    """Rewrite the files named on the command line."""
    for name in sys.argv[1:]:
        path: pathlib.Path = pathlib.Path(name)
        text: str = path.read_text()
        path.write_text(convert(text))


if __name__ == "__main__":
    main()
