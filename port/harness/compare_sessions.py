"""Compare what the engines give their graphical front ends.

The session layers of the C engine (``gui/session.c``), the Python port
(``port/python/spimulator_gui/session.py``) and the Rust port
(``port/rust/src/session.rs``) take the same commands and answer in JSON.  This runs
the same commands through all three, for every example program and for cases that the
examples do not reach, and reports any answer that differs from Python's, and any step
that names an explanation page (``port/gui/pages.json``) that does not exist.

    python3 port/harness/compare_sessions.py NAME=SESSION ... [PROGRAM.asm ...]

Each SESSION is a built session program to compare with Python's, and NAME what to call
it: ``c=builddir/spimulator-c-session rust=port/rust/target/release/spimulator-session``.
With programs named, only those are compared.  The exit status is 1 if anything differs.
"""

import concurrent.futures
import json
import os
import pathlib
import subprocess
import sys
import tempfile
from typing import Any

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[2]
EXAMPLES: pathlib.Path = ROOT / "examples" / "src"
PAGES: pathlib.Path = ROOT / "port" / "gui" / "pages.json"

# The environment all of them see: the program's stack holds it, so it must be equal.
ENVIRONMENT: dict[str, str] = {
    "PATH": os.environ["PATH"],
    "LC_ALL": "C.UTF-8",
    "PYTHONPATH": str(ROOT / "port" / "python"),
}

# The seconds one program may take.
TIMEOUT: int = 300

# Texts whose words may be links, of each kind, and addresses to look for.
LINKS: list[str] = [
    "links\tstep\tt0 = data; at a0, *(int32_t *)(sp + 8): 0 -> an address",
    "links\tstep\tan address -> an address -5 4194344. 268500992 zero ra pc hi é $s8",
    "links\tprogram\tbne $a0, $31, 0 [main-0x00400028]\t0x10010000 main 0x10010000.",
    "links\tprogram\t  0x10010000  0x10010000 $32 $f2 $zero $ 0x 0x100100000 __start",
    "links\tmessage\tPC=0x00400028, 10010000 80000180 $sp main 0x7fffffff.",
    *[f"locate\t{address}" for address in ("0x00400029", "10010002", "7fffeffc")],
    *[f"locate\t{address}" for address in ("80000180", "0", "ffffffff", "10008000")],
]

# After loading: look at everything, step a little, and look again; then run on, and
# end the input wherever the program waits for it.
SCRIPT: list[str] = [
    "program",
    "assembly",
    "memory\tstack",
    "memory\tdata",
    "memory\tprogram",
    *LINKS,
    *["step"] * 40,
    *LINKS,
    *["statement"] * 10,
    *LINKS,
    "memory\tstack",
    "back",
    "back",
    "forward",
    "latest",
    "input\t12 abc",
    "run\t300",
    "end_input",
    "run\t1500",
    "memory\tstack",
    "memory\tdata",
    "state",
]

