"""Give each string literal in the example C the name its assembly has for it.

A literal used in an expression, in a table of strings or as a pointer's initial
value becomes a file-scope ``static const char NAME[] = "...";`` placed before the
file's first declaration, and its uses become ``NAME``. The name is the label the
paired ``.asm`` files give the same bytes; ``NAMES`` holds the ones they lack or
that need another name.

Idempotent: a literal that already initializes a char array is left alone.

Usage: python3 name_string_literals.py [--dry-run]    (from anywhere; needs clang)
Prints each literal with no name, or with a name the file already uses, and
changes nothing in a file that has one.
"""

import collections
import json
import pathlib
import re
import subprocess
import sys

import survey_constructs
from survey_constructs import INCLUDES, SOURCES, Node

EXCLUDED: tuple[str, ...] = (
    "lib/libstr/",
    "lib/libstdlib/",
    "lib/libctype/",
    "lang/spimcc/",
)
STRING: str = r'"(?:[^"\\]|\\.)*"'
# A label and its string in an .asm file, e.g. `nl:  .asciiz  "\n"`.
LABEL: re.Pattern[str] = re.compile(rf"^(\w+):\s*\.asciiz?\s+({STRING})", re.MULTILINE)

# (file name, the literal's text) -> name, where the assembly has no usable label.
NAMES: dict[tuple[str, str], str] = {
    ("helloworld.c", "hello world\n"): "helloworld",
    ("template.c", "template\n"): "message",
    ("testStringsForEquality.c", "str1 compared to str2 is "): "label12",
    ("testStringsForEquality.c", "str1 compared to str3 is "): "label13",
    ("testStringsForEquality.c", "str2 compared to str3 is "): "label23",
}

type Use = tuple[int, int, str]


def text_of(literal: str) -> str:
    """The characters a literal (or several adjacent ones) stands for.

    >>> text_of(r'"a\\n" "b"')
    'a\\nb'
    """
    joined: str = "".join(part[1:-1] for part in re.findall(STRING, literal))
    return joined.encode().decode("unicode_escape")


def labels_for(path: pathlib.Path) -> dict[str, str]:
    """Each string in path's .asm files, with the label most of them give it."""
    votes: dict[str, collections.Counter[str]] = collections.defaultdict(
        collections.Counter,
    )
    for assembly in sorted(path.parent.glob("*.asm")):
        if re.fullmatch(re.escape(path.stem) + r"(-\d[\w-]*)?", assembly.stem):
            for label, literal in LABEL.findall(assembly.read_text()):
                votes[text_of(literal)][label] += 1
    return {text: counts.most_common(1)[0][0] for text, counts in votes.items()}


def uses_in(path: pathlib.Path) -> tuple[list[Use], int]:
    """The literals of path to name, and the offset of its first declaration."""
    dumped: subprocess.CompletedProcess[str] = subprocess.run(
        [
            "clang",
            "-std=gnu23",
            "-fsyntax-only",
            "-Xclang",
            "-ast-dump=json",
            *INCLUDES,
            str(path),
        ],
        capture_output=True,
        text=True,
        check=True,
    )
    source: str = path.read_bytes().decode("latin-1")
    found: list[Use] = []
    first: list[int] = []

    def walk(node: Node, parents: list[Node]) -> None:
        """Collect node's literals; a location without a file is in path."""
        names: list[str] = survey_constructs.constructs_of(node, parents)
        if any(n.startswith("string literal") and "char array" not in n for n in names):
            begin: Node = node["range"]["begin"]
            end: Node = node["range"]["end"]
            if "offset" not in begin:
                sys.exit(f"{path}: a literal comes from a macro")
            stop: int = end["offset"] + end["tokLen"]
            found.append((begin["offset"], stop, source[begin["offset"] : stop]))
        for child in node.get("inner", []):
            walk(child, [*parents, node])

    # clang names the file only where it changes, so follow it through the
    # top-level declarations to find the ones this file holds.
    here: bool = False
    for declaration in json.loads(dumped.stdout)["inner"]:
        location: Node = declaration.get("loc", {})
        location = location.get("expansionLoc", location)
        if "file" in location:
            here = location["file"] == str(path)
        if here and "offset" in location:
            first.append(declaration["range"]["begin"]["offset"])
            walk(declaration, [])
    return sorted(set(found)), min(first)


def insertion_point(source: str, declaration: int) -> int:
    """The start of the line where new declarations go, before ``declaration``.

    That is above the comment lines directly over the first declaration, and
    below the last blank line, #include or #define before them.
    """
    start: int = source.rfind("\n", 0, declaration) + 1
    lines: list[str] = source[:start].splitlines(keepends=True)
    in_comment: bool = False
    while lines:
        line: str = lines[-1].strip()
        in_comment = (in_comment or line.endswith("*/")) and "/*" not in line
        if in_comment or line.startswith(("//", "/*")) or line.endswith("*/"):
            if "doc-region" in line:
                break
            start -= len(lines.pop())
        else:
            break
    return start


def convert(path: pathlib.Path, write: bool) -> bool:
    """Name path's literals; report the ones that cannot be named."""
    uses: list[Use]
    first: int
    uses, first = uses_in(path)
    if not uses:
        return True
    source: str = path.read_bytes().decode("latin-1")
    labels: dict[str, str] = labels_for(path)
    chosen: dict[str, tuple[str, str]] = {}
    good: bool = True
    for begin, stop, literal in uses:
        text: str = text_of(literal)
        if text not in chosen:
            given: str | None = NAMES.get((path.name, text))
            name: str | None = given or labels.get(text)
            relative: str = str(path.relative_to(SOURCES))
            if name is None:
                print(f"NO LABEL  {relative}: {literal!r}")
                good = False
            elif (not given and re.search(rf"\b{name}\b", source)) or name in {
                other for other, _ in chosen.values()
            }:
                print(f"IN USE    {relative}: {name} for {literal!r}")
                good = False
            chosen[text] = (name or "?", literal)
    if good and write:
        for begin, stop, literal in reversed(uses):
            source = source[:begin] + chosen[text_of(literal)][0] + source[stop:]
        at: int = insertion_point(source, first)
        block: str = "".join(
            f"static const char {name}[] = {literal};\n"
            for name, literal in chosen.values()
        )
        path.write_bytes((source[:at] + block + "\n" + source[at:]).encode("latin-1"))
    return good


def main() -> int:
    """Convert every example file that has a literal to name."""
    write: bool = "--dry-run" not in sys.argv[1:]
    good: bool = True
    for path in sorted(SOURCES.rglob("*.c")):
        if not str(path.relative_to(SOURCES)).startswith(EXCLUDED):
            good = convert(path, write) and good
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
