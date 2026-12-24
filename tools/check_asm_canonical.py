#!/usr/bin/env python3
"""Verify the #CANONICAL block in each example .asm against a real spim run.

The stack-visible teaching style (tasks/reference/mips-asm-teaching-style.md)
annotates each demo with hand-traced values in a SNAPSHOT diagram.  Those
values cannot be checked by the stdout golden tests, so a wrong one would rot
silently.  This checker anchors every annotated demo to a REAL run: each file
carries a machine-readable #CANONICAL block naming one canonical invocation
(args and/or a stdin file) and its exact expected stdout; the checker runs the
demo under spim and fails on any mismatch.  It verifies the canonical run's
final output (the anchor the hand-traced snapshot values are derived from), not
the intermediate register/slot values themselves.

Block grammar (comment lines; leading '#' then spaces are stripped):

    #CANONICAL (...free text...)
    #  load: ../../string-to-int.asm   # optional: shared .asm files loaded
                                       # first, relative to the demo's folder
    #  flags: -ldata 8000000             # optional: spimulator's own flags
    #  args: 5 7            # whitespace-split argv; omit / blank for none
    #  stdin: path/rel/to/examples/src   # optional
    #  status: 1            # the expected exit status; omit for 0
    #  stdout:
    #  | first expected line
    #  | second expected line

Usage:
    tools/check_asm_canonical.py FILE.asm [FILE.asm ...]
    tools/check_asm_canonical.py --all          # every *.asm with a block
    tools/check_asm_canonical.py --symbol-tables [FILE ...]

--symbol-tables checks the SYMBOL TABLE comment blocks instead, without running
spim: every block in the named files, or with no files in every tracked .s and
.asm file of the repository.  The teaching mode reads these blocks to name a
load or store's memory by its C variable (src/explain-source.c), so a block must
have the shape that code parses (tasks/reference/mips-asm-teaching-style.md,
"The SYMBOL TABLE"):

    #  SYMBOL TABLE (routine: NAME ...)      NAME is a label the file defines,
                                             declared .globl or called by jal
    #  C variable | memory addr | register | C type | bytes | role / notes
    #  -----------+-------------+----------+--------+-------+-------------
    #  i          | -8($fp)     | $t0      | int    |   4   | ...

The file-scope data has one block of its own, `#  SYMBOL TABLE (global)`,
with the same rows; the teaching mode names its rows in every routine.

A row has at least the columns of the block's header row (six in the demos; a
`|` inside the last column is text).  Its memory address is a dash (the
variable lives in a register), base + offset (-8($fp)), a label the file
defines with an optional +N, or `LABEL (.data)`.  A file-scope group of labels
may be written `.data` or `PATTERN (.data)` (with a `*` or `/` in the pattern),
and an array's stack slots as a range (`-60..-32($fp)`); the narration names
none of these, and takes a label's name from the operand.  A row with an empty
name continues the row above.  No routine gives one address to two variables.
A blank line, a code line or a full-width rule ends the block; a line in it
without a `|` is prose and is not read.

It also checks that an example with a C original (examples/src/X/NAME.asm
beside NAME.c) mirrors the C: each C function is a label of the same name
(my_main and _start are main) with a SYMBOL TABLE of its own, and a file with
.data labels has a SYMBOL TABLE (global) naming every one.  And in every
file, each ASCII bracket that joins the instructions of one C statement is
whole: a comment `-.` opens it, each later instruction of the statement has
`|` and the last `-'`, with no label, blank line or other line between them
(a full-line comment starting with `|` continues a note).

Environment:
    SPIM   path to the spimulator binary (default: <repo>/builddir/spimulator)

Exit status: 0 if every checked block matches (stdout and exit status), 1
otherwise, including when no block was found.
"""

from __future__ import annotations

import fnmatch
import os
import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT: Path = Path(__file__).resolve().parents[1]
SRC_DIR: Path = REPO_ROOT / "examples" / "src"

