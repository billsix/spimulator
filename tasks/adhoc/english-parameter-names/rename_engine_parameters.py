#!/usr/bin/env python3
"""Spell out the engine's abbreviated parameter names (phase 2, ``src/``, ``include/``).

For each function in ``RENAMES``, every prototype and definition in the
engine's C files is rewritten with the matching rules of
``rename_library_parameters.py`` (code: whole identifiers outside literals and
member accesses; comments: whole words, a one-letter name only next to C
punctuation).  Kept on purpose: English words (``at``, ``to``, ``min``,
``max``, ``key``, ``low``), names a callback signature dictates (readline's
``start``/``end``), and the long-hand multiply's locals (glossary decision 5).

Fails before writing anything when a new name is already used in a function it
would be added to.  Idempotent: a second run finds nothing to rename.

Usage::

    python3 tasks/adhoc/english-parameter-names/rename_engine_parameters.py
"""

import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

from rename_library_parameters import (
    LITERAL_OR_COMMENT,
    function_span,
    rename_in_c,
)

REPO: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]

OUTPUT: dict[str, str] = {"out": "output"}
ENABLED: dict[str, str] = {"on": "enabled", "out": "output"}
TOKEN: dict[str, str] = {"out": "result"}
COUNT: dict[str, str] = {"n": "count"}
CONDITION: dict[str, str] = {"n": "condition_code", "v": "value"}
EXPRESSION: dict[str, str] = {"e": "expression", "out": "output"}
RENAMES: dict[str, dict[str, str]] = {
    **{
        name: OUTPUT
        for name in (
            "ast_print",
            "ast_print_json",
            "indent",
            "json_chain",
            "json_kind_header",
            "json_node",
            "print_chain",
            "print_node",
            "print_pseudo_in_chain",
            "print_pseudo_walk",
        )
    },
    "json_escape_string": {"out": "output", "s": "string"},
    "json_immediate": EXPRESSION,
    "print_immediate": EXPRESSION,
    "json_immediate_array": {"out": "output", "n": "count"},
    "memory_peek": {"out": "result"},
    "memory_peek_instruction": {"out": "result"},
    "parser_set_print_ast": ENABLED,
    "parser_set_print_ast_json": ENABLED,
    "parser_set_print_ast_only": ENABLED,
    "parser_set_show_expansion": ENABLED,
    **{
        name: TOKEN
        for name in (
            "scan_char",
            "scan_floating_point",
            "scan_identifier",
            "scan_integer",
            "scan_one_token",
            "scan_register",
            "scan_string",
        )
    },
    "write_bits": {"out": "destination"},
    "ast_make_directive_align": {"n": "alignment_power", "n_": "alignment_power"},
    "emit_directive_align": {"n": "alignment_power"},
    "condition_code_mask": CONDITION,
    "floating_point_condition_code": CONDITION,
    "set_floating_point_condition_code": CONDITION,
    "copy_integer_to_stack": {"n": "value"},
    "ensure_filled": COUNT,
    "free_immediate_array": COUNT,
    "free_instructions": COUNT,
    "stream_erase": COUNT,
    "read_input": {"n": "size"},
    "assembler_fire_data_string": {"s": "string"},
    "copy_string_to_stack": {"s": "string"},
    "emit_data_string": {"s": "string"},
    "emit_source_set": {"s": "source"},
    "explain_restore_snapshot": {"s": "snapshot"},
    "parse_error": {"s": "message"},
    "parse_warn": {"s": "message"},
    "segment_name": {"s": "segment"},
    "duplicate_immediate": {"e": "expression"},
    "fire": {"e": "event"},
    "listing_observer": {"e": "event"},
    "explain_suggestion": {"i": "index"},
    "flag_value_missing": {"i": "index"},
    "hex_digit_value": {"c": "character"},
    "put_console_char": {"c": "character"},
    "strings_equal": {"a": "left", "b": "right"},
    "say_try_registers": {
        "a": "first_register",
        "b": "second_register",
        "c": "third_register",
        "d": "fourth_register",
    },
    "say_input_register": {"r": "register_number"},
    "say_wrote_register": {"r": "register_number"},
    "say_try": {"why": "reason"},
    "substitute_field_registers": {"cap": "capacity"},
    "double_words": {"d": "value", "w": "words"},
    "float_bits": {"f": "value"},
    "sign_bit": {"x": "value"},
    "sign_ex": {"x": "value"},
    "label_collect_callback": {"l": "entry"},
    "prepend_label": {"l": "entry"},
    "string_prefix": {"s1": "prefix", "s2": "command"},
    "emit_directive_space": {"v": "size"},
    "emit_label_constant": {"v": "value"},
    "make_directive_segment": {"has": "has_start_address"},
    "signed_multiply": {"v1": "multiplicand", "v2": "multiplier"},
    "unsigned_multiply": {"v1": "multiplicand", "v2": "multiplier"},
}

C_FILES: list[pathlib.Path] = sorted([*REPO.glob("src/*.c"), *REPO.glob("include/*.h")])


def rewrite(text: str) -> str:
    """Return C ``text`` with every listed function's parameters renamed."""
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
            # Braces inside string literals (the JSON printer's "{") would
            # end the span early or late: measure it with every literal and
            # comment blanked to the same length.
            blanked: str = LITERAL_OR_COMMENT.sub(
                lambda match: re.sub(r"[^\n]", " ", match.group(0)), text
            )
            end: int = function_span(blanked, found.start())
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


if __name__ == "__main__":
    rewritten: dict[pathlib.Path, str] = {}
    for path in C_FILES:
        old_text: str = path.read_text()
        new_text: str = rewrite(old_text)
        if new_text != old_text:
            rewritten[path] = new_text
    for path, new_text in rewritten.items():
        path.write_text(new_text)
        print(f"rewrote {path.relative_to(REPO)}")
