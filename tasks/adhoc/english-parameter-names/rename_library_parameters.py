#!/usr/bin/env python3
"""Spell out the parameter names of the examples' OS, I/O and library functions.

For each function in ``RENAMES``, every prototype and definition in the C
files of ``C_FILES`` is rewritten: the parameter list, the body, and the
comment block directly above it.  In the library ``.asm`` files of
``ASM_FILES``, the comments of the routine with the same name (from its
``# name(`` header to the separator after its label) are rewritten too; the
instructions are never touched.

Matching rules:
- code: whole identifier, not after ``.`` or ``->`` (a member), never inside
  a string or character literal;
- comments: a name of two or more letters as a whole word that is not part
  of a path (``musl src/string/`` stays); a one-letter name
  only where it touches C punctuation (``*a``, ``a++``, ``(a,``, ``a)``,
  ``a[``, ``a =``), so English words such as "a" are left alone.

Fails before writing anything when a new name is already used in a function
it would be added to.  Idempotent: a second run finds nothing to rename.

Usage::

    python3 tasks/adhoc/english-parameter-names/rename_library_parameters.py
"""

import pathlib
import re

SRC: pathlib.Path = pathlib.Path(__file__).resolve().parents[3] / "examples/src"

COPY: dict[str, str] = {"dst": "destination", "src": "source", "n": "count"}
CTYPE: dict[str, str] = {"c": "character"}
RENAMES: dict[str, dict[str, str]] = {
    "os_write": {"fd": "file_descriptor", "buf": "buffer", "len": "length"},
    "os_read": {"fd": "file_descriptor", "buf": "buffer", "len": "length"},
    "os_close": {"fd": "file_descriptor"},
    "os_brk": {"addr": "address"},
    "strlen": {"s": "string"},
    "strcmp": {"a": "left", "b": "right"},
    "strncmp": {"a": "left", "b": "right", "n": "count"},
    "strcpy": {"dst": "destination", "src": "source"},
    "strncpy": COPY,
    "strchr": {"s": "string", "c": "character"},
    "memchr": {"s": "memory", "c": "byte", "n": "count"},
    "memcpy": COPY,
    "memset": {"s": "memory", "c": "byte", "n": "count"},
    "memmove": COPY,
    "isdigit": CTYPE,
    "isalpha": CTYPE,
    "isalnum": CTYPE,
    "isupper": CTYPE,
    "islower": CTYPE,
    "isspace": CTYPE,
    "toupper": CTYPE,
    "tolower": CTYPE,
    "count_chars": {"s": "string"},
    "parse_int": {"s": "string"},
    "print_string": {"s": "string"},
    "print_char": {"c": "character"},
    "read_int_from_stdin": {"out": "result"},
    "atoi": {"s": "string"},
    "absolute": {"x": "value"},
    "labsolute": {"x": "value"},
    "atexit": {"fn": "function"},
    "bsearch": {
        "base": "array",
        "nel": "element_count",
        "width": "element_size",
        "cmp": "compare",
    },
}

C_FILES: list[pathlib.Path] = sorted(
    [
        SRC / "os.h",
        SRC / "io.h",
        *SRC.glob("*.c"),
        *SRC.glob("lib/libstr/libstr.[ch]"),
        *SRC.glob("lib/libctype/libctype.[ch]"),
        *SRC.glob("lib/libstdlib/libstdlib.[ch]"),
    ]
)
ASM_FILES: list[pathlib.Path] = sorted(
    [
        *SRC.glob("lib/libstr/*.asm"),
        *SRC.glob("lib/libctype/*.asm"),
        *SRC.glob("lib/libstdlib/*.asm"),
    ]
)

LITERAL_OR_COMMENT: re.Pattern[str] = re.compile(
    r"""("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|(/\*.*?\*/|//[^\n]*)""", re.DOTALL
)


def rename_in_comment(text: str, renames: dict[str, str]) -> str:
    """Return comment ``text`` with the parameter names replaced (see module rules)."""
    for old, new in renames.items():
        if len(old) == 1:
            pattern: str = rf"(?<=[*(\[,!&])\s*\b{old}\b|\b{old}\b(?=\s*(?:\+\+|--|[)\[,]|\s=\s|\s==|\s!=))"
            text = re.sub(
                pattern, lambda m, n=new, o=old: m.group(0).replace(o, n), text
            )
        else:
            text = re.sub(rf"(?<![/\w]){old}\b(?!/)", new, text)
    return text


