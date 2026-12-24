#!/usr/bin/env python3
"""Check spimcc, the mini C compiler, on every demo under examples/src.

For each demo, its C is compiled with spimcc and the result is run in place of
the hand-written assembly, by the `spimulator` command the demo's own header
documents (BUILD AND RUN), with that command's arguments and input.  The two
runs must give the same stdout, the same exit status and the same files.  A
routine the C calls and the hand-written assembly does not load (print_uint,
strlen) comes from the shared .asm file that defines it.

The demos in REFUSED are outside SpimC on purpose
(tasks/reference/spimc-subset.md): spimcc must refuse each with an error that
names a line.  A demo is in one list or the other, so a new demo is checked
without a change here.  spimcc must also accept its own source, and the commands in
its header (BUILD) must work as written.

With --by-hand, spimcc.asm, the compiler translated to MIPS by hand, runs under
spimulator on every demo too, and must print what SPIMCC prints, errors included, and
exit with the same status.  Only the native build of spimcc.c writes the same text.

With --self-host, spimcc.c is compiled on spimulator as well: by spimcc.asm, and by
the assembly spimcc writes for it.  Each must write the native spimcc's assembly.
That takes a few minutes, so the meson test leaves it out.

Usage:
    test_spimcc.py SPIMULATOR SPIMCC [--by-hand] [--self-host]

Exit status: 0 if every case passes, 1 otherwise.
"""

import argparse
import concurrent.futures
import itertools
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

SRC: pathlib.Path = pathlib.Path(__file__).resolve().parents[2]
TIMEOUT_SECONDS: int = 60
# The compiler translated to MIPS by hand.
BY_HAND: pathlib.Path = SRC / "lang/spimcc/spimcc.asm"

DOUBLE: str = "uses double"
REFUSED: dict[str, str] = {
    "intro/increment-ints/increment-ints.c": "its lesson is ++a and b++ as values",
    "algorithms/rpn/rpn-3-float.c": DOUBLE,
    "algorithms/rpn/rpn.c": DOUBLE,
    "algorithms/rpn/rpn-eval.c": DOUBLE,
    "algorithms/rpn/rpn-eval-test.c": DOUBLE,
    "lang/calc/calc-6-float.c": DOUBLE,
    "lang/calc/calc-sdt.c": DOUBLE,
    "lang/calc/calc-tree.c": DOUBLE,
    "lang/calc/calc-eval.c": DOUBLE,
    "lang/calc/calc-eval-test.c": DOUBLE,
    "lib/libstdlib-demo/bsearch-demo.c": "calls a function with five arguments",
}

# Demos whose first assembly version differs from the C on purpose, and the
# version that matches it (DIFFERS_ON_PURPOSE in tools/check_example_commands.py
# says why).
MATCHING_VERSION: dict[str, str] = {
    "extras/subrountines/subrountines.c": "subrountines-2.asm",
}

# Demos no assembly version of which matches the C, on purpose, and the test
# program that has none.  The compiled
# demo is compared with the native build instead.
COMPARED_WITH_NATIVE: tuple[str, ...] = (
    "lang/spimcc/expressions.c",
    "recursion/get-char-from-user/get-char-from-user.c",
    "extras/testStringsForEquality/testStringsForEquality.c",
)

# Demos that print nothing and write no file; only their exit status is compared.
SILENT: tuple[str, ...] = ("exit",)

# The shared assembly a compiled demo may call into.
SHARED: tuple[str, ...] = (
    "string-to-int.asm",
    "print-uint.asm",
    "lib/libstr/libstr.asm",
    "lib/libctype/libctype.asm",
    "lib/libstdlib/libstdlib.asm",
)

# A label at the start of a line: a name, then a colon.
LABEL: re.Pattern[str] = re.compile(r"^(\w+):", re.MULTILINE)
# A call: jal, blanks, then the routine's name.
CALL: re.Pattern[str] = re.compile(r"^\s+jal (\w+)", re.MULTILINE)


def documented_commands(demo: pathlib.Path) -> list[str]:
    """The command lines of a demo's BUILD AND RUN block, in order.

    Args:
        demo: The demo's C file.

    Returns:
        The native build, the native run, then the simulator runs.
    """
    prefix: str = " *     $ "
    text: str = demo.read_text()
    start: int = text.index("/* BUILD AND RUN")
    return [
        line.removeprefix(prefix)
        for line in text[start : text.index("*/", start)].splitlines()
        if line.startswith(prefix)
    ]


