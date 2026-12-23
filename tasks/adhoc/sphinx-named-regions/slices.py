"""The lines each literalinclude of the pgu book shows, as Sphinx selects them.

Importable by convert.py.  Run alone, it prints one row per include that does not
name a doc-region: the target, the first and last line, and the text at the edges.
"""

import pathlib
import re
from dataclasses import dataclass

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
BOOK: pathlib.Path = ROOT / "pgu" / "docs" / "source"
DIRECTIVE: re.Pattern[str] = re.compile(
    r"^\.\. literalinclude:: (?P<target>\S+)\n(?P<options>(?:[ \t]+:.*\n)*)",
    re.MULTILINE,
)
MARKER: re.Pattern[str] = re.compile(r"doc-region-(begin|end) ")


@dataclass
class Include:
    """One literalinclude: its page, its place there, its target and options."""

    page: pathlib.Path
    span: tuple[int, int]
    target: pathlib.Path
    options: dict[str, str]


def includes(page: pathlib.Path) -> list[Include]:
    """Every literalinclude of page, in order."""
    return [
        Include(
            page,
            match.span(),
            (page.parent / match["target"]).resolve(),
            dict(
                re.findall(r"^\s+:([a-z-]+):[ \t]*(.*?)[ \t]*$", match["options"], re.M)
            ),
        )
        for match in DIRECTIVE.finditer(page.read_text())
    ]


def bounds(include: Include) -> tuple[int, int]:
    """The half-open range of 0-based line numbers the include shows."""
    lines: list[str] = include.target.read_text().splitlines()
    options: dict[str, str] = include.options
    first: int = 0
    last: int = len(lines)
    needle: str
    if "lines" in options:
        ends: list[str] = options["lines"].split("-")
        return int(ends[0]) - 1, int(ends[-1])
    if "start-at" in options or "start-after" in options:
        needle = options.get("start-at") or options["start-after"]
        first = next(i for i, line in enumerate(lines) if needle in line)
        first += "start-after" in options
    if "end-at" in options or "end-before" in options:
        needle = options.get("end-at") or options["end-before"]
        # Sphinx looks for the end after the start line.
        after: int = first + ("start-at" in options)
        last = next(i for i in range(after, len(lines)) if needle in lines[i])
        last += "end-at" in options
    return first, last


def shown(include: Include) -> list[str]:
    """The lines the include shows, without doc-region markers."""
    first: int
    last: int
    first, last = bounds(include)
    lines: list[str] = include.target.read_text().splitlines()[first:last]
    return [line for line in lines if not MARKER.search(line)]


def by_position(include: Include) -> bool:
    """True when it selects lines by number, or by a piece of the code."""
    options: dict[str, str] = include.options
    ends: list[str] = [
        options[key] for key in ("start-after", "end-before") if key in options
    ]
    return any(key in options for key in ("lines", "start-at", "end-at")) or any(
        "doc-region-" not in end for end in ends
    )


def _print_row(include: Include) -> None:
    """One row: target, lines, the first and last line shown, and their neighbors."""
    first: int
    last: int
    first, last = bounds(include)
    lines: list[str] = [
        *include.target.read_text().splitlines(),
        "(end)",
    ]
    nested: int = sum(bool(MARKER.search(line)) for line in lines[first:last])
    print(
        include.target.relative_to(ROOT / "examples" / "src"),
        f"{first + 1}-{last}",
        f"nested={nested}",
        lines[first].strip()[:60],
        lines[last - 1].strip()[:40],
        f"before={lines[first - 1].strip()[:25]!r}",
        f"after={lines[last].strip()[:25]!r}",
        sep=" | ",
    )


if __name__ == "__main__":
    for page in sorted(BOOK.glob("*.rst")):
        for include in filter(by_position, includes(page)):
            _print_row(include)