# Programs for what the examples leave out: a name, the source, the commands.
CASES: dict[str, tuple[str, list[str]]] = {
    "data-labels": (
        "\t.data\none:\t.byte 1\ntwo:\t.byte 2\nthree: four:\t.asciiz \"x:\"\n\t.text\n"
        "\t.globl main\nmain:\tla $t0, two\n\tjr $ra\nend:\n",
        [
            "open\tFILE",
            *[f"locate\t100100{byte:02x}" for byte in range(6)],
            "locate\t00400028",
            "locate\t00400034",
            "step",
        ],
    ),
    "delay-slot": (
        "\t.globl main\nmain:\tli $t0, 1\n\tb over\n\tli $t1, 2\nover:\tjr $ra\n\tnop\n",
        ["set\tdelayed_branches\t1", "open\tFILE", *["step"] * 12],
    ),
    "exception": (
        "\t.globl main\nmain:\tlw $t0, 1($zero)\n\tli $t1, 0x7fffffff\n"
        "\taddi $t1, $t1, 1\n\tjr $ra\n",
        ["open\tFILE", *["step"] * 8, "set\tstartup\t1", "restart", *["step"] * 90],
    ),
    "parse-error": ("main:\tfrob $t0\n\tli $t0,\n", ["open\tFILE", "step", "program"]),
    "undefined": ("\t.globl main\nmain:\tj nowhere\n", ["open\tFILE", "step"]),
    "non-instruction": (
        "\t.globl main\nmain:\tli $t0, 0x00500000\n\tjr $t0\n",
        ["open\tFILE", *["step"] * 6],
    ),
    "input": (
        "\t.globl main\nmain:\tli $v0, 5\n\tsyscall\n\tli $v0, 12\n\tsyscall\n"
        "\tli $v0, 8\n\tla $a0, room\n\tli $a1, 5\n\tsyscall\n\tli $v0, 6\n\tsyscall\n"
        "\tli $v0, 14\n\tli $a0, 0\n\tla $a1, room\n\tli $a2, 3\n\tsyscall\n"
        "\tjr $ra\n\t.data\nroom:\t.space 16\n",
        [
            "open\tFILE",
            "run\t50",
            "input\t ",
            "input\t 42",
            "run\t50",
            "input\tlong\ter",
            "run\t50",
            "input\t1.5",
            "run\t50",
            "input\té",
            "run\t50",
            "memory\t0x10010000",
            "restart",
            "end_input",
            "run\t50",
        ],
    ),
    "breakpoint": (
        "\t.globl main\nmain:\tli $t0, 3\ntop:\taddiu $t0, $t0, -1\n\tbgt $t0, 1, top\n"
        "\tli $v0, 17\n\tli $a0, 7\n\tsyscall\n",
        [
            "open\tFILE",
            "break\t2\t3",
            *["run\t100"] * 4,
            "restart",
            "break\t2\t3",
            "run_to\t2\t5",
            "run\t9",
            "settings",
            "bogus",
            "memory\tnowhere",
            "locate\tnowhere",
            "links\tnowhere\tmain",
            "links\tstep\t",
            "links\tstep",
            "memory\tffffffc0",
        ],
    ),
    "bare": (
        "\t.globl main\nmain:\taddiu $8, $0, 1\n\tjr $31\n\tnop\n",
        ["set\tbare\t1", "set\thandler\t0", "open\tFILE\t--\ta b\té", "step", "step"],
    ),
    "no-file": ("", ["open\t/nonexistent.asm", "step", "memory\tdata", *LINKS]),
    "endless": (
        "\t.globl main\nmain:\tb main\n",
        [
            "open\tFILE",
            "statement",
            "run_to\t2\t9",
            "run\t2500",
            *["back"] * 3,
            "state",
        ],
    ),
}


def answers(program: list[str], commands: pathlib.Path) -> list[str]:
    """The lines program prints for the commands in a file.

    Args:
        program: the port's session program.
        commands: the file.

    Returns:
        list[str]: one JSON text for each command; a failure's report comes last.
    """
    result: subprocess.CompletedProcess[bytes]
    # A folder of its own, because some programs write files.
    with tempfile.TemporaryDirectory() as folder:
        try:
            result = subprocess.run(
                [*program, str(commands)],
                cwd=folder,
                env=ENVIRONMENT,
                stdin=subprocess.DEVNULL,
                capture_output=True,
                check=False,
                timeout=TIMEOUT,
            )
        except subprocess.TimeoutExpired:
            return [f"{program[0]}: no end after {TIMEOUT} seconds"]
    lines: list[str] = result.stdout.decode("utf-8", "replace").split("\n")
    if result.returncode != 0 or result.stderr:
        lines.append(f"exit {result.returncode}: {result.stderr.decode()[-600:]}")
    return lines


def first_difference(ours: object, theirs: object, path: str, name: str) -> str:
    """Where two JSON values first differ, and how.

    Args:
        ours: the Python port's.
        theirs: the other engine's.
        path: where in the answer they are.
        name: the other engine.
    """
    match ours, theirs:
        case dict(), dict() if list(ours) == list(theirs):
            for member in ours:
                if ours[member] != theirs[member]:
                    return first_difference(
                        ours[member],
                        theirs[member],
                        f"{path}.{member}",
                        name,
                    )
            return f"{path}: only the text differs"
        case list(), list() if len(ours) == len(theirs):
            for index, (one, other) in enumerate(zip(ours, theirs, strict=True)):
                if one != other:
                    return first_difference(one, other, f"{path}[{index}]", name)
            return f"{path}: only the text differs"
        case _:
            return f"{path}: python {ours!r:.300} {name} {theirs!r:.300}"


def pages_named(step: dict[str, Any]) -> set[str]:
    """The explanation pages a front end links to from one step.

    Example:
        >>> sorted(pages_named({"mnemonic": "jr", "syscall": -1,
        ...     "operands": [{"page": "reg:ra"}],
        ...     "bits": {"format": "R", "fields": [{"name": "rs"}]}}))
        ['field:rs', 'format:R', 'instr:jr', 'reg:ra']
    """
    fields: list[dict[str, Any]] = step["bits"]["fields"]
    return {
        f"instr:{step['mnemonic']}",
        *(operand["page"] for operand in step["operands"]),
        *(f"field:{field['name']}" for field in fields),
        *([f"format:{step['bits']['format']}"] if fields else []),
        *([f"syscall:{step['syscall']}"] if step["syscall"] >= 0 else []),
    }