def documented_run(demo: pathlib.Path) -> tuple[str, str]:
    """The documented spimulator command of a demo, and the .asm it runs.

    Args:
        demo: The demo's C file.

    Returns:
        The command line, and the name of the demo's own assembly file in it.

    Raises:
        ValueError: If the header documents no such command.
    """
    wanted: str = MATCHING_VERSION.get(demo.relative_to(SRC).as_posix(), "")
    for command in documented_commands(demo):
        if "spimulator -f " in command and wanted in command:
            own: list[str] = [
                word
                for word in command.split()
                if word.endswith(".asm") and "/" not in word
            ]
            return command, own[0]
    raise ValueError("its header documents no spimulator command")


def missing_libraries(compiled: str, command: str) -> list[str]:
    """The shared .asm files that compiled code calls and command does not load.

    Args:
        compiled: The assembly spimcc wrote.
        command: The documented command, which names the files already loaded.

    Returns:
        Paths under examples/src, in SHARED's order, with the files those
        files call in turn.
    """
    labels: dict[str, set[str]] = {
        name: set(LABEL.findall((SRC / name).read_text())) for name in SHARED
    }
    loaded: list[str] = [n for n in SHARED if pathlib.Path(n).name in command]
    added: list[str] = []
    calls: set[str] = set(CALL.findall(compiled)) - set(LABEL.findall(compiled))
    while True:
        known: set[str] = set().union(*(labels[n] for n in loaded + added))
        needed: list[str] = [
            n for n in SHARED if n not in loaded + added and labels[n] & (calls - known)
        ]
        if not needed:
            return [n for n in SHARED if n in added]
        added.append(needed[0])
        calls |= set(CALL.findall((SRC / needed[0]).read_text()))


def outcome(
    command: str,
    demo: pathlib.Path,
    env: dict[str, str],
    compiled: tuple[str, str] | None,
) -> tuple[bytes, int, dict[str, bytes]]:
    """Run a demo's command in a fresh copy of its folder.

    Args:
        command: The shell command.
        demo: The demo's C file.
        env: The environment, whose PATH finds `spimulator`.
        compiled: An assembly file's name and text to put in the folder, or None.

    Returns:
        Its stdout, its exit status, and the files it created or changed.
    """
    with tempfile.TemporaryDirectory() as tmp:
        tree: pathlib.Path = pathlib.Path(tmp) / "src"
        folder: pathlib.Path = tree / demo.parent.relative_to(SRC)
        shutil.copytree(demo.parent, folder)
        sources: list[pathlib.Path] = [*SRC.glob("*.[ch]"), *SRC.glob("lib/*/*.[ch]")]
        for name in (*SHARED, *(p.relative_to(SRC) for p in sources)):
            target: pathlib.Path = tree / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(SRC / name, target)
        if compiled is not None:
            (folder / compiled[0]).write_text(compiled[1])
        before: dict[str, bytes] = {
            p.name: p.read_bytes() for p in folder.iterdir() if p.is_file()
        }
        ran: subprocess.CompletedProcess[bytes] = subprocess.run(
            ["bash", "-c", command],
            cwd=folder,
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            timeout=TIMEOUT_SECONDS,
            check=False,
        )
        after: dict[str, bytes] = {
            p.name: p.read_bytes()
            for p in folder.iterdir()
            if p.is_file() and before.get(p.name) != p.read_bytes()
        }
        return ran.stdout, ran.returncode, after


def compile_c(spimcc: pathlib.Path, source: pathlib.Path) -> tuple[int, str]:
    """Run spimcc on a C file.

    Args:
        spimcc: The compiler.
        source: The C file.

    Returns:
        Its exit status, and its stdout (the assembly, or the error).
    """
    with source.open("rb") as stdin:
        ran: subprocess.CompletedProcess[bytes] = subprocess.run(
            [spimcc],
            stdin=stdin,
            capture_output=True,
            timeout=TIMEOUT_SECONDS,
            check=False,
        )
    return ran.returncode, ran.stdout.decode(errors="replace")


