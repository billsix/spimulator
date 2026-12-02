#!/usr/bin/env python3
"""Split the ``argc == N && !(argv[K][0] == '-' && argv[K][1] == 0)`` test.

C side: the one-line condition becomes an ``open_file`` flag set by nested
``if``s, each testing one comparison.  The nesting is kept on purpose:
``argv[K][1]`` may only be read once ``argv[K][0]`` is known to be ``'-'``
(for an empty argument it is past the terminator), which is what ``&&``'s
short-circuit guaranteed.

Asm side: the asm already tests in that order (``bne ..., '-', open`` then
``beq ..., $0, stdin``), so ``open_file`` is the branch taken, not a stored
value.  The script comments those two branches with the C lines and adds an
``open_file`` row to the main SYMBOL TABLE saying so.

Idempotent: a rewritten file no longer matches the patterns.

Usage::

    python3 tasks/adhoc/simplify-c-example-expressions/argv_dash.py
"""

import pathlib
import re

SRC: pathlib.Path = pathlib.Path(__file__).resolve().parents[3] / "examples/src"

DEMOS: list[str] = [
    "fileio/cat/cat",
    "fileio/cksum/cksum",
    "transforms/base64/base64",
    "transforms/cut/cut",
    "transforms/expand/expand",
    "transforms/nl/nl",
    "transforms/od/od",
    "transforms/rev/rev",
    "transforms/tac/tac",
    "transforms/uniq/uniq",
    "transforms/wc/wc",
]

CONDITION: re.Pattern[str] = re.compile(
    r"^  if \(argc == (\d) && !\(argv\[(\d)\]\[0\] == '-' && argv\[\2\]\[1\] == 0\)\) \{\n",
    re.MULTILINE,
)


def rewrite_c(text: str) -> str:
    """Return the C demo with the dash test split into an ``open_file`` flag."""
    found: re.Match[str] | None = CONDITION.search(text)
    if found is None:
        return text
    count: str = found.group(1)
    index: str = found.group(2)
    replacement: str = (
        f'  /* Open argv[{index}], unless it is exactly "-" (which means stdin). */\n'
        "  open_file = 0;\n"
        f"  if (argc == {count}) {{\n"
        "    open_file = 1;\n"
        f"    if (argv[{index}][0] == '-') {{\n"
        f"      if (argv[{index}][1] == 0) {{\n"
        "        open_file = 0;\n"
        "      }\n"
        "    }\n"
        "  }\n"
        "  if (open_file) {\n"
    )
    text = text[: found.start()] + replacement + text[found.end() :]
    main: re.Match[str] | None = re.search(
        r"^int my_main\(int argc, char\*\* argv\) \{\n", text, re.MULTILINE
    )
    if main is None:
        raise ValueError("no my_main")
    return text[: main.end()] + "  int open_file;\n" + text[main.end() :]


def rewrite_asm(text: str, index: str) -> str:
    """Return the asm demo with the dash branches commented and a table row added."""
    if "open_file" in text:
        return text
    text = re.sub(
        r"^(\s+bne\s+(\$t\d), '-', (\w+))[^\n]*$",
        lambda m: (
            f"{m.group(1):<37}# if (argv[{index}][0] == '-'): else open_file stays 1"
        ),
        text,
        count=1,
        flags=re.MULTILINE,
    )
    text = re.sub(
        r"(# if \(argv\[\d\]\[0\] == '-'\)[^\n]*\n\s+lb[^\n]*\n)(\s+beq\s+\$t\d, \$(?:0|zero), \w+)[^\n]*$",
        lambda m: (
            f"{m.group(1)}{m.group(2):<37}# if (argv[{index}][1] == 0) open_file = 0: stdin"
        ),
        text,
        count=1,
        flags=re.MULTILINE,
    )
    separator: re.Match[str] | None = re.search(r"^#  -+\+[^\n]*\n", text, re.MULTILINE)
    if separator is not None:
        row: str = (
            "#  open_file   | (a branch)  | —          | int        |    —  | "
            "the bne/beq on argv[1] below: falling into the open is open_file == 1\n"
        )
        text = text[: separator.end()] + row + text[separator.end() :]
    return text


if __name__ == "__main__":
    for demo in DEMOS:
        c_path: pathlib.Path = SRC / f"{demo}.c"
        asm_path: pathlib.Path = SRC / f"{demo}.asm"
        c_text: str = c_path.read_text()
        found: re.Match[str] | None = CONDITION.search(c_text)
        new_c: str = rewrite_c(c_text)
        if new_c != c_text:
            c_path.write_text(new_c)
            print(f"rewrote {c_path.relative_to(SRC)}")
        if found is not None:
            asm_text: str = asm_path.read_text()
            new_asm: str = rewrite_asm(asm_text, found.group(2))
            if new_asm != asm_text:
                asm_path.write_text(new_asm)
                print(f"rewrote {asm_path.relative_to(SRC)}")
