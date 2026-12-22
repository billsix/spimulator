#!/usr/bin/env python3
"""Fail unless the man page names every option, prompt command and syscall.

Reads three lists from the C engine and looks for each name in
``Documentation/spimulator.1``:

- the command-line options ``main`` in ``src/spim.c`` compares ``argv[i]``
  with (``strings_equal(argv[i], "-asm")``, and the ``-explain=``/``-x=``
  prefixes);
- the prompt commands in ``src/spim.c``'s ``spim_commands`` table (the one
  tab completion reads);
- the system calls ``include/spim-syscall.h`` defines (``PRINT_INT_SYSCALL``
  is looked for as ``print_int``).

The man page's roff escapes are undone first (``\\-`` and ``\\fB``), so
``\\fB\\-print\\-ast\\fP`` counts as ``-print-ast``.  Prints each missing name
and exits 1 if any is missing.

Usage:
    tools/check_man_page.py [REPO_ROOT]
"""

import pathlib
import re
import sys

# OPTION: an exact-match option test in spim.c, e.g.
# 'strings_equal(argv[i], "-quiet")': group 1 is the option.
# PREFIX_OPTION: a prefix test, e.g. 'strncmp(argv[i], "-explain=", 9)'.
# COMMAND_TABLE: the spim_commands[] initializer up to its nullptr (group
# "body"). STRING: a quoted string (group 1 the text inside). SYSCALL: a
# "#define NAME_SYSCALL 4" line (group 1 is NAME). ROFF_FONT: a roff font
# change, "\fB", "\fI", "\fR" or "\fP".
OPTION: re.Pattern[str] = re.compile(r'strings_equal\(argv\[i\], "(-[^"]+)"\)')
PREFIX_OPTION: re.Pattern[str] = re.compile(r'strncmp\(argv\[i\], "(-[^"]+)=", \d+\)')
COMMAND_TABLE: re.Pattern[str] = re.compile(
    r"spim_commands\[\] = \{(?P<body>.*?)nullptr\}", re.DOTALL
)
STRING: re.Pattern[str] = re.compile(r'"([^"]+)"')
SYSCALL: re.Pattern[str] = re.compile(r"^#define ([A-Z0-9_]+)_SYSCALL \d+$", re.MULTILINE)
ROFF_FONT: re.Pattern[str] = re.compile(r"\\f[BIRP]")


def page_text(page: str) -> str:
    """The man page with its font changes and escaped hyphens undone."""
    return ROFF_FONT.sub("", page).replace("\\-", "-")


def missing_names(root: pathlib.Path) -> list[str]:
    """Every option, command and syscall the man page does not mention.

    Args:
        root: the repository root.

    Returns:
        One line per missing name, saying what kind of name it is.
    """
    spim_c: str = (root / "src" / "spim.c").read_text()
    syscalls: str = (root / "include" / "spim-syscall.h").read_text()
    page: str = page_text((root / "Documentation" / "spimulator.1").read_text())
    # Every word of the page: runs of letters, digits, "_" and "-".
    words: set[str] = set(re.findall(r"[-\w]+", page))

    table: re.Match[str] | None = COMMAND_TABLE.search(spim_c)
    if table is None:
        raise SystemExit("check_man_page: no spim_commands table in src/spim.c")
    options: list[str] = OPTION.findall(spim_c) + [
        prefix + "=" for prefix in PREFIX_OPTION.findall(spim_c)
    ]
    commands: list[str] = STRING.findall(table.group("body"))
    calls: list[str] = [name.lower() for name in SYSCALL.findall(syscalls)]

    missing: list[str] = [
        f"option {option}"
        for option in options
        if option.rstrip("=") not in words and option not in page
    ]
    missing += [f"prompt command {command}" for command in commands if command not in words]
    missing += [f"syscall {call}" for call in calls if call not in words]
    return missing


def main() -> int:
    """Report what the man page is missing; 1 if anything is."""
    root: pathlib.Path = (
        pathlib.Path(sys.argv[1])
        if len(sys.argv) > 1
        else pathlib.Path(__file__).resolve().parents[1]
    )
    missing: list[str] = missing_names(root)
    line: str
    for line in missing:
        print(f"Documentation/spimulator.1 does not mention the {line}")
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
