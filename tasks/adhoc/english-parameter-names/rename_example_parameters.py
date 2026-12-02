#!/usr/bin/env python3
"""Spell out the parameter names of the examples' own functions (phase 2b).

``RENAMES`` maps each demo's C file (relative to ``examples/src``) to the
functions whose parameters are renamed there.  The math-style names stay, by
the maintainer's decision of 2026-12-02 (``gcd(a, b)``, ``mxPlusB(m, x, b)``,
``factorial(n)``, ``fib_*(n)``, ``hanoi(n, src, dst, tmp)``, ``queens``'s
``row``/``col``), as do ``argc``/``argv``.

In C, every prototype and definition of a listed function is rewritten (its
parameter list, body and the comment block directly above it), with phase 1's
matching rules (``rename_library_parameters.py``): code as whole identifiers
outside literals; in comments a name of two or more letters as a whole word,
a one-letter name only where it touches C punctuation.

In the paired ``.asm``, only comments change, never instructions: every
comment inside the routine whose ``# ---------- ... name(`` header names a
listed function (up to the next ``# ----------`` header), and any other
comment line that gives that function's signature (``name($a0 = ...``).  A
function the asm inlines into ``main`` has no such routine, and the names in
``main`` are ``main``'s own locals, which keep their names.

Fails before writing anything when a new name is already used in a function
it would be added to.  Idempotent: a second run rewrites nothing.

Usage::

    python3 tasks/adhoc/english-parameter-names/rename_example_parameters.py
"""

import pathlib
import re

from rename_library_parameters import (
    LITERAL_OR_COMMENT,
    function_span,
    rename_in_c,
    rename_in_comment,
)

SRC: pathlib.Path = pathlib.Path(__file__).resolve().parents[3] / "examples/src"
ARRAY: dict[str, str] = {"a": "array", "n": "count"}
LEFT_RIGHT: dict[str, str] = {"a": "left", "b": "right"}
STRING: dict[str, str] = {"s": "string"}
CHARACTER: dict[str, str] = {"c": "character"}
EXPRESSION: dict[str, str] = {"expr": "expression"}
HEAD_TAIL: dict[str, dict[str, str]] = {"str_eq": LEFT_RIGHT, "is_dash": STRING}
RPN_EVAL: dict[str, dict[str, str]] = {"is_operator": CHARACTER, "eval": EXPRESSION}
RENAMES: dict[str, dict[str, dict[str, str]]] = {
    "algorithms/bubble-sort/bubble-sort.c": {"bubble_sort": ARRAY},
    "algorithms/bubble-sort/bubble-sort-1-fixed.c": {"bubble_sort": ARRAY},
    "algorithms/bubble-sort/bubble-sort-core-test.c": {
        "bubble_sort": ARRAY,
        "print_ints": ARRAY,
    },
    "fileio/comm/comm.c": {
        "read_line": {"fd": "file_descriptor", "buf": "buffer", "cap": "capacity"},
        "line_cmp": LEFT_RIGHT,
    },
    "transforms/cut/cut.c": {
        "parse_range": {"s": "text", "lo": "low", "hi": "high"}
    },
    "transforms/od/od.c": {"print_offset": {"off": "offset"}, "print_byte_c": {"b": "byte"}},
    "transforms/uniq/uniq.c": {
        "lines_equal": {
            "alen": "left_length",
            "blen": "right_length",
            "a": "left",
            "b": "right",
        }
    },
    "transforms/head/head.c": HEAD_TAIL,
    "transforms/tail/tail.c": HEAD_TAIL,
    "extras/testStringsForEquality/testStringsForEquality.c": {
        "str_eq": {"s1": "left", "s2": "right"}
    },
    "algorithms/rpn/rpn.c": {"is_operator": CHARACTER},
    "algorithms/rpn/rpn-2-ops.c": {"is_operator": CHARACTER},
    "algorithms/rpn/rpn-3-float.c": {"is_operator": CHARACTER},
    "algorithms/rpn/rpn-eval.c": RPN_EVAL,
    "algorithms/rpn/rpn-eval-test.c": RPN_EVAL,
    "transforms/base64/base64.c": {"emit": CHARACTER},
    "lang/calc/calc-eval.c": {"eval": EXPRESSION},
    "lang/calc/calc-eval-test.c": {"eval": EXPRESSION},
    "lang/calc/calc-tree.c": {"make_binop": {"op": "operator"}},
    "fileio/cksum/cksum-core.c": {"cksum_of": {"len": "length"}},
    "fileio/cksum/cksum-core-test.c": {"cksum_of": {"len": "length"}},
    "algorithms/binary-search/binary-search.c": {"print_result": {"idx": "index"}},
    "transforms/nl/nl.c": {"print_padded": {"n": "number"}},
    "transforms/rev/rev.c": {"flush_reversed": {"len": "length"}},
    "count-chars.c": {"count_chars": STRING},
    "print-char.c": {"print_char": CHARACTER},
    "print-string.c": {"print_string": STRING},
    "string-to-int.c": {"parse_int": STRING},
    "read-int.c": {"read_int_from_stdin": {"out": "result"}},
}


def rewrite_c_file(text: str, functions: dict[str, dict[str, str]]) -> str:
    """Return a C file with each listed function's parameters renamed.

    Raises:
        ValueError: a new name is already used in a function it would join.
    """
    for function, renames in functions.items():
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


def rewrite_asm_file(text: str, functions: dict[str, dict[str, str]]) -> str:
    """Return a demo's asm with the listed routines' comments renamed."""
    lines: list[str] = text.split("\n")
    current: dict[str, str] | None = None
    for index, line in enumerate(lines):
        if line.startswith("# ----------"):
            header: re.Match[str] | None = re.search(r"\b(\w+)\s*\(", line)
            current = functions.get(header.group(1)) if header is not None else None
        if "#" not in line:
            continue
        code, _, comment = line.partition("#")
        signature: dict[str, str] | None = next(
            (
                renames
                for function, renames in functions.items()
                if re.search(rf"\b{function}\(\$a", comment)
            ),
            None,
        )
        renames: dict[str, str] | None = current or signature
        if renames is not None:
            lines[index] = code + "#" + rename_in_comment(comment, renames)
    return "\n".join(lines)


if __name__ == "__main__":
    for name, functions in RENAMES.items():
        c_path: pathlib.Path = SRC / name
        asm_path: pathlib.Path = c_path.with_suffix(".asm")
        for path in (c_path, asm_path):
            if not path.exists():
                continue
            old_text: str = path.read_text()
            new_text: str = (
                rewrite_asm_file(old_text, functions)
                if path.suffix == ".asm"
                else rewrite_c_file(old_text, functions)
            )
            if new_text != old_text:
                path.write_text(new_text)
                print(f"rewrote {path.relative_to(SRC)}")