def absent_pages(lines: list[str]) -> set[str]:
    """The pages that the steps in these answers link to and that do not exist."""
    known: set[str] = set(json.loads(PAGES.read_text()))
    return {
        page
        for line in lines
        if line.startswith("{") and (step := json.loads(line).get("step"))
        for page in pages_named(step)
        if page not in known
    }


def difference(
    commands: list[str],
    python_lines: list[str],
    lines: list[str],
    engine: str,
) -> str:
    """The first difference between two engines' answers.

    Args:
        commands: the session commands.
        python_lines: the Python port's answers.
        lines: the other engine's.
        engine: its name.

    Returns:
        str: what differs, or "" when nothing does.
    """
    for index, (one, other) in enumerate(zip(python_lines, lines, strict=False)):
        if one != other:
            command: str = commands[index] if index < len(commands) else "(the end)"
            where: str
            try:
                where = first_difference(
                    json.loads(one),
                    json.loads(other),
                    "answer",
                    engine,
                )
            except ValueError:
                where = f"python {one[:300]!r} {engine} {other[:300]!r}"
            return f"command {index + 1} {command!r}: {where}"
    if len(python_lines) != len(lines):
        return f"{len(python_lines)} answers from python, {len(lines)} from {engine}"
    return ""


def compare(
    name: str,
    commands: list[str],
    sessions: dict[str, str],
    folder: pathlib.Path,
) -> str:
    """Run commands through every engine.

    Args:
        name: what to call the case in a report.
        commands: the session commands.
        sessions: the other engines' session programs, by the engine's name.
        folder: where to put the file of commands.

    Returns:
        str: a line for each difference, or "" when there is none.
    """
    path: pathlib.Path = folder / (name.replace("/", "_") + ".commands")
    path.write_text("\n".join(commands) + "\n")
    python_lines: list[str] = answers(
        [sys.executable, "-m", "spimulator_gui.trace"],
        path,
    )
    problems: list[str] = [
        difference(commands, python_lines, answers([session], path), engine)
        for engine, session in sessions.items()
    ]
    if len(python_lines) != len(commands) + 1:
        problems.append(f"{len(python_lines) - 1} answers to {len(commands)} commands")
    absent: set[str] = absent_pages(python_lines)
    if absent:
        problems.append(f"no page for {', '.join(sorted(absent))}")
    return "\n".join(f"{name}: {problem}" for problem in problems if problem != "")


def jobs(programs: list[pathlib.Path], folder: pathlib.Path) -> dict[str, list[str]]:
    """Every case's name and commands.

    Args:
        programs: the programs to compare.
        folder: where to put the sources of CASES.

    Returns:
        dict[str, list[str]]: the commands by name.
    """
    found: dict[str, list[str]] = {
        str(path): [f"open\t{path}\t--\tone\t2", *SCRIPT] for path in programs
    }
    for name, (source, commands) in CASES.items():
        path: pathlib.Path = folder / f"{name}.asm"
        path.write_text(source)
        found[name] = [line.replace("FILE", str(path)) for line in commands]
    return found


def main(arguments: list[str]) -> int:
    """Compare every case.

    Args:
        arguments: the command line after the program's name.

    Returns:
        int: the exit status.
    """
    if not arguments:
        print(__doc__, file=sys.stderr)
        return 2
    sessions: dict[str, str] = {}
    programs: list[pathlib.Path] = []
    for argument in arguments:
        engine, separator, session = argument.partition("=")
        if separator:
            sessions[engine] = str(pathlib.Path(session).resolve())
        else:
            programs.append(pathlib.Path(argument).resolve())
    programs = programs or sorted(EXAMPLES.rglob("*.asm"))
    with tempfile.TemporaryDirectory() as name:
        folder: pathlib.Path = pathlib.Path(name)
        cases: dict[str, list[str]] = jobs(programs, folder)
        with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
            reports: list[str] = list(
                pool.map(
                    lambda item: compare(item[0], item[1], sessions, folder),
                    cases.items(),
                ),
            )
    different: list[str] = [report for report in reports if report != ""]
    print("\n".join(different))
    print(
        f"sessions: {len(cases)} compared in python, {', '.join(sessions)}; "
        f"{len(different)} differ",
    )
    return 1 if different else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
