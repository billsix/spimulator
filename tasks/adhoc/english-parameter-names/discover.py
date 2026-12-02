#!/usr/bin/env python3
"""List every function parameter name in the repo's C, from clang's AST.

Runs ``clang -Xclang -ast-dump=json -fsyntax-only`` for each entry of a meson
``compile_commands.json`` and prints one tab-separated line per parameter
declared in a repo file: ``file  line  function  parameter``.  Parameters in
an ``#if`` branch the host does not compile (the other architectures in
``examples/src/os.h``) are not seen; ``os.h`` is scanned separately by the
rename step.

Usage::

    python3 tasks/adhoc/english-parameter-names/discover.py BUILDDIR > data/parameters.tsv
"""

import json
import pathlib
import shlex
import subprocess
import sys

REPO: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]


def parameters(
    node: dict[str, object],
    state: list[str],
    function: str,
    found: set[tuple[str, int, str, str]],
) -> None:
    """Collect ``ParmVarDecl`` names under ``node`` into ``found``.

    Args:
        node: A clang JSON AST node.
        state: The compile directory, then the resolved file of the most recent
            location seen in traversal order (clang omits a file equal to the
            previous one).
        function: The name of the enclosing ``FunctionDecl``.
        found: The set the ``(file, line, function, parameter)`` tuples go into.
    """
    location: object = node.get("loc", {})
    line: int = 0
    if isinstance(location, dict):
        spelling: object = location.get("spellingLoc", location)
        if isinstance(spelling, dict):
            if "file" in spelling:
                state[1] = str(
                    (pathlib.Path(state[0]) / str(spelling["file"])).resolve()
                )
            line = int(spelling.get("line", 0) or 0)
    file: str = state[1]
    match node.get("kind"):
        case "FunctionDecl":
            function = str(node.get("name", function))
        case "ParmVarDecl":
            name: object = node.get("name")
            if name and pathlib.Path(file).is_relative_to(REPO):
                found.add(
                    (
                        str(pathlib.Path(file).relative_to(REPO)),
                        line,
                        function,
                        str(name),
                    )
                )
        case _:
            pass
    children: object = node.get("inner", [])
    if isinstance(children, list):
        for child in children:
            parameters(child, state, function, found)


if __name__ == "__main__":
    build: pathlib.Path = pathlib.Path(sys.argv[1]).resolve()
    entries: list[dict[str, str]] = json.loads(
        (build / "compile_commands.json").read_text()
    )
    found: set[tuple[str, int, str, str]] = set()
    for entry in entries:
        words: list[str] = shlex.split(entry["command"])
        flags: list[str] = [
            w for w in words[1:] if w.startswith(("-I", "-D", "-std", "-include"))
        ]
        if words[0].endswith("ccache"):
            flags = [
                w for w in words[2:] if w.startswith(("-I", "-D", "-std", "-include"))
            ]
        result: subprocess.CompletedProcess[str] = subprocess.run(
            [
                "clang",
                "-fsyntax-only",
                "-Xclang",
                "-ast-dump=json",
                *flags,
                entry["file"],
            ],
            cwd=entry["directory"],
            capture_output=True,
            text=True,
            check=False,
        )
        if result.stdout:
            parameters(
                json.loads(result.stdout),
                [
                    entry["directory"],
                    str((pathlib.Path(entry["directory"]) / entry["file"]).resolve()),
                ],
                "",
                found,
            )
    for file, line, function, name in sorted(found):
        print(f"{file}\t{line}\t{function}\t{name}")
