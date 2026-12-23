"""List the C constructs the example programs use, from clang's syntax tree.

For every ``examples/src/**/*.c`` file, dumps the syntax tree with clang and
records each construct whose assembly counterpart differs in form, with its
line. Only code written in the file itself counts, not what an included header
holds. Prints one tab-separated row per occurrence (construct, file, line, the
source line), or with ``--summary`` a count of occurrences and files for each
construct.

Usage: python3 survey_constructs.py [--summary]    (from anywhere; needs clang)
"""

import collections
import concurrent.futures
import json
import pathlib
import subprocess
import sys
from typing import Any

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
SOURCES: pathlib.Path = ROOT / "examples" / "src"
INCLUDES: list[str] = [
    f"-I{SOURCES / folder}"
    for folder in (".", "lib/libctype", "lib/libstdlib", "lib/libstr")
]

type Node = dict[str, Any]
type Row = tuple[str, str, int, str]

ASSIGNMENTS: frozenset[str] = frozenset(
    {"=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>="},
)
# Casts and parentheses, which do not change what an expression is.
WRAPPERS: frozenset[str] = frozenset(
    {"ImplicitCastExpr", "ParenExpr", "CStyleCastExpr", "ConstantExpr"},
)


def is_assignment(node: Node) -> bool:
    """Say whether node assigns: ``=``, ``+=``, ``++`` or ``--``."""
    match node.get("kind"):
        case "BinaryOperator" | "CompoundAssignOperator":
            return node.get("opcode") in ASSIGNMENTS
        case "UnaryOperator":
            return node.get("opcode") in {"++", "--"}
        case _:
            return False


def constructs_of(node: Node, parents: list[Node]) -> list[str]:
    """Name the constructs node is an instance of; parents is outermost first."""
    kind: str = node.get("kind", "")
    around: list[Node] = [p for p in parents if p.get("kind") not in WRAPPERS]
    parent: Node = around[-1] if around else {}
    in_function: bool = any(p.get("kind") == "FunctionDecl" for p in parents)
    names: list[str] = []
    match kind:
        case "VarDecl":
            initial: bool = "init" in node
            if in_function and node.get("storageClass") == "static":
                names.append("static local")
            elif in_function and initial:
                names.append("local initialized where it is declared")
            if in_function and "[" in node["type"]["qualType"]:
                names.append("local array")
            if not in_function and node.get("storageClass") == "static":
                names.append("static at file scope")
        case "StringLiteral":
            if parent.get("kind") == "VarDecl":
                array: bool = "[" in parent["type"]["qualType"]
                names.append(
                    "string literal naming a char array"
                    if array and "*" not in parent["type"]["qualType"]
                    else "string literal behind a pointer variable",
                )
            elif parent.get("kind") == "InitListExpr":
                names.append("string literal in an array of pointers")
            elif parent.get("kind") != "PredefinedExpr":
                names.append("string literal in an expression")
        case "SwitchStmt":
            names.append("switch")
        case "ConditionalOperator":
            names.append("?:")
        case "DoStmt":
            names.append("do while")
        case "ContinueStmt":
            names.append("continue")
        case "UnaryExprOrTypeTraitExpr":
            names.append("sizeof")
        case "BinaryOperator" if node.get("opcode") in {"&&", "||"}:
            names.append("&& or ||")
        case "BinaryOperator" if node.get("opcode") == ",":
            names.append("comma operator")
        case "InitListExpr":
            names.append("braced initializer")
        case "RecordDecl":
            names.append("struct or union")
        case "EnumDecl":
            names.append("enum")
        case "TypedefDecl":
            names.append("typedef")
        case "CallExpr":
            if parent.get("kind") == "CallExpr":
                names.append("call as an argument of a call")
        case _:
            pass
    if is_assignment(node) and parent.get("kind") not in {
        "CompoundStmt",
        "ForStmt",
        "IfStmt",
        "WhileStmt",
        "DoStmt",
        "CaseStmt",
        "DefaultStmt",
        "LabelStmt",
        "BinaryOperator",
        "",
    }:
        names.append("value of an assignment or ++ used")
    elif is_assignment(node) and parent.get("kind") == "BinaryOperator":
        names.append(
            "chained assignment"
            if is_assignment(parent)
            else "value of an assignment or ++ used",
        )
    elif is_assignment(node) and parent.get("kind") in {"IfStmt", "WhileStmt"}:
        if parent["inner"][0].get("id") in {
            p.get("id") for p in [*parents[parents.index(parent) + 1 :], node]
        }:
            names.append("value of an assignment or ++ used")
    return names


def survey(path: pathlib.Path) -> list[Row]:
    """The rows of one source file."""
    dumped: subprocess.CompletedProcess[str] = subprocess.run(
        [
            "clang",
            "-std=gnu23",
            "-fsyntax-only",
            "-Xclang",
            "-ast-dump=json",
            *INCLUDES,
            str(path),
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if dumped.returncode != 0:
        sys.exit(f"clang cannot parse {path}:\n{dumped.stderr}")
    lines: list[str] = path.read_text().splitlines()
    rows: list[Row] = []
    # clang names a file and a line only where they change from the last
    # location it printed, so the walk carries both along.
    current: dict[str, Any] = {"file": "", "line": 0}

    def locate(location: Node) -> tuple[str, int]:
        """The file and line of a location, updating the carried ones."""
        spot: Node = location
        for key in ("spellingLoc", "expansionLoc"):
            if key in location:
                spot = location[key]
                current["file"] = spot.get("file", current["file"])
                current["line"] = spot.get("line", current["line"])
        current["file"] = spot.get("file", current["file"])
        current["line"] = spot.get("line", current["line"])
        return current["file"], current["line"]

    def walk(node: Node, parents: list[Node]) -> None:
        """Record node and everything under it."""
        place: tuple[str, int] = (current["file"], current["line"])
        if "loc" in node:
            place = locate(node["loc"])
        if "range" in node:
            begin: tuple[str, int] = locate(node["range"]["begin"])
            if not node.get("loc"):
                place = begin
            locate(node["range"]["end"])
        if place[0] == str(path) and not node.get("isImplicit"):
            for name in constructs_of(node, parents):
                rows.append(
                    (
                        name,
                        str(path.relative_to(SOURCES)),
                        place[1],
                        lines[place[1] - 1].strip(),
                    ),
                )
        for child in node.get("inner", []):
            walk(child, [*parents, node])

    walk(json.loads(dumped.stdout), [])
    return rows


def main() -> int:
    """Survey every file, and print the rows or the summary."""
    paths: list[pathlib.Path] = sorted(SOURCES.rglob("*.c"))
    rows: list[Row] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        for found in pool.map(survey, paths):
            rows.extend(found)
    if "--summary" in sys.argv[1:]:
        occurrences: collections.Counter[str] = collections.Counter(r[0] for r in rows)
        files: dict[str, set[str]] = collections.defaultdict(set)
        for name, file, _, _ in rows:
            files[name].add(file)
        for name, count in occurrences.most_common():
            print(f"{count}\t{len(files[name])}\t{name}")
        print(f"{len(paths)} files read")
    else:
        for name, file, line, text in rows:
            print(f"{name}\t{file}\t{line}\t{text}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
