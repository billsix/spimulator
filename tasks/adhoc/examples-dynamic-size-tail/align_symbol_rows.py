"""Realign the SYMBOL TABLE rows added in a9b98a3f to their table's column widths.

Each row added by commit a9b98a3f (split computed comparison operands) was written
with fixed column widths; a table whose ``---+---`` separator uses other widths shows
it misaligned. For every such row, pad each cell to the width of the separator's
column (a cell longer than its column is left as is). Idempotent. Run from anywhere:
``python3 tasks/adhoc/examples-dynamic-size-tail/align_symbol_rows.py``.
"""

import pathlib
import subprocess
import sys

REPOSITORY_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
# The "bytes" column, whose numbers the tables center.
BYTES_COLUMN: int = 4


def added_rows() -> dict[str, set[str]]:
    """Map each .asm file to the SYMBOL TABLE rows a9b98a3f added to it."""
    diff: str = subprocess.run(
        ["git", "show", "--format=", "a9b98a3f", "--", "*.asm"],
        cwd=REPOSITORY_ROOT,
        capture_output=True,
        text=True,
        check=True,
    ).stdout
    rows: dict[str, set[str]] = {}
    current: str = ""
    line: str
    for line in diff.splitlines():
        if line.startswith("+++ b/"):
            current = line[len("+++ b/") :]
        elif line.startswith("+#  ") and line.count("|") >= 5:
            rows.setdefault(current, set()).add(line[1:])
    return rows


def widths(separator: str) -> list[int]:
    """Column widths of a ``#  ----+----`` separator line, the last one open."""
    return [len(cell) for cell in separator[1:].split("+")]


def realign(row: str, columns: list[int]) -> str:
    """Pad each cell of ``row`` to its column width (the bytes column centered)."""
    cells: list[str] = row[1:].split("|")
    padded: list[str] = [
        "  " + cell.strip().ljust(width - 3) + " "
        if index == 0
        else " " + cell.strip().center(width - 2) + " "
        if index == BYTES_COLUMN
        else " " + cell.strip().ljust(width - 2) + " "
        if index < len(columns) - 1
        else " " + cell.strip()
        for index, (cell, width) in enumerate(zip(cells, columns, strict=False))
    ]
    return "#" + "|".join(padded).rstrip()


def main() -> int:
    """Realign the rows; print each file changed."""
    name: str
    rows: set[str]
    for name, rows in added_rows().items():
        path: pathlib.Path = REPOSITORY_ROOT / name
        lines: list[str] = path.read_text().split("\n")
        separator: str = ""
        changed: bool = False
        index: int
        for index, line in enumerate(lines):
            if line.startswith("#  ---") and "+" in line:
                separator = line
            elif line in rows and separator:
                new: str = realign(line, widths(separator))
                if new != line:
                    lines[index] = new
                    changed = True
        if changed:
            path.write_text("\n".join(lines))
            print(f"realigned {name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
