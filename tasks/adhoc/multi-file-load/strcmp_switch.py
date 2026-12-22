#!/usr/bin/env python3
"""Switch head, tail and tail-dynamic from private str_eq/is_dash to strcmp.

The C drops its static str_eq and is_dash and calls libstr's strcmp
(`strcmp(argv[1], "-n") == 0`, `strcmp(file_arg, "-") != 0`); the asm drops
the two procedures and `jal`s strcmp in lib/libstr/libstr.asm, branching on
the opposite sense (strcmp returns 0 on equal).  The header prose is edited by
hand afterwards.  Idempotent: a second run changes nothing.

Usage, from the repository root:
    python3 tasks/adhoc/multi-file-load/strcmp_switch.py
"""

import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import dedup

DEMOS: tuple[str, ...] = (
    "transforms/head/head",
    "transforms/tail/tail",
    "transforms/tail/tail-dynamic",
)
SHARED: str = "../../lib/libstr/libstr.asm"

ASM_REPLACEMENTS: tuple[tuple[str, str], ...] = (
    (
        '# -.  str_eq(argv[1], "-n")',
        '# -.  strcmp(argv[1], "-n") == 0',
    ),
    (
        (
            "        jal str_eq                   #  |\n"
            "        beqz $v0, usage              # -'"
        ),
        (
            "        jal strcmp                   #  |\n"
            "        bnez $v0, usage              # -'"
        ),
    ),
    (
        (
            "        lw $t0, -20($fp)             # -.  if (file_arg && !is_dash(file_arg))\n"
            "        beqz $t0, read_setup         #  |  (no file_arg: stdin)\n"
            "        lw $a0, -20($fp)             #  |\n"
            "        jal is_dash                  #  |\n"
            "        bnez $v0, read_setup         # -'"
        ),
        (
            "        lw $t0, -20($fp)             # -.  if (file_arg &&\n"
            '        beqz $t0, read_setup         #  |      strcmp(file_arg, "-") != 0)\n'
            "        lw $a0, -20($fp)             #  |  (no file_arg: stdin)\n"
            "        la $a1, dashStr              #  |\n"
            "        jal strcmp                   #  |\n"
            "        beqz $v0, read_setup         # -'"
        ),
    ),
    (
        "        # if file_arg && !is_dash open\n",
        '        # if file_arg names a file (not "-"), open it\n',
    ),
    (
        'flagN:      .asciiz "-n"\n',
        'flagN:      .asciiz "-n"\ndashStr:    .asciiz "-"\n',
    ),
    ('"-n", compared by str_eq', '"-n", compared by strcmp'),
    ("jal str_eq / is_dash / parse_int", "jal strcmp / parse_int"),
)

C_REPLACEMENTS: tuple[tuple[str, str], ...] = (
    (
        '#include "io.h"\n',
        '#include "io.h"\n#include "lib/libstr/libstr.h" /* strcmp */\n',
    ),
    ('str_eq(argv[1], "-n")', 'strcmp(argv[1], "-n") == 0'),
    ("!is_dash(file_arg)", 'strcmp(file_arg, "-") != 0'),
)


def flag_row(lines: list[str]) -> list[str]:
    """Return LINES with a dashStr row after the flagN row of the global table.

    Args:
        lines: The .asm file's lines.

    Returns:
        The lines with the row added (unchanged when it is there).
    """
    if any("dashStr (.data)" in line for line in lines):
        return lines
    rows: list[int] = [
        number for number, line in enumerate(lines) if "| flagN (.data)" in line
    ]
    flag: str = lines[rows[0]]
    dash: str = (
        flag.replace("flagN      ", "dashStr    ", 1)
        .replace("flagN (.data)  ", "dashStr (.data)", 1)
        .replace("|   3   |", "|   2   |", 1)
        .replace('"-n", compared by strcmp', '"-", compared by strcmp')
    )
    return [*lines[: rows[0] + 1], dash, *lines[rows[0] + 1 :]]


def drop_c_function(text: str, signature: str) -> str:
    """Return the C TEXT without the function whose first line is SIGNATURE.

    Args:
        text: The .c source.
        signature: The function's first line, up to its `{`.

    Returns:
        The text without the function and the blank line after it.
    """
    start: int = text.find(signature)
    if start < 0:
        return text
    end: int = text.index("\n}\n", start) + len("\n}\n")
    if text[end : end + 1] == "\n":
        end += 1
    return text[:start] + text[end:]


def main() -> int:
    """Apply the switch to the three demos.

    Returns:
        The exit status.
    """
    for demo in DEMOS:
        asm: pathlib.Path = dedup.SRC / f"{demo}.asm"
        c_source: pathlib.Path = dedup.SRC / f"{demo}.c"
        text: str = asm.read_text()
        for old, new in ASM_REPLACEMENTS:
            if new not in text:
                text = text.replace(old, new)
        lines: list[str] = text.split("\n")
        for name in ("str_eq", "is_dash"):
            step: dedup.Step = dedup.Step(
                old=name,
                new=name,
                prefix=f"{name}_",
                shared=SHARED,
                data_labels=(),
                demos=(),
            )
            lines = dedup.remove_procedure(lines, step)
        lines = dedup.add_load(flag_row(lines), SHARED)
        asm.write_text("\n".join(lines))
        c_text: str = c_source.read_text()
        c_text = drop_c_function(
            c_text,
            "static int str_eq(const char* left, const char* right) {",
        )
        c_text = drop_c_function(c_text, "static int is_dash(const char* string) {")
        for old, new in C_REPLACEMENTS:
            if new not in c_text:
                c_text = c_text.replace(old, new)
        c_source.write_text(
            dedup.add_to_commands(c_text, pathlib.Path(demo).name, SHARED),
        )
        print(f"{demo}: done")
    return 0


if __name__ == "__main__":
    sys.exit(main())