TABLE_MARK: str = "SYMBOL TABLE (routine:"
GLOBAL_MARK: str = "SYMBOL TABLE (global)"
# The routine a global table's rows belong to (no label has parentheses).
GLOBAL_TABLE: str = "(global)"
# A label as the scanner reads one (src/explain-source.c, is_name_character).
NAME_PATTERN: str = r"[A-Za-z0-9_.$]+"
# BASE_OFFSET: a base-plus-offset operand, e.g. "-8($fp)" or "0x10($sp)" (the
# offset optional). LABEL_PLUS: a label with an optional "+N" and "(.data)",
# e.g. "buf+4(.data)". GROUP: a row that stands for several locations: ".data",
# a glob with "*" or "/" plus "(.data)", or a range like "-8..-4($fp)".
BASE_OFFSET: re.Pattern[str] = re.compile(r"-?(\d+|0x[0-9a-fA-F]+)?\(\$\w+\)")
LABEL_PLUS: re.Pattern[str] = re.compile(
    rf"({NAME_PATTERN})(\+\d+)?(\(\.data\))?",
)
GROUP: re.Pattern[str] = re.compile(
    r"\.data|[A-Za-z0-9_.*/]*[*/][A-Za-z0-9_.*/]*\(\.data\)"
    r"|-?\d+\.\.-?\d+\(\$\w+\)",
)
# The name of a C function defined on a line that starts at column 0
# (clang-formatted C: a body's lines are indented, a prototype ends in `;`).
C_FUNCTION: re.Pattern[str] = re.compile(
    r"^(?:__attribute__\(\([^)]*\)\)\s*)?(?!typedef\b)[A-Za-z_][\w \t*]*?\b(\w+)\s*\(",
)
# A character or string literal on a line of assembly: a 'c' character literal
# or a "..." string literal, backslash escapes allowed.
LITERAL: re.Pattern[str] = re.compile(r"'(?:\\.|[^'\\])'|\"(?:\\.|[^\"\\])*\"")
# The assembly directives that switch to a data segment, and to a text one.
DATA_SEGMENTS: frozenset[str] = frozenset({".data", ".rdata", ".sdata", ".kdata"})
TEXT_SEGMENTS: frozenset[str] = frozenset({".text", ".ktext"})