def compile_on_spim(
    spimulator: pathlib.Path,
    program: pathlib.Path,
    source: pathlib.Path,
) -> tuple[int, str]:
    """Run a compiler written in assembly on a C file.

    Args:
        spimulator: The simulator.
        program: The compiler's assembly, which calls libstr's routines.
        source: The C file.

    Returns:
        Its exit status, and its stdout (the assembly, or the error).
    """
    # spimcc's arrays need more than spim's default 1 MB data segment.
    flags: list[str] = ["-quiet", "-ldata", "8000000"]
    library: pathlib.Path = SRC / "lib/libstr/libstr.asm"
    with source.open("rb") as stdin:
        ran: subprocess.CompletedProcess[bytes] = subprocess.run(
            [spimulator, *flags, "-f", str(library), "-f", str(program)],
            stdin=stdin,
            capture_output=True,
            check=False,
        )
    return ran.returncode, ran.stdout.decode(errors="replace")


def check_by_hand(
    demo: pathlib.Path,
    spimulator: pathlib.Path,
    spimcc: pathlib.Path,
) -> str | None:
    """Compare spimcc.asm with the native spimcc on one C file.

    Args:
        demo: The C file.
        spimulator: The simulator.
        spimcc: The native compiler.

    Returns:
        None if they agree, else the first line on which they do not.
    """
    want: tuple[int, str] = compile_c(spimcc, demo)
    got: tuple[int, str] = compile_on_spim(spimulator, BY_HAND, demo)
    if got == want:
        return None
    for expected, actual in itertools.zip_longest(
        want[1].splitlines(),
        got[1].splitlines(),
    ):
        if expected != actual:
            return (
                f"spimcc.asm differs from spimcc\n  expected: {expected!r}\n"
                f"  got:      {actual!r}"
            )
    return f"spimcc.asm exits with status {got[0]}, not {want[0]}"


def check(demo: pathlib.Path, spimcc: pathlib.Path, env: dict[str, str]) -> str | None:
    """Check one demo.

    Args:
        demo: The demo's C file.
        spimcc: The compiler.
        env: The environment, whose PATH finds `spimulator`.

    Returns:
        None if it passes, else what went wrong.
    """
    status: int
    text: str
    status, text = compile_c(spimcc, demo)
    if demo.relative_to(SRC).as_posix() in REFUSED:
        if status == 1 and re.match(r"spimcc: line [1-9][0-9]*: ", text):
            return None
        return f"expected an error naming a line and status 1, got status {status}"
    if status != 0:
        return text.strip()
    native: bool = demo.relative_to(SRC).as_posix() in COMPARED_WITH_NATIVE
    command: str
    own: str
    if native:
        commands: list[str] = documented_commands(demo)
        own = "the native build"
        command = f"{commands[0]} && {{ {commands[1]}; }}"
        # Its own input, if any, comes from the native run's pipe.
        feed: str = commands[1].rpartition("|")[0]
        replaced: str = f"{feed + '| ' if feed else ''}spimulator -f compiled.asm"
    else:
        command, own = documented_run(demo)
        replaced = command.replace(f"-f {own}", "-f compiled.asm")
    up: str = "../" * len(demo.parent.relative_to(SRC).parts)
    libraries: str = "".join(f"-f {up}{n} " for n in missing_libraries(text, replaced))
    replaced = replaced.replace("-f compiled.asm", f"{libraries}-f compiled.asm")
    by_hand: tuple[bytes, int, dict[str, bytes]] = outcome(command, demo, env, None)
    if native:
        by_hand[2].pop(demo.stem, None)  # the program just built
    by_spimcc: tuple[bytes, int, dict[str, bytes]] = outcome(
        replaced,
        demo,
        env,
        ("compiled.asm", text),
    )
    if not by_hand[0] and not by_hand[2] and demo.stem not in SILENT:
        return f"{own} printed nothing, so there is nothing to compare: {command}"
    if by_hand == by_spimcc:
        return None
    return (
        f"differs from {own}\n  {command}\n"
        f"  expected:     status {by_hand[1]}, files {sorted(by_hand[2])}, "
        f"stdout {by_hand[0][:300]!r}\n"
        f"  compiled:     status {by_spimcc[1]}, files {sorted(by_spimcc[2])}, "
        f"stdout {by_spimcc[0][:300]!r}"
    )


def self_host(spimulator: pathlib.Path, spimcc: pathlib.Path) -> str | None:
    """Compile spimcc with itself, on spimulator.

    Args:
        spimulator: The simulator.
        spimcc: The native compiler.

    Returns:
        None if the simulated compiler writes the native one's assembly, else
        what went wrong.
    """
    source: pathlib.Path = SRC / "lang/spimcc/spimcc.c"
    stage1: str = compile_c(spimcc, source)[1]
    with tempfile.TemporaryDirectory() as tmp:
        program: pathlib.Path = pathlib.Path(tmp) / "stage1.asm"
        program.write_text(stage1)
        if compile_on_spim(spimulator, program, source) == (0, stage1):
            return None
    return "the assembly spimcc writes on spim differs from the native one's"


