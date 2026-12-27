#!/usr/bin/env python3
"""Rename each variable that is named after a type of the core.

gcc's ``-Wshadow`` reports a parameter or local named ``statement``, ``operand``
or ``label``, because those are also typedef names (clang does not).  This
renames the variable, from its declaration to the end of the function it is
in, and leaves the type, struct members, strings and comments alone.

Run from anywhere; it finds the repository root itself.  A second run changes
nothing: after the first no declaration matches.
"""

import pathlib
import re
import sys
from collections.abc import Iterator

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
FILES: tuple[str, ...] = (
    "src/explain-c.c",
    "src/explain-views.c",
    "gui/session.c",
    "gui/session-json.c",
    "gui/window.c",
)

# Each declaration form and the new name of what it declares.  Group "name" is
# the variable; "\g<name>" in the new name stands for it.
DECLARATIONS: tuple[tuple[re.Pattern[str], str], ...] = (
    # a pointer to the type of the same name: "const operand* const operand"
    (
        re.compile(
            r"\b(?P<type>statement|operand)\*\s+(?:const\s+)?(?P<name>(?P=type))\b"
        ),
        r"the_\g<name>",
    ),
    # a string that holds the text: "const char* const label ="
    (
        re.compile(r"\bconst char\* const (?P<name>statement|label)\b"),
        r"\g<name>_text",
    ),
    # a character buffer: "char operand[32]"
    (re.compile(r"\bchar (?P<name>operand)\["), r"\g<name>_text"),
    # a pointer to a label definition: "const defined_label* const label"
    (re.compile(r"\bdefined_label\* const (?P<name>label)\b"), r"the_\g<name>"),
)

# A string literal, a character literal, a line comment or a block comment:
# the spans in which a name is never a variable.
NOT_CODE: re.Pattern[str] = re.compile(
    r'"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|//[^\n]*|/\*.*?\*/',
    re.DOTALL,
)


def code_spans(text: str, start: int, end: int) -> Iterator[tuple[int, int]]:
    """The stretches of ``text[start:end]`` outside strings and comments."""
    position: int = start
    match: re.Match[str]
    for match in NOT_CODE.finditer(text, start, end):
        yield position, match.start()
        position = match.end()
    yield position, end


def renamed_in_scope(text: str, start: int, old: str, new: str) -> str:
    """``text`` with the variable ``old`` renamed from ``start`` to the end of
    the function, which is the next line holding only ``}``."""
    function_end: int = text.index("\n}\n", start)
    # the variable: the whole word, not a member (after "." or "->") and not
    # the type (before "*", as in a declaration or a cast)
    variable: re.Pattern[str] = re.compile(
        rf"(?<![.\w])(?<!->)\b{old}\b(?!\s*\*)"
    )
    pieces: list[str] = [text[:start]]
    position: int = start
    span_start: int
    span_end: int
    for span_start, span_end in code_spans(text, start, function_end):
        pieces.append(text[position:span_start])
        pieces.append(variable.sub(new, text[span_start:span_end]))
        position = span_end
    pieces.append(text[position:])
    return "".join(pieces)


def renamed(text: str) -> tuple[str, int]:
    """``text`` with every such variable renamed, and how many there were."""
    count: int = 0
    pattern: re.Pattern[str]
    new_name: str
    for pattern, new_name in DECLARATIONS:
        while True:
            match: re.Match[str] | None = next(
                (
                    m
                    for m in pattern.finditer(text)
                    if not NOT_CODE.match(text, m.start())
                ),
                None,
            )
            if match is None:
                break
            text = renamed_in_scope(
                text,
                match.start("name"),
                match.group("name"),
                match.expand(new_name),
            )
            count += 1
    return text, count


def main() -> int:
    name: str
    for name in FILES:
        path: pathlib.Path = ROOT / name
        text: str
        count: int
        text, count = renamed(path.read_text())
        path.write_text(text)
        print(f"{name}: {count} variables renamed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