def symbol_table_problems(path: Path) -> list[str]:
    """The problems in the SYMBOL TABLE blocks of the assembly file PATH.

    Each problem is one line, "FILE:LINE: what is wrong".

    Args:
        path: An assembly file.

    Returns:
        The problems, in line order; empty when every block is well formed.

    >>> import tempfile
    >>> with tempfile.TemporaryDirectory() as directory:
    ...     asm: Path = Path(directory) / "t.s"
    ...     _ = asm.write_text(
    ...         "  .globl main\\n"
    ...         "#  SYMBOL TABLE (routine: main)\\n"
    ...         "#  C variable | memory addr | register | C type | bytes | notes\\n"
    ...         "#  i          | -8($fp)     | $t0      | int    |   4   | count\\n"
    ...         "#  j          | -8($fp)     | -        | int    |   4   | x\\n"
    ...         "#  m          | -12($fp)    | -        | int\\n"
    ...         "#  k          | nowhere     | -        | int    |   4   | x\\n"
    ...         "main: jr $ra\\n",
    ...     )
    ...     for problem in symbol_table_problems(asm):
    ...         print(problem.split(": ", 1)[1])
    -8($fp) is already the address of i in main
    the row has 4 columns, fewer than its header's 6
    nowhere is not a dash, base + offset or a label the file defines
    """
    lines: list[str] = path.read_text(encoding="utf-8", errors="replace").splitlines()
    # defined: every label definition, "name:" at a line start;
    # routines: every name after ".globl" or "jal", after any labels on the line.
    defined: set[str] = set(
        re.findall(rf"^\s*({NAME_PATTERN}):", "\n".join(lines), re.MULTILINE)
    )
    routines: set[str] = set(
        re.findall(
            rf"^\s*(?:{NAME_PATTERN}:\s*)*(?:\.globl|jal)\s+({NAME_PATTERN})",
            "\n".join(lines),
            re.MULTILINE,
        ),
    )
    problems: list[str] = []
    routine: str | None = None
    addresses: dict[tuple[str, str], str] = {}
    # Each table's routine (GLOBAL_TABLE for the global one) and the
    # addresses its rows give.
    tables: dict[str, list[str]] = {}
    columns: int = 0
    for number, line in enumerate(lines, start=1):
        text: str = line.strip()
        where: str = f"{path.relative_to(REPO_ROOT).as_posix() if path.is_relative_to(REPO_ROOT) else path.name}:{number}"
        if not text.startswith("#"):
            routine = None
            continue
        body: str = text.lstrip("#").strip(" \t-")
        if GLOBAL_MARK in body:
            routine = GLOBAL_TABLE
            columns = 0
            tables.setdefault(GLOBAL_TABLE, [])
        elif TABLE_MARK in body:
            # The routine's name, at the start of the text after the table mark.
            name_match: re.Match[str] | None = re.match(
                NAME_PATTERN,
                body.split(TABLE_MARK, 1)[1].strip(),
            )
            routine = name_match.group(0) if name_match is not None else ""
            columns = 0
            tables.setdefault(routine, [])
            if routine not in defined:
                problems.append(
                    f"{where}: routine {routine!r} is not a label the file defines"
                )
            elif routine not in routines:
                problems.append(
                    f"{where}: routine {routine} is not declared .globl or called by jal"
                )
            else:
                pass  # a routine the narration can find
        elif routine is None:
            pass  # a comment outside every table
        elif "|" in text:
            fields: list[str] = [
                field.strip(" \t#") for field in text.lstrip("#").split("|")
            ]
            name: str = fields[0]
            location: str = fields[1] if len(fields) > 1 else ""
            if name == "C variable":
                columns = len(fields)
            elif name == "":
                pass  # a continuation of the row above, or quoted output
            elif len(fields) < columns:
                problems.append(
                    f"{where}: the row has {len(fields)} columns, fewer than its header's {columns}",
                )
            elif location == "":
                pass  # a row with no address column filled in
            elif location in {"—", "-"}:
                pass  # the variable lives in a register
            elif BASE_OFFSET.fullmatch(location.replace(" ", "")):
                pass  # a stack slot
            elif (
                label_match := LABEL_PLUS.fullmatch(location.replace(" ", ""))
            ) is not None and label_match.group(1) in defined:
                pass  # a .data label
            elif GROUP.fullmatch(location.replace(" ", "")):
                pass  # a group of file-scope labels, or an array's slots
            else:
                problems.append(
                    f"{where}: {location} is not a dash, base + offset or a label the file defines",
                )
            compact: str = location.replace(" ", "")
            if (
                len(fields) >= columns
                and name not in {"C variable", ""}
                and compact not in {"—", "-", ""}
            ):
                if (routine, compact) in addresses:
                    problems.append(
                        f"{where}: {location} is already the address of "
                        f"{addresses[(routine, compact)]} in {routine}",
                    )
                else:
                    addresses[(routine, compact)] = name
                tables[routine].append(compact)
        elif body == "" and len(text) > 20:
            routine = None  # a full-width rule ends the table
        else:
            pass  # prose inside the table, or a short blank comment
    return (
        problems + mirror_problems(path, lines, tables) + bracket_problems(path, lines)
    )


def problem_place(path: Path, number: int) -> str:
    """The FILE:LINE a problem is reported at, FILE relative to the repository.

    Args:
        path: The assembly file.
        number: The line number, from 1.

    Returns:
        The place, as "FILE:LINE".
    """
    return f"{path.relative_to(REPO_ROOT).as_posix() if path.is_relative_to(REPO_ROOT) else path.name}:{number}"


def c_functions(c_text: str) -> list[str]:
    """The functions a C file defines, as the assembly names them.

    ``my_main`` and ``_start`` are ``main``, the routine spim's startup
    code calls.

    Args:
        c_text: The C file's text.

    Returns:
        The names, in the order the C defines them.

    >>> c_functions(
    ...     "static int data[6] = {5, 2};\\n"
    ...     "static void bubble_sort(int* array, int count) {\\n"
    ...     "  helper(array);\\n"
    ...     "}\\n"
    ...     "int helper(int* a);\\n"
    ...     "__attribute__((noreturn)) void _start(void) {\\n"
    ...     "int my_main(int argc, char** argv) {\\n",
    ... )
    ['bubble_sort', 'main', 'main']
    """
    return [
        {"my_main": "main", "_start": "main"}.get(match.group(1), match.group(1))
        for line in c_text.splitlines()
        if (match := C_FUNCTION.match(line)) is not None
        and (";" not in line or "{" in line)
    ]


