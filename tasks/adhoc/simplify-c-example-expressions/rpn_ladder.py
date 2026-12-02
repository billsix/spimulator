#!/usr/bin/env python3
"""Name each step of the whitespace and operator tests in the RPN ladder.

C side: the ``c == ' ' || c == '\\n' || ...`` test becomes seven named locals
(one comparison or one ``||`` each) declared with the function's other locals,
and ``is_operator``'s one-line ``return`` becomes the same shape.  Asm side:
the matching ``li``/``beq`` chain becomes one ``seq`` or ``or`` per C step,
then one ``bnez``, each commented with the C line it implements.

Idempotent: a file already rewritten no longer matches the patterns.

Usage::

    python3 tasks/adhoc/simplify-c-example-expressions/rpn_ladder.py rpn-2-ops rpn ...
"""

import pathlib
import re
import sys

RPN: pathlib.Path = (
    pathlib.Path(__file__).resolve().parents[3] / "examples/src/algorithms/rpn"
)

WHITESPACE_DECLS: str = """\
  int is_space;
  int is_newline;
  int is_tab;
  int is_return;
  int space_or_newline;
  int tab_or_return;
  int is_whitespace;
"""

OPERATOR_BODY: str = """\
static int is_operator(int c) {
  int is_plus;
  int is_minus;
  int is_times;
  int is_divide;
  int plus_or_minus;
  int times_or_divide;
  int result;

  is_plus = c == '+';
  is_minus = c == '-';
  is_times = c == '*';
  is_divide = c == '/';
  plus_or_minus = is_plus || is_minus;
  times_or_divide = is_times || is_divide;
  result = plus_or_minus || times_or_divide;
  return result;
}"""

# (C name, character as written in C, asm immediate) for each test.
WHITESPACE_STEPS: list[tuple[str, str, str]] = [
    ("is_space", "' '", "' '"),
    ("is_newline", "'\\n'", "10"),
    ("is_tab", "'\\t'", "9"),
    ("is_return", "'\\r'", "13"),
]
WHITESPACE_JOINS: list[tuple[str, str, str]] = [
    ("space_or_newline", "is_space", "is_newline"),
    ("tab_or_return", "is_tab", "is_return"),
    ("is_whitespace", "space_or_newline", "tab_or_return"),
]
OPERATOR_STEPS: list[tuple[str, str, str]] = [
    ("is_plus", "'+'", "'+'"),
    ("is_minus", "'-'", "'-'"),
    ("is_times", "'*'", "'*'"),
    ("is_divide", "'/'", "'/'"),
]
OPERATOR_JOINS: list[tuple[str, str, str]] = [
    ("plus_or_minus", "is_plus", "is_minus"),
    ("times_or_divide", "is_times", "is_divide"),
    ("result", "plus_or_minus", "times_or_divide"),
]


def asm_steps(
    character: str,
    label: str,
    variable: str,
    steps: list[tuple[str, str, str]],
    joins: list[tuple[str, str, str]],
) -> str:
    """Return the asm for one named-step test: four ``seq``, three ``or``, a ``bnez``.

    Args:
        character: The register holding the character (``$s3`` or ``$t0``).
        label: The branch target when the test is true.
        variable: The C variable the comparisons read (``c`` or ``cur``).
        steps: The four comparisons.
        joins: The three ``||`` steps.

    Returns:
        The replacement asm lines, newline-terminated.
    """
    registers: dict[str, str] = {}
    lines: list[str] = []
    for index, (name, c_char, immediate) in enumerate(steps):
        registers[name] = f"$t{index + 1}"
        instruction: str = f"        seq  {registers[name]}, {character}, {immediate}"
        lines.append(f"{instruction:<37}# {name} = {variable} == {c_char};")
    for index, (name, left, right) in enumerate(joins):
        registers[name] = f"$t{index + 5}"
        instruction = (
            f"        or   {registers[name]}, {registers[left]}, {registers[right]}"
        )
        lines.append(f"{instruction:<37}# {name} = {left} || {right};")
    final: str = registers[joins[-1][0]]
    lines.append(
        f"{'        bnez ' + final + ', ' + label:<37}# if ({joins[-1][0]}) ..."
    )
    return "\n".join(lines) + "\n"


def chain(
    character: str, scratch: str, values: list[str], label: str
) -> re.Pattern[str]:
    """Return a pattern for a ``li scratch, v`` / ``beq character, scratch, label`` chain.

    Args:
        character: The register holding the character.
        scratch: The register each ``li`` loads.
        values: The four immediates, in order.
        label: The branch target.

    Returns:
        The compiled pattern.
    """
    body: str = "".join(
        rf"        li +\{scratch}, {re.escape(value)}[^\n]*\n"
        rf"        beq +\{character}, \{scratch}, {label}[^\n]*\n"
        for value in values
    )
    return re.compile(body)


def rewrite_c(text: str) -> str:
    """Return the C demo with both tests split into named steps."""
    text = re.sub(
        r"static int is_operator\(int c\) \{\n"
        r"  return c == '\+' \|\| c == '-' \|\| c == '\*' \|\| c == '/';\n\}",
        lambda _: OPERATOR_BODY,
        text,
    )
    test: re.Match[str] | None = re.search(
        r"( +)if \((\w+) == ' ' \|\| \2 == '\\n' \|\| \2 == '\\t' \|\| \2 == '\\r'\) \{\n",
        text,
    )
    if test is None:
        return text
    indent: str = test.group(1)
    variable: str = test.group(2)
    steps: str = "".join(
        f"{indent}{name} = {variable} == {c_char};\n"
        for name, c_char, _ in WHITESPACE_STEPS
    ) + "".join(
        f"{indent}{name} = {left} || {right};\n"
        for name, left, right in WHITESPACE_JOINS
    )
    text = (
        text[: test.start()]
        + steps
        + f"{indent}if (is_whitespace) {{\n"
        + text[test.end() :]
    )
    declarations: re.Match[str] | None = re.search(
        r"^  int c = read_char\(\);\n|^  int depth = 0;\n", text, re.MULTILINE
    )
    if declarations is None:
        raise ValueError("no declaration block")
    return text[: declarations.end()] + WHITESPACE_DECLS + text[declarations.end() :]


def rewrite_asm(text: str) -> str:
    """Return the asm demo with both ``beq`` chains replaced by named steps."""
    for character, scratch in (("$s3", "$t0"), ("$t0", "$t1")):
        variable: str = "c" if character == "$s3" else "cur"
        for values, steps, joins in (
            (["' '", "10", "9", "13"], WHITESPACE_STEPS, WHITESPACE_JOINS),
            (["'+'", "'-'", "'*'", "'/'"], OPERATOR_STEPS, OPERATOR_JOINS),
        ):
            pattern: re.Pattern[str] = chain(character, scratch, values, r"(\w+)")
            pattern = re.compile(
                pattern.pattern.replace(r"(\w+)", r"(?P<label>\w+)", 1).replace(
                    r"(\w+)", r"(?P=label)"
                )
            )
            text = pattern.sub(
                lambda m, s=steps, j=joins, c=character, v=variable: asm_steps(
                    c, m.group("label"), v, s, j
                ),
                text,
            )
    return text


if __name__ == "__main__":
    for demo in sys.argv[1:]:
        for suffix, function in ((".c", rewrite_c), (".asm", rewrite_asm)):
            path: pathlib.Path = RPN / f"{demo}{suffix}"
            old: str = path.read_text()
            new: str = function(old)
            if new != old:
                path.write_text(new)
                print(f"rewrote {path.name}")