def header_commands(spimulator: pathlib.Path) -> str | None:
    """Run the commands under BUILD in spimcc.c's header, in a copy of the tree.

    Args:
        spimulator: The simulator, which must be called `spimulator`.

    Returns:
        None if they build spimcc and run the demo it compiles, else what went wrong.
    """
    prefix: str = " *            "
    source: str = (SRC / "lang/spimcc/spimcc.c").read_text()
    start: int = source.index(" *          BUILD (native")
    block: str = source[start : source.index("examples/src/lang/spimcc/test", start)]
    commands: str = "\n".join(
        line.removeprefix(prefix).removeprefix("$ ")
        for line in block.splitlines()
        if line.startswith(prefix)
    )
    with tempfile.TemporaryDirectory() as tmp:
        tree: pathlib.Path = pathlib.Path(tmp) / "src"
        shutil.copytree(SRC, tree, ignore=shutil.ignore_patterns("bin*", "*.o"))
        ran: subprocess.CompletedProcess[str] = subprocess.run(
            ["bash", "-e", "-c", commands],
            cwd=tree / "lang/spimcc",
            env={**os.environ, "PATH": f"{spimulator.parent}:{os.environ['PATH']}"},
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=TIMEOUT_SECONDS,
            check=False,
        )
    if ran.returncode == 0 and "hello world" in ran.stdout:
        return None
    return f"status {ran.returncode}: {(ran.stdout + ran.stderr).strip()}"


def main() -> int:
    """Run every check and print one line for each.

    Returns:
        The exit status.
    """
    parser: argparse.ArgumentParser = argparse.ArgumentParser(
        description=__doc__.splitlines()[0],
    )
    parser.add_argument("spimulator", type=pathlib.Path)
    parser.add_argument("spimcc", type=pathlib.Path)
    parser.add_argument("--by-hand", action="store_true")
    parser.add_argument("--self-host", action="store_true")
    args: argparse.Namespace = parser.parse_args()
    spimulator: pathlib.Path = args.spimulator.resolve()
    spimcc: pathlib.Path = args.spimcc.resolve()

    demos: list[pathlib.Path] = sorted(
        path for path in SRC.rglob("*.c") if "/* BUILD AND RUN" in path.read_text()
    )
    results: dict[str, str | None] = {}
    with tempfile.TemporaryDirectory() as tmp:
        (pathlib.Path(tmp) / "spimulator").symlink_to(spimulator)
        env: dict[str, str] = dict(os.environ)
        env["PATH"] = f"{tmp}{os.pathsep}{env.get('PATH', '')}"
        with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
            for demo, problem in zip(
                demos,
                pool.map(lambda d: check(d, spimcc, env), demos),
                strict=True,
            ):
                results[demo.relative_to(SRC).as_posix()] = problem
            by_hand: list[pathlib.Path] = demos if args.by_hand else []
            for demo, problem in zip(
                by_hand,
                pool.map(lambda d: check_by_hand(d, spimulator, spimcc), by_hand),
                strict=True,
            ):
                results[f"spimcc.asm on {demo.relative_to(SRC).as_posix()}"] = problem
    for name in REFUSED.keys() - results.keys():
        results[name] = "is in REFUSED but is not a demo"
    status: int
    text: str
    status, text = compile_c(spimcc, SRC / "lang/spimcc/spimcc.c")
    results["spimcc accepts spimcc.c"] = None if status == 0 else text.strip()
    results["the commands in spimcc.c's header"] = header_commands(spimulator)
    if args.self_host:
        results["spimcc.asm on lang/spimcc/spimcc.c"] = check_by_hand(
            SRC / "lang/spimcc/spimcc.c",
            spimulator,
            spimcc,
        )
        results["spimcc compiled by itself"] = self_host(spimulator, spimcc)
    for name, problem in results.items():
        note: str = f" (refused: {REFUSED[name]})" if name in REFUSED else ""
        print(f"FAIL: {name}: {problem}" if problem else f"PASS: {name}{note}")
    failed: int = sum(1 for problem in results.values() if problem)
    print(f"{len(results) - failed}/{len(results)} pass")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