def mirror_problems(
    path: Path,
    lines: list[str],
    tables: dict[str, list[str]],
) -> list[str]:
    """How the example assembly file PATH fails to mirror its C original.

    Only a file under examples/src with a C file of the same name beside it
    is checked: each C function must be a label the assembly defines, with
    a SYMBOL TABLE of its own, and when the file defines .data labels, a
    SYMBOL TABLE (global) must name each one (by its label, or a group
    pattern with ``*`` or ``/``, or ``.data`` for all).

    Args:
        path: The assembly file.
        lines: Its lines.
        tables: Each SYMBOL TABLE's routine (GLOBAL_TABLE for the global
            one) and the addresses its rows give, without spaces.

    Returns:
        The problems, one line each, "FILE:LINE: what is wrong" (line 1
        for what the whole file lacks).
    """
    c_file: Path = path.with_suffix(".c")
    if not (path.is_relative_to(SRC_DIR) and c_file.is_file()):
        return []
    where: str = problem_place(path, 1)
    # Every label definition, "name:" at a line start.
    labels: set[str] = set(
        re.findall(rf"^\s*({NAME_PATTERN}):", "\n".join(lines), re.MULTILINE),
    )
    # The labels defined while the assembler is in a data segment.
    data_labels: list[str] = []
    in_data: bool = False
    for line in lines:
        code: str = line.split("#", 1)[0].strip()
        # A label definition at the start of the line (group 1 the name), then blanks.
        label_match: re.Match[str] | None = re.match(rf"({NAME_PATTERN}):\s*", code)
        # The first word after any label: an opcode or a directive.
        words: list[str] = code[label_match.end() if label_match else 0 :].split()
        if words[:1] and words[0] in DATA_SEGMENTS:
            in_data = True
        elif words[:1] and words[0] in TEXT_SEGMENTS:
            in_data = False
        elif in_data and label_match is not None:
            data_labels.append(label_match.group(1))
        else:
            pass  # an instruction, a comment, or a directive inside a segment
    global_rows: list[str] = tables.get(GLOBAL_TABLE, [])

    def covered(label: str) -> bool:
        """True when a row of the global table names the .data label LABEL."""
        # A location covers the label when it is ".data", or is the label with any "+N"
        # offset removed (re.sub drops a trailing "+digits"), or a glob matching it.
        return any(
            location == ".data"
            or re.sub(r"\+\d+$", "", location.removesuffix("(.data)")) == label
            or any(
                fnmatch.fnmatchcase(label, pattern)
                for pattern in location.removesuffix("(.data)").split("/")
            )
            for location in global_rows
        )

    functions: list[str] = list(
        dict.fromkeys(c_functions(c_file.read_text(encoding="utf-8"))),
    )
    return (
        [
            f"{where}: the C function {name} is not a label of the assembly"
            for name in functions
            if name not in labels
        ]
        + [
            f"{where}: the C function {name} has no SYMBOL TABLE (routine: {name})"
            for name in functions
            if name in labels and name not in tables
        ]
        + (
            [f"{where}: the file defines .data labels but has no SYMBOL TABLE (global)"]
            if data_labels and GLOBAL_TABLE not in tables
            else [
                f"{where}: the .data label {label} has no row in the SYMBOL TABLE (global)"
                for label in data_labels
                if GLOBAL_TABLE in tables and not covered(label)
            ]
        )
    )


def inline_comment(line: str) -> str | None:
    """The comment on a line of code, after its ``#`` and spaces, or None.

    A ``#`` inside a character or string literal is not a comment.

    Args:
        line: A line of assembly.

    Returns:
        The comment's text, or None when the line has none.

    >>> inline_comment("        li $t0, '#'   # -.  c = '#'")
    "-.  c = '#'"
    >>> inline_comment("        syscall") is None
    True
    """
    # The line with every literal blanked out, so only a real `#` is found.
    index: int = LITERAL.sub(
        lambda match: "x" * len(match.group(0)),
        line,
    ).find("#")
    return line[index + 1 :].strip() if index >= 0 else None


