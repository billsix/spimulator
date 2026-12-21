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

Environment:
    SPIM   path to the spimulator binary (default: <repo>/builddir/spimulator)

Exit status: 0 if every checked block matches (stdout and exit status), 1
otherwise, including when no block was found.
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT: Path = Path(__file__).resolve().parents[1]
SRC_DIR: Path = REPO_ROOT / "examples" / "src"

TABLE_MARK: str = "SYMBOL TABLE (routine:"
# A label as the scanner reads one (src/explain-source.c, is_name_character).
NAME_PATTERN: str = r"[A-Za-z0-9_.$]+"
BASE_OFFSET: re.Pattern[str] = re.compile(r"-?(\d+|0x[0-9a-fA-F]+)?\(\$\w+\)")
LABEL_PLUS: re.Pattern[str] = re.compile(
    rf"({NAME_PATTERN})(\+\d+)?(\(\.data\))?",
)
GROUP: re.Pattern[str] = re.compile(
    r"\.data|[A-Za-z0-9_.*/]*[*/][A-Za-z0-9_.*/]*\(\.data\)"
    r"|-?\d+\.\.-?\d+\(\$\w+\)",
)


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
    columns: int = 0
    for number, line in enumerate(lines, start=1):
        text: str = line.strip()
        where: str = f"{path.relative_to(REPO_ROOT).as_posix() if path.is_relative_to(REPO_ROOT) else path.name}:{number}"
        if not text.startswith("#"):
            routine = None
            continue
        body: str = text.lstrip("#").strip(" \t-")
        if TABLE_MARK in body:
            name_match: re.Match[str] | None = re.match(
                NAME_PATTERN,
                body.split(TABLE_MARK, 1)[1].strip(),
            )
            routine = name_match.group(0) if name_match is not None else ""
            columns = 0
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
        elif body == "" and len(text) > 20:
            routine = None  # a full-width rule ends the table
        else:
            pass  # prose inside the table, or a short blank comment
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
    skipped: set[str] = {".git", "builddir", "node_modules", "target", "elpa"}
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
            args: list[str],
            stdin_file: str | None,
        ) -> tuple[str, int]:
            """Run `spim -f asm args` (optional stdin); return stdout and the exit status.

            stderr is dropped.
            """

            def spim_path() -> Path:
                """The spim binary to run — $SPIM if set, else the in-tree build."""
                env: str | None = os.environ.get("SPIM")
                return Path(env) if env else REPO_ROOT / "builddir" / "spimulator"

            cmd: list[str] = [str(spim_path()), "-f", str(asm), *args]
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
            stdin_file: str | None = None
            status: int = 0
            expected: list[str] = []
            in_stdout: bool = False
            for line in lines[start + 1 :]:
                content: str | None = strip_comment(line)
                if content is None:
                    break  # the block ends at the first non-comment line
                elif content.startswith("|"):
                    expected.append(
                        content[1:].lstrip()
                        if content[1:].startswith(" ")
                        else content[1:]
                    )
                    continue
                else:
                    if content.startswith("args:"):
                        args = content[len("args:") :].split()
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
                "stdin_file": stdin_file,
                "status": status,
                "expected": expected,
            }

        block: dict[str, object] | None = parse_canonical(asm)
        if block is None:
            return None
        args: list[str] = block["args"]  # type: ignore[assignment]
        stdin_file: str | None = block["stdin_file"]  # type: ignore[assignment]
        expected_lines: list[str] = block["expected"]  # type: ignore[assignment]
        expected_status: int = block["status"]  # type: ignore[assignment]
        actual: str
        status: int
        actual, status = run_demo(asm, args, stdin_file)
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
