#!/usr/bin/env python3
"""Rewrite the plain integer types of the examples' C as sized ones.

``int`` and ``long`` become ``int32_t``, ``unsigned`` becomes ``uint32_t`` and
``unsigned char`` becomes ``uint8_t``, in the code and in the C that comments quote.
What C itself fixes stays: ``my_main``'s parameters and result, the standard functions of
``lib/`` and the functions passed to them, and the register-wide variables of ``os.h``.
A second run changes nothing.

Usage:
    convert_c.py FILE...
"""

import pathlib
import re
import sys

# A string or character literal, which stays as it is, or a comment.
PIECE: re.Pattern[str] = re.compile(
    r"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'|/\*.*?\*/|//[^\n]*",
    re.DOTALL,
)

# The names whose declarations C fixes.
STANDARD: str = (
    "my_main|main|isdigit|isalpha|isalnum|isupper|islower|isspace|isxdigit|isprint"
    "|toupper|tolower|strcmp|strncmp|strlen|strcpy|strncpy|strcat|strncat|strchr"
    "|strrchr|strstr|memcpy|memmove|memset|memcmp|memchr|atoi|abs|qsort|bsearch|atexit"
    "|exit|malloc|free|calloc|realloc|rand|srand|strtol|atol"
)
# "int strcmp(const char* left, const char* right)", "int (*compare)(...)" or a
# comparison function's "int compare_ints(const void* left, const void* right)".
FIXED: re.Pattern[str] = re.compile(
    rf"\b(?:int|void|char\*|long|size_t|void\*)\s*\*?\s*(?:{STANDARD})\s*\("
    r"(?:[^()]|\([^()]*\))*\)"
    r"|\bint\s*\(\*\s*\w*\)\s*\([^()]*\)"
    r"|\bint\s+\w+\(const void\s*\*\s*\w*,\s*const void\s*\*\s*\w*\)",
)

# In code: each plain type, longest first.
CODE: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"\bunsigned char\b"), "uint8_t"),
    (re.compile(r"\bunsigned(?: int| long)?\b"), "uint32_t"),
    (re.compile(r"\blong(?: int)?\b"), "int32_t"),
    (re.compile(r"\bint\b"), "int32_t"),
]
# In a comment "long" and "unsigned" are also English words, so only the two-word types,
# casts and "int" are read as C.
COMMENT: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"\bunsigned char\b"), "uint8_t"),
    (re.compile(r"\bunsigned int\b"), "uint32_t"),
    (re.compile(r"\(unsigned\)"), "(uint32_t)"),
    # not the "int" of print-int.c
    (re.compile(r"(?<!-)\bint\b(?!-)"), "int32_t"),
]


def replace(text: str, rules: list[tuple[re.Pattern[str], str]]) -> str:
    """Apply the rules to text, outside the declarations C fixes.

    Args:
        text: C, or a comment.
        rules: The patterns and what replaces each.

    Returns:
        The new text.

    >>> replace("int f(unsigned char *p) {", CODE)
    'int32_t f(uint8_t *p) {'
    >>> replace("int my_main(int argc, char** argv) { int i;", CODE)
    'int my_main(int argc, char** argv) { int32_t i;'
    """
    out: list[str] = []
    end: int = 0
    for fixed in [*FIXED.finditer(text), None]:
        part: str = text[end : fixed.start() if fixed else len(text)]
        for pattern, sized in rules:
            part = pattern.sub(sized, part)
        out += [part, fixed[0] if fixed else ""]
        end = fixed.end() if fixed else end
    return "".join(out)


def convert(text: str) -> str:
    """Rewrite one C file.

    Args:
        text: The file.

    Returns:
        The new file.
    """
    # Code is converted with its literals and comments held out, so that a declaration
    # is seen whole; each comes back afterwards.
    held: list[str] = []

    def hold(piece: re.Match[str]) -> str:
        is_comment: bool = piece[0].startswith("/")
        held.append(replace(piece[0], COMMENT) if is_comment else piece[0])
        return f"\x00{len(held) - 1}\x01"

    code: str = replace(PIECE.sub(hold, text), CODE)
    # A held piece's number, between two marks that no source has.
    return re.sub("\x00(\\d+)\x01", lambda mark: held[int(mark[1])], code)


def main() -> None:
    """Rewrite the files named on the command line."""
    for name in sys.argv[1:]:
        path: pathlib.Path = pathlib.Path(name)
        text: str = path.read_text()
        path.write_text(convert(text))


if __name__ == "__main__":
    main()