def bracket_problems(path: Path, lines: list[str]) -> list[str]:
    """The ASCII brackets in the assembly file PATH that are not whole.

    A bracket joins the instructions of one C statement in the comment
    column: the first one's comment is ``-.`` and the statement, each middle
    one's starts with ``|``, the last one's with ``-'``.  Only a full-line
    comment starting with ``|`` (a note's continuation) may come between
    them.

    Args:
        path: The assembly file.
        lines: Its lines.

    Returns:
        The problems, one line each, "FILE:LINE: what is wrong".

    >>> bracket_problems(
    ...     Path("t.s"),
    ...     [
    ...         "  li $t0, 1    # -.  n = 1",
    ...         "  sw $t0, 0($fp) # -'",
    ...         "  li $t0, 1    # -.  n = 1",
    ...         "loop:",
    ...         "  sw $t0, 0($fp) # -'",
    ...         "  nop          # |",
    ...     ],
    ... )
    ["t.s:4: the bracket opened on line 3 ends before its -'", "t.s:5: -' has no -. above it", 't.s:6: | has no -. above it']
    """
    problems: list[str] = []
    opened: int | None = None  # the line of the bracket's `-.`, while open
    for number, line in enumerate(lines, start=1):
        text: str = line.strip()
        is_comment: bool = text.startswith("#")
        # An instruction: what is left after removing the leading "name:" labels does
        # not start a comment ("#") or a directive (".").
        is_instruction: bool = (
            text != ""
            and not is_comment
            and re.sub(rf"^({NAME_PATTERN}:\s*)+", "", text)[:1] not in {"", "#", "."}
        )
        comment: str = (
            text.lstrip("#").strip()
            if is_comment
            else (inline_comment(line) or "")
            if is_instruction
            else ""
        )
        mark: str = next(
            (mark for mark in ("-.", "|", "-'") if comment.startswith(mark)),
            "",
        )
        # The line starts with a label definition, "name:".
        has_label: bool = re.match(rf"{NAME_PATTERN}:", text) is not None
        if opened is not None and (
            (is_comment and mark != "|")
            or (not is_comment and not is_instruction)
            or (is_instruction and (has_label or mark not in {"|", "-'"}))
        ):
            problems.append(
                f"{problem_place(path, number)}: the bracket opened on line {opened} ends before its -'",
            )
            opened = None
        elif not is_instruction:
            pass  # a comment, blank, label or directive line outside a bracket
        elif mark == "-.":
            if comment[2:].strip() == "":
                problems.append(
                    f"{problem_place(path, number)}: the bracket opens with no C statement",
                )
            opened = number
        elif mark in {"|", "-'"} and opened is None:
            problems.append(f"{problem_place(path, number)}: {mark} has no -. above it")
        elif mark == "-'":
            opened = None
        else:
            pass  # a middle line, or an instruction outside every bracket
    if opened is not None:
        problems.append(
            f"{problem_place(path, opened)}: the bracket opened here is never closed",
        )
    return problems


def check_symbol_tables(names: list[str]) -> int:
    """Print the SYMBOL TABLE problems in NAMES (or every assembly file).

    Args:
        names: Assembly files; empty means every .s and .asm file of the
            repository outside its build and dependency trees (the image
            build has no .git, so the files are found by walking the tree).

    Returns:
        0 when every block is well formed, else 1.
    """
    skipped: set[str] = {".git", "builddir", "node_modules", "target", "elpa", "deps"}
    paths: list[Path] = (
        [Path(name).resolve() for name in names]
        if names
        else sorted(
            path
            for path in REPO_ROOT.rglob("*")
            if path.suffix in {".s", ".asm"}
            and path.is_file()
            and skipped.isdisjoint(path.relative_to(REPO_ROOT).parts)
        )
    )
    problems: list[str] = [
        problem for path in paths for problem in symbol_table_problems(path)
    ]
    for problem in problems:
        print(problem, file=sys.stderr)
    print(f"{len(paths)} files, {len(problems)} SYMBOL TABLE problems")
    return 1 if problems else 0


