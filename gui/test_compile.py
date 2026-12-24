"""Compile every C example through the C engine's graphical teaching mode.

The session (``gui/session.c``, as ``spimulator-c-session``) must compile each example
that is in SpimC, load it with the shared assembly it calls, and run it with no error;
and it must find the line of the C that each statement of the assembly comes from.  It
must refuse the others, and name a line.  Which are which: ``REFUSED`` in
``examples/src/lang/spimcc/test_spimcc.py``.

    python3 gui/test_compile.py SESSION
"""

import concurrent.futures
import importlib.util
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
from typing import Any

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[1]
EXAMPLES: pathlib.Path = ROOT / "examples" / "src"

# The program that shows which `for` loop a step belongs to, and the lines of its C that
# the statements of its assembly come from, in the assembly's order.
LOOPS: str = """\
int total;

void add(int count) {
  int i;
  int j;
  /* total = 0; */
  for (i = 0; i < count; i++) {
    for (j = 0; j < i; j++) {
      total = total + 1;
    }
  }
  for (i = 0; i < count; i++) {
    total = total +
            1;
  }
}

int main(int argc, char** argv) {
  total = 0; /* again */
  add(3);
  return total;
}
"""

# The notes that head the rest of a statement that a label cuts in two.
NOTES: tuple[str, ...] = ("argument ", "left ", "push", "pop", "index ", "address ")

# White space, or a comment: /* ... */ or // ...
BLANK: re.Pattern[str] = re.compile(r"\s+|/\*.*?\*/|//[^\n]*", re.DOTALL)

LOOP_LINES: list[int] = [7, 7, 8, 8, 9, 8, 7, 12, 12, 13, 12, 19, 20, 21]


def refused() -> set[str]:
    """The examples that spimcc refuses on purpose, from ``examples/src``."""
    path: pathlib.Path = EXAMPLES / "lang" / "spimcc" / "test_spimcc.py"
    spec = importlib.util.spec_from_file_location("test_spimcc", path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return set(module.REFUSED)


def answers(session: str, commands: list[str], folder: str) -> list[Any]:
    """What the session answers to each command.

    Args:
        session: the session program.
        commands: the commands.
        folder: where to run it.
    """
    path: pathlib.Path = pathlib.Path(folder) / "commands"
    path.write_text("\n".join(commands) + "\n")
    lines: str = subprocess.run(
        [session, str(path)],
        cwd=folder,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        check=True,
        timeout=100,
    ).stdout.decode("utf-8", "replace")
    return [json.loads(line) for line in lines.splitlines()]


def starts_on(lines: list[str], line: int, statement: str) -> bool:
    """Whether a statement starts on a line of the C, however it is laid out.

    Args:
        lines: the C.
        line: the line's number.
        statement: the statement.

    Example:
        >>> starts_on(["total = /* so far */ total +", "        1;"], 1, "total=total+1;")
        True
        >>> starts_on(["int i;", "i = 0;"], 1, "i = 0;")
        False
    """
    # A statement may go on for some lines.
    text: str = BLANK.sub("", "\n".join(lines[line - 1 : line + 12]))
    start: int = text.find(BLANK.sub("", statement))
    return 0 <= start < len(BLANK.sub("", lines[line - 1]))


def wrong_lines(source: str, statements: list[tuple[int, int, str]]) -> list[str]:
    """The statements that do not start on the line of the C found for them.

    Args:
        source: the C.
        statements: for each, its line in the assembly, its line in the C, its text.
    """
    # The two brackets that stand for no statement.
    own: tuple[str, ...] = ("prologue: ", "epilogue: ")
    lines: list[str] = source.split("\n")
    return [
        f"{line}: {text} (line {c_line} of the C)"
        for line, c_line, text in statements
        if not text.startswith(own if c_line == 0 else NOTES)
        and not (c_line > 0 and starts_on(lines, c_line, text))
    ]


def check(session: str, source: pathlib.Path, is_refused: bool) -> str:
    """Compile one example.

    Args:
        session: the session program.
        source: its C.
        is_refused: whether it is outside SpimC.

    Returns:
        str: what is wrong, or "".
    """
    with tempfile.TemporaryDirectory() as folder:
        compiled: Any
        ran: Any
        statements: Any
        compiled, ran, statements = answers(
            session,
            [
                f"compile\t{source}\t{folder}/out.asm\t--\t3\t4",
                "run\t3000",
                "c_lines",
            ],
            folder,
        )
    if is_refused:
        return "" if compiled.get("line", 0) > 0 else f"not refused: {compiled}"
    if "message" in compiled:
        return f"line {compiled['line']}: {compiled['message']}"
    if ran["status"] == "error" or not statements:
        return f"it did not run: {ran['messages']}"
    return "; ".join(wrong_lines(source.read_text(), statements))


def main(arguments: list[str]) -> int:
    """Compile every example, then LOOPS.

    Args:
        arguments: the session program.

    Returns:
        int: the exit status.
    """
    if len(arguments) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    session: str = str(pathlib.Path(arguments[0]).resolve())
    skipped: set[str] = refused()
    # A program: C with a `_start` or a `main`, documented as one.
    sources: list[pathlib.Path] = [
        path
        for path in sorted(EXAMPLES.rglob("*.c"))
        if "/* BUILD AND RUN" in path.read_text()
        or path.relative_to(EXAMPLES).as_posix() in skipped
    ]
    problems: list[str]
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        problems = [
            f"{source.relative_to(EXAMPLES)}: {problem}"
            for source, problem in zip(
                sources,
                pool.map(
                    lambda path: check(
                        session,
                        path,
                        path.relative_to(EXAMPLES).as_posix() in skipped,
                    ),
                    sources,
                ),
                strict=True,
            )
            if problem
        ]
    with tempfile.TemporaryDirectory() as folder:
        path = pathlib.Path(folder) / "loops.c"
        path.write_text(LOOPS)
        statements: Any = answers(
            session,
            [f"compile\t{path}\t{folder}/loops.asm", "c_lines"],
            folder,
        )[1]
    found: list[int] = [line for _, line, _ in statements if line > 0]
    if found != LOOP_LINES:
        problems.append(f"loops: {statements}, not {LOOP_LINES}")
    print("\n".join(problems))
    print(f"compile: {len(sources) + 1} programs, {len(problems)} wrong")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
