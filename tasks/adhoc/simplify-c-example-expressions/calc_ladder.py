#!/usr/bin/env python3
"""Name each step of the blank and number-start tests in the calc demos.

C side, per demo:
- ``skip_blanks``: ``while (cur == ' ' || cur == '\\t' || cur == '\\r')``
  becomes a ``while (1)`` loop that computes five named steps (one comparison
  or one ``||`` each), breaks when the character is not blank, and advances;
  this is the order the asm's ``sb_loop`` already runs in.
- ``blank_line`` (calc-eval): ``*p != ' ' && *p != '\\t' && *p != '\\r'``
  becomes the same five steps and ``if (!is_blank)``.
- ``parse_factor`` (calc-sdt, calc-tree): ``(cur >= '0' && cur <= '9') ||
  cur == '.'`` becomes five named steps and ``if (starts_number)``.

Asm side: each ``li``/``beq`` chain becomes one ``seq``/``sge``/``sle``/
``and``/``or`` per C step and one branch, commented with the C line.  The step
values are used once, right after they are made, so they stay in ``$t``
registers (named in each routine's header comment).

Idempotent: a rewritten file no longer matches the patterns.

Usage::

    python3 tasks/adhoc/simplify-c-example-expressions/calc_ladder.py
"""

import pathlib

CALC: pathlib.Path = (
    pathlib.Path(__file__).resolve().parents[3] / "examples/src/lang/calc"
)

BLANK_DECLS: str = """\
  int is_space;
  int is_tab;
  int is_return;
  int space_or_tab;
  int is_blank;
"""


def blank_steps(indent: str, variable: str) -> str:
    """Return the five C lines that compute ``is_blank`` for ``variable``."""
    return (
        f"{indent}is_space = {variable} == ' ';\n"
        f"{indent}is_tab = {variable} == '\\t';\n"
        f"{indent}is_return = {variable} == '\\r';\n"
        f"{indent}space_or_tab = is_space || is_tab;\n"
        f"{indent}is_blank = space_or_tab || is_return;\n"
    )


SKIP_OLD: str = """\
static void skip_blanks(void) {
  while (cur == ' ' || cur == '\\t' || cur == '\\r') {
    advance();
  }
}"""

SKIP_NEW: str = (
    "static void skip_blanks(void) {\n"
    + BLANK_DECLS
    + "\n  while (1) {\n"
    + blank_steps("    ", "cur")
    + "    if (!is_blank) {\n      break;\n    }\n    advance();\n  }\n}"
)

SKIP_ASM_OLD: str = """\
sb_loop:
        lw   $t0, curchar
        li   $t1, ' '
        beq  $t0, $t1, sb_adv
        li   $t1, 9
        beq  $t0, $t1, sb_adv
        li   $t1, 13
        beq  $t0, $t1, sb_adv
"""

SKIP_ASM_NEW: str = """\
sb_loop:                             # while (1) {
        lw   $t0, curchar
        seq  $t1, $t0, ' '           # is_space = cur == ' ';
        seq  $t2, $t0, 9             # is_tab = cur == '\\t';
        seq  $t3, $t0, 13            # is_return = cur == '\\r';
        or   $t4, $t1, $t2           # space_or_tab = is_space || is_tab;
        or   $t5, $t4, $t3           # is_blank = space_or_tab || is_return;
        bnez $t5, sb_adv             # blank: go advance; otherwise break
"""

SKIP_HEADER_OLD: str = (
    "# ---------- skip_blanks() — skip ' ' '\\t' '\\r' (NOT '\\n') ----------\n"
)
SKIP_HEADER_NEW: str = (
    SKIP_HEADER_OLD
    + "#   is_space $t1, is_tab $t2, is_return $t3, space_or_tab $t4, is_blank $t5\n"
    + "#   (each step is used once, right after it is made, so it stays in a register)\n"
)

BLANK_LINE_OLD: str = """\
static int blank_line(const char* line) {
  for (const char* p = line; *p != '\\0'; p++) {
    if (*p != ' ' && *p != '\\t' && *p != '\\r') {"""

BLANK_LINE_NEW: str = (
    "static int blank_line(const char* line) {\n"
    + BLANK_DECLS
    + "\n  for (const char* p = line; *p != '\\0'; p++) {\n"
    + blank_steps("    ", "*p")
    + "    if (!is_blank) {"
)