def main(argv: list[str]) -> int:
    """Check the files named on the command line (or --all)."""

    def check_file(asm: Path) -> bool | None:
        """Check one file. True=pass, False=fail, None=no #CANONICAL block."""

        def run_demo(
            asm: Path,
            flags: list[str],
            loads: list[str],
            args: list[str],
            stdin_file: str | None,
        ) -> tuple[str, int]:
            """Run `spim FLAGS -f LOAD... -f asm args` (optional stdin); return stdout and status.

            stderr is dropped.
            """

            def spim_path() -> Path:
                """The spim binary to run — $SPIM if set, else the in-tree build."""
                env: str | None = os.environ.get("SPIM")
                return Path(env) if env else REPO_ROOT / "builddir" / "spimulator"

            cmd: list[str] = [
                str(spim_path()),
                *flags,
                *[
                    option
                    for load in loads
                    for option in ("-f", str(asm.parent / load))
                ],
                "-f",
                str(asm),
                *args,
            ]
            stdin_bytes: bytes = b""
            if stdin_file:
                stdin_bytes = (SRC_DIR / stdin_file).read_bytes()
            completed: subprocess.CompletedProcess[bytes] = subprocess.run(
                cmd,
                input=stdin_bytes,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            return completed.stdout.decode(), completed.returncode

        def parse_canonical(path: Path) -> dict[str, object] | None:
            """Parse the one #CANONICAL block in `path`, or None if it has none."""

            def strip_comment(line: str) -> str | None:
                """Return a comment line's content (after '# '), or None if not a comment."""
                stripped: str = line.lstrip()
                if not stripped.startswith("#"):
                    return None
                return stripped[1:].lstrip()

            lines: list[str] = path.read_text().splitlines()
            start: int = -1
            for index, line in enumerate(lines):
                content: str | None = strip_comment(line)
                if content is not None and content.startswith("CANONICAL"):
                    start = index
                    break
            if start < 0:
                return None

            args: list[str] = []
            flags: list[str] = []
            loads: list[str] = []
            stdin_file: str | None = None
            status: int = 0
            expected: list[str] = []
            in_stdout: bool = False
            for line in lines[start + 1 :]:
                content: str | None = strip_comment(line)
                if content is None:
                    break  # the block ends at the first non-comment line
                elif content.startswith("|"):
                    expected.append(content[1:].removeprefix(" "))
                    continue
                else:
                    if content.startswith("args:"):
                        args = content[len("args:") :].split()
                        in_stdout = False
                    elif content.startswith("flags:"):
                        flags = content[len("flags:") :].split()
                        in_stdout = False
                    elif content.startswith("load:"):
                        loads = content[len("load:") :].split()
                        in_stdout = False
                    elif content.startswith("stdin:"):
                        stdin_file = content[len("stdin:") :].strip()
                        in_stdout = False
                    elif content.startswith("status:"):
                        status = int(content[len("status:") :].strip())
                        in_stdout = False
                    elif content.startswith("stdout:"):
                        in_stdout = True
                    elif in_stdout:
                        break
            return {
                "args": args,
                "flags": flags,
                "loads": loads,
                "stdin_file": stdin_file,
                "status": status,
                "expected": expected,
            }

        block: dict[str, object] | None = parse_canonical(asm)
        if block is None:
            return None
        args: list[str] = block["args"]  # type: ignore[assignment]
        flags: list[str] = block["flags"]  # type: ignore[assignment]
        loads: list[str] = block["loads"]  # type: ignore[assignment]
        stdin_file: str | None = block["stdin_file"]  # type: ignore[assignment]
        expected_lines: list[str] = block["expected"]  # type: ignore[assignment]
        expected_status: int = block["status"]  # type: ignore[assignment]
        actual: str
        status: int
        actual, status = run_demo(asm, flags, loads, args, stdin_file)
        actual_lines: list[str] = actual.splitlines()
        rel: str = asm.relative_to(REPO_ROOT).as_posix()
        if actual_lines == expected_lines and status == expected_status:
            print(f"PASS  {rel}")
            return True
        print(f"FAIL  {rel}", file=sys.stderr)
        if status != expected_status:
            print(
                f"  exit status: expected {expected_status}, got {status}",
                file=sys.stderr,
            )
        print(f"  expected: {expected_lines!r}", file=sys.stderr)
        print(f"  actual:   {actual_lines!r}", file=sys.stderr)
        return False

    if not argv:
        print(__doc__)
        return 2
    if argv[0] == "--symbol-tables":
        return check_symbol_tables(argv[1:])
    files: list[Path]
    if argv == ["--all"]:
        files = sorted(SRC_DIR.rglob("*.asm"))
    else:
        files = [Path(a).resolve() for a in argv]

    status: int = 0
    checked: int = 0
    for asm in files:
        result: bool | None = check_file(asm)
        if result is None:
            continue
        checked += 1
        if not result:
            status = 1
    if checked == 0:
        # Checking nothing must not pass.
        print("no #CANONICAL blocks found in the given files", file=sys.stderr)
        return 1
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