def rename_in_c(text: str, renames: dict[str, str]) -> str:
    """Return the C ``text`` (one function span) with the parameter names replaced."""
    pieces: list[str] = []
    position: int = 0
    for found in LITERAL_OR_COMMENT.finditer(text):
        code: str = text[position : found.start()]
        for old, new in renames.items():
            code = re.sub(rf"(?<![.>\w]){old}\b", new, code)
        pieces.append(code)
        pieces.append(found.group(1) or rename_in_comment(found.group(2), renames))
        position = found.end()
    code = text[position:]
    for old, new in renames.items():
        code = re.sub(rf"(?<![.>\w]){old}\b", new, code)
    pieces.append(code)
    return "".join(pieces)


def function_span(text: str, start: int) -> int:
    """Return the end offset of the prototype or definition starting at ``start``."""
    depth: int = 0
    index: int = text.index("(", start)
    while True:
        character: str = text[index]
        if character == "(":
            depth += 1
        elif character == ")":
            depth -= 1
            if depth == 0:
                break
        index += 1
    rest: re.Match[str] | None = re.compile(r"\s*([;{])").match(text, index + 1)
    if rest is None:
        raise ValueError(f"cannot find the end of the declaration at {start}")
    if rest.group(1) == ";":
        return rest.end()
    depth = 0
    index = rest.end() - 1
    while True:
        match text[index]:
            case "{":
                depth += 1
            case "}":
                depth -= 1
                if depth == 0:
                    return index + 1
            case _:
                pass
        index += 1


def rewrite_c_file(text: str) -> str:
    """Return a C file with every listed function's parameters renamed."""
    for function, renames in RENAMES.items():
        declaration: re.Pattern[str] = re.compile(
            rf"^[A-Za-z_][^\n;=]*?\b{function}\(", re.MULTILINE
        )
        offset: int = 0
        while (found := declaration.search(text, offset)) is not None:
            start: int = found.start()
            comment: re.Match[str] | None = re.search(
                r"/\*(?:[^*]|\*(?!/))*\*/\n$", text[:start]
            )
            if comment is not None:
                start = comment.start()
            end: int = function_span(text, found.start())
            span: str = text[start:end]
            code_only: str = LITERAL_OR_COMMENT.sub(" ", span)
            for old, new in renames.items():
                has_old: bool = re.search(rf"(?<![.>\w]){old}\b", code_only) is not None
                if has_old and re.search(rf"(?<![.>\w]){new}\b", code_only):
                    raise ValueError(f"{function}: {new} is already used")
            replacement: str = rename_in_c(span, renames)
            text = text[:start] + replacement + text[end:]
            offset = start + len(replacement)
    return text


def rewrite_asm_file(text: str) -> str:
    """Return a library asm file with each listed routine's comments renamed."""
    lines: list[str] = text.split("\n")
    current: dict[str, str] | None = None
    seen_label: bool = False
    for index, line in enumerate(lines):
        header: re.Match[str] | None = re.match(r"#\s*(\w+)\(", line)
        if header is not None and header.group(1) in RENAMES:
            current = RENAMES[header.group(1)]
            seen_label = False
        elif current is not None and re.match(r"\w+:", line):
            seen_label = True
        elif current is not None and seen_label and re.match(r"#-{10}", line):
            current = None
        if current is not None and "#" in line:
            code, _, comment = line.partition("#")
            lines[index] = code + "#" + rename_in_comment(comment, current)
    return "\n".join(lines)


if __name__ == "__main__":
    for path in [*C_FILES, *ASM_FILES]:
        old_text: str = path.read_text()
        new_text: str = (
            rewrite_asm_file(old_text)
            if path.suffix == ".asm"
            else rewrite_c_file(old_text)
        )
        if new_text != old_text:
            path.write_text(new_text)
            print(f"rewrote {path.relative_to(SRC)}")