BLANK_LINE_ASM_OLD: str = """\
        li   $t2, ' '
        beq  $t1, $t2, bl_next
        li   $t2, 9
        beq  $t1, $t2, bl_next
        li   $t2, 13
        beq  $t1, $t2, bl_next
"""

BLANK_LINE_ASM_NEW: str = """\
        seq  $t3, $t1, ' '           # is_space = *p == ' ';
        seq  $t4, $t1, 9             # is_tab = *p == '\\t';
        seq  $t5, $t1, 13            # is_return = *p == '\\r';
        or   $t6, $t3, $t4           # space_or_tab = is_space || is_tab;
        or   $t7, $t6, $t5           # is_blank = space_or_tab || is_return;
        bnez $t7, bl_next            # if (!is_blank) return 0; else next
"""

BLANK_LINE_HEADER_OLD: str = "# Leaf helper: walks lineBuf in a scratch register.\n"
BLANK_LINE_HEADER_NEW: str = (
    BLANK_LINE_HEADER_OLD
    + "#   is_space $t3, is_tab $t4, is_return $t5, space_or_tab $t6, is_blank $t7\n"
)

NUMBER_DECLS: str = """\
static double parse_factor(void) {
  int at_least_zero;
  int at_most_nine;
  int is_digit;
  int is_point;
  int starts_number;

"""

NUMBER_C_OLD: str = "  if ((cur >= '0' && cur <= '9') || cur == '.') {\n"
NUMBER_C_NEW: str = """\
  at_least_zero = cur >= '0';
  at_most_nine = cur <= '9';
  is_digit = at_least_zero && at_most_nine;
  is_point = cur == '.';
  starts_number = is_digit || is_point;
  if (starts_number) {
"""

NUMBER_ASM_OLD: str = """\
        li   $t1, '.'                # NUMBER starts with a digit or '.'
        beq  $t0, $t1, pf_number
        li   $t1, '0'
        blt  $t0, $t1, pf_bad
        li   $t1, '9'
        bgt  $t0, $t1, pf_bad
"""

NUMBER_ASM_NEW: str = """\
        sge  $t1, $t0, '0'           # at_least_zero = cur >= '0';
        sle  $t2, $t0, '9'           # at_most_nine = cur <= '9';
        and  $t3, $t1, $t2           # is_digit = at_least_zero && at_most_nine;
        seq  $t4, $t0, '.'           # is_point = cur == '.';
        or   $t5, $t3, $t4           # starts_number = is_digit || is_point;
        beqz $t5, pf_bad             # if (starts_number) ... else bad
"""


def replace_once(text: str, old: str, new: str) -> str:
    """Return ``text`` with ``old`` replaced by ``new`` when present (once)."""
    return text.replace(old, new, 1) if old in text else text


if __name__ == "__main__":
    for path in sorted(CALC.glob("calc-*.c")):
        source: str = path.read_text()
        result: str = replace_once(source, SKIP_OLD, SKIP_NEW)
        result = replace_once(result, BLANK_LINE_OLD, BLANK_LINE_NEW)
        if NUMBER_C_OLD in result:
            result = replace_once(
                result, "static double parse_factor(void) {\n", NUMBER_DECLS
            )
            result = replace_once(
                result,
                "static Node* parse_factor(void) {\n",
                NUMBER_DECLS.replace("double", "Node*", 1),
            )
            result = replace_once(result, NUMBER_C_OLD, NUMBER_C_NEW)
        if result != source:
            path.write_text(result)
            print(f"rewrote {path.name}")
    for path in sorted(CALC.glob("calc-*.asm")):
        source = path.read_text()
        result = source
        if SKIP_ASM_OLD in result:
            result = replace_once(result, SKIP_ASM_OLD, SKIP_ASM_NEW)
            result = replace_once(result, SKIP_HEADER_OLD, SKIP_HEADER_NEW)
        if BLANK_LINE_ASM_OLD in result:
            result = replace_once(result, BLANK_LINE_ASM_OLD, BLANK_LINE_ASM_NEW)
            result = replace_once(result, BLANK_LINE_HEADER_OLD, BLANK_LINE_HEADER_NEW)
        result = replace_once(result, NUMBER_ASM_OLD, NUMBER_ASM_NEW)
        if result != source:
            path.write_text(result)
            print(f"rewrote {path.name}")
