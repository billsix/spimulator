#!/usr/bin/env python3
"""Point the C of the calculator demos at the shared print_double.

Each demo drops its static print_double (and the comment block right above
it) and its FRAC_DIGITS define, includes print-double.h, and compiles
../../print-double.c in its documented gcc line.  Prose that names
FRAC_DIGITS is edited by hand.  Idempotent: a second run changes nothing.

Usage, from the repository root:
    python3 tasks/adhoc/multi-file-load/print_double_c.py
"""

import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import dedup

SIGNATURE: str = "static void print_double(double value) {\n"
# A `#define FRAC_DIGITS` and its continuation lines, and one blank line
# after it when the next line is blank too.
DEFINE: re.Pattern[str] = re.compile(r"#define FRAC_DIGITS(?:[^\n]*\\\n)*[^\n]*\n")


def drop_function(text: str) -> str:
    """Return TEXT without the static print_double and its comment block.

    Args:
        text: The demo's .c source.

    Returns:
        The source without the function.
    """
    start: int = text.find(SIGNATURE)
    if start < 0:
        return text
    if text[:start].endswith("*/\n"):
        start = text.rindex("/*", 0, start)
    end: int = text.index("\n}\n", start) + len("\n}\n")
    if text[end : end + 1] == "\n":
        end += 1
    return text[:start] + text[end:]


def main() -> int:
    """Apply the change to the demos of the print_double step.

    Returns:
        The exit status.
    """
    for demo in dedup.STEPS["print_double"].demos:
        source: pathlib.Path = dedup.SRC / f"{demo}.c"
        text: str = DEFINE.sub("", drop_function(source.read_text()))
        if '#include "print-double.h"' not in text:
            text = text.replace(
                '#include "io.h"\n',
                '#include "io.h"\n#include "print-double.h" /* print_double */\n',
                1,
            )
        if "../../print-double.c" not in text:
            text = text.replace(
                " ../../print-int.c",
                " ../../print-double.c ../../print-int.c",
                1,
            )
        source.write_text(text)
        print(f"{demo}: done")
    return 0


if __name__ == "__main__":
    sys.exit(main())
