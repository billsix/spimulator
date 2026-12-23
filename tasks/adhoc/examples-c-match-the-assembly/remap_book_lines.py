"""Move the book's ``:lines:`` ranges after a change to the example sources.

``pgu/docs/source/*.rst`` includes parts of the examples by line number. For each
such include of a file that differs from the last commit, this finds where the
range's first and last lines went and rewrites the numbers, then prints both
lines so that a person can check them. Run it once, before committing the change.

Usage: python3 remap_book_lines.py    (from anywhere)
"""

import difflib
import pathlib
import re
import subprocess

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
INCLUDE: re.Pattern[str] = re.compile(
    r"(literalinclude:: (?:\.\./)+(examples/src/\S+)\n(?:   :.*\n)*?   :lines: )(\d+)(?:-(\d+))?",
)


def moved(old: list[str], new: list[str], line: int) -> int:
    """The number in new of line (counted from 1) of old, or of its replacement."""
    matcher: difflib.SequenceMatcher[str] = difflib.SequenceMatcher(None, old, new, False)
    for tag, old_start, old_stop, new_start, new_stop in matcher.get_opcodes():
        if old_start <= line - 1 < old_stop:
            if tag == "equal":
                return new_start + (line - 1 - old_start) + 1
            return min(new_start + (line - 1 - old_start), max(new_stop - 1, 0)) + 1
    raise ValueError(f"line {line} is past the end")


def remap(found: re.Match[str]) -> str:
    """The include with its range moved."""
    path: str = found[2]
    new: list[str] = (ROOT / path).read_text().splitlines()
    old: list[str] = subprocess.run(
        ["git", "-C", str(ROOT), "show", f"HEAD:{path}"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.splitlines()
    if old == new:
        return found[0]
    first: int = moved(old, new, int(found[3]))
    if found[4] is None:
        return f"{found[1]}{first}"
    last: int = moved(old, new, int(found[4]))
    print(f"{path} {found[3]}-{found[4]} -> {first}-{last}")
    print(f"    {new[first - 1]!r} ... {new[last - 1]!r}")
    return f"{found[1]}{first}-{last}"


for book_page in sorted((ROOT / "pgu" / "docs" / "source").glob("*.rst")):
    text: str = book_page.read_text()
    changed: str = INCLUDE.sub(remap, text)
    if changed != text:
        book_page.write_text(changed)
