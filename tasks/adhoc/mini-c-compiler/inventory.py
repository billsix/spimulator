#!/usr/bin/env python3
"""Count the C constructs each teaching demo uses, from clang's JSON AST.

The mini C compiler (tasks/mini-c-compiler.md) only has to accept what the
example programs use.  This walks the AST clang builds for every teaching demo
(each examples/src .c with a BUILD AND RUN block) and counts, per construct,
the uses and the files, counting only nodes that come from the demo itself,
not from io.h, os.h or crt0.h.  The result is a Markdown report on stdout.

Usage, in the project container, from the repository root:
    python3 tasks/adhoc/mini-c-compiler/inventory.py > OUT.md
"""

import collections
import json
import pathlib
import re
import subprocess
import sys

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
SRC: pathlib.Path = ROOT / "examples" / "src"
MARK: str = "BUILD AND RUN"

# The statement kinds: a node whose parent is one of these, or a for's
# increment, is in statement position.
STATEMENT_PARENTS: frozenset[str] = frozenset(
    {"CompoundStmt", "IfStmt", "WhileStmt", "DoStmt", "LabelStmt"},
)


class Census:
    """Counts of constructs, and the files each was seen in.

    Attributes:
        counts: Uses per construct.
        files: The demos each construct appears in.
    """

    def __init__(self) -> None:
        """Start with nothing counted."""
        self.counts: collections.Counter[str] = collections.Counter()
        self.files: dict[str, set[str]] = collections.defaultdict(set)

    def add(self, construct: str, demo: str) -> None:
        """Count one use of CONSTRUCT in DEMO."""
        self.counts[construct] += 1
        self.files[construct].add(demo)


def locations(node: dict[str, object]) -> list[dict[str, object]]:
    """The source locations of NODE, in the order clang printed them.

    A macro location has a spelling and an expansion part; `includedFrom`
    names the including file, not this one, and is skipped.

    Args:
        node: The AST node.

    Returns:
        Each location dict that may carry a `file` key.
    """
    found: list[dict[str, object]] = []
    loc: dict[str, object] = node.get("loc", {})  # type: ignore[assignment]
    span: dict[str, object] = node.get("range", {})  # type: ignore[assignment]
    for place in (loc, span.get("begin", {}), span.get("end", {})):
        place_dict: dict[str, object] = place  # type: ignore[assignment]
        for part in ("spellingLoc", "expansionLoc"):
            if part in place_dict:
                found.append(place_dict[part])  # type: ignore[arg-type]
        found.append(place_dict)
    return found


def walk(
    node: dict[str, object],
    parent: dict[str, object] | None,
    state: dict[str, object],
    census: Census,
) -> None:
    """Visit NODE and its children in order, counting the demo's constructs.

    clang's JSON names a location's file only when it differs from the
    previous location printed, so the current file is carried in STATE.

    Args:
        node: The AST node.
        parent: Its parent node, or None at the top.
        state: `file` (the current file), `demo` (the demo's path),
            `function` (the enclosing function body, or None).
        census: Where the counts go.
    """
    for place in locations(node):
        if "file" in place:
            state["file"] = str(place["file"])
    ours: bool = state["file"] == state["demo"]
    kind: str = str(node.get("kind", ""))
    demo: str = str(state["name"])
    parent_kind: str = str(parent.get("kind", "")) if parent else ""
    if ours:
        classify(node, kind, parent, parent_kind, state, demo, census)
    previous_function: object = state.get("function")
    if kind == "FunctionDecl":
        state["function"] = node
        state["body_seen_statement"] = False
    children: list[dict[str, object]] = node.get("inner", [])  # type: ignore[assignment]
    for child in children:
        walk(child, node, state, census)
    if kind == "FunctionDecl":
        state["function"] = previous_function


def classify(
    node: dict[str, object],
    kind: str,
    parent: dict[str, object] | None,
    parent_kind: str,
    state: dict[str, object],
    demo: str,
    census: Census,
) -> None:
    """Count the constructs NODE is an instance of.

    Args:
        node: The AST node (from the demo's own file).
        kind: Its kind.
        parent: Its parent node.
        parent_kind: The parent's kind.
        state: The walk's state (see walk).
        demo: The demo's name, for the file lists.
        census: Where the counts go.
    """
    type_name: str = str(dict(node.get("type", {})).get("qualType", ""))  # type: ignore[arg-type]
    match kind:
        case "SwitchStmt" | "GotoStmt" | "DoStmt" | "BreakStmt" | "ContinueStmt":
            census.add(kind, demo)
        case "ConditionalOperator":
            census.add("?: (ternary)", demo)
        case "CompoundAssignOperator":
            census.add(f"compound assignment {node.get('opcode')}", demo)
        case "UnaryOperator":
            opcode: str = str(node.get("opcode"))
            if opcode in ("++", "--"):
                inner: list[dict[str, object]] = (
                    parent.get("inner", []) if parent else []
                )  # type: ignore[assignment]
                is_for_step: bool = (
                    parent_kind == "ForStmt" and len(inner) > 0 and inner[-2] is node
                )
                where: str = (
                    "statement"
                    if parent_kind in STATEMENT_PARENTS or is_for_step
                    else "expression"
                )
                census.add(f"{opcode} in {where} position", demo)
            else:
                census.add(f"unary {opcode}", demo)
        case "BinaryOperator":
            opcode = str(node.get("opcode"))
            census.add(f"binary {opcode}", demo)
            if opcode == "=" and parent_kind not in STATEMENT_PARENTS | {"ForStmt"}:
                census.add("= used as a value", demo)
        case "CStyleCastExpr":
            census.add(f"cast to {type_name}", demo)
        case "UnaryExprOrTypeTraitExpr":
            census.add(f"{node.get('name')}", demo)
        case "RecordDecl" | "EnumDecl" | "TypedefDecl":
            census.add(kind, demo)
        case "FloatingLiteral":
            census.add("floating literal", demo)
        case "InitListExpr":
            census.add("initializer list", demo)
        case "StringLiteral":
            census.add("string literal", demo)
        case "CharacterLiteral":
            census.add("character literal", demo)
        case "ArraySubscriptExpr":
            census.add("a[i]", demo)
        case "CallExpr":
            callee: re.Match[str] | None = re.search(
                r"'kind': 'FunctionDecl', 'name': '(\w+)'",
                str(node.get("inner", [""])[0]),  # type: ignore[index]
            )
            if callee is None:
                census.add("call through a pointer", demo)
        case "FunctionDecl":
            if "inner" in node:
                census.add("function definition", demo)
                params: int = sum(
                    1
                    for child in node["inner"]  # type: ignore[union-attr]
                    if child.get("kind") == "ParmVarDecl"
                )
                census.add(f"function with {params} parameters", demo)
            if node.get("storageClass") == "static":
                census.add("static function", demo)
        case "VarDecl":
            local: bool = state.get("function") is not None
            scope: str = "local" if local else "file-scope"
            storage: str = str(node.get("storageClass", ""))
            if storage:
                census.add(f"{storage} {scope} variable", demo)
            census.add(f"{scope} variable of type {type_name}", demo)
            if "init" in node:
                census.add(f"{scope} variable with initializer", demo)
            if "(*)" in type_name:
                census.add("function pointer variable", demo)
        case "ParmVarDecl":
            census.add(f"parameter of type {type_name}", demo)
            if "(*)" in type_name:
                census.add("function pointer parameter", demo)
        case "DeclStmt":
            declarators: int = len(node.get("inner", []))  # type: ignore[arg-type]
            if declarators > 1:
                census.add("several declarators in one declaration", demo)
            if parent_kind == "ForStmt":
                census.add("declaration in a for", demo)
            elif parent is not state.get("body"):
                census.add("declaration in a nested block", demo)
            elif state.get("body_seen_statement"):
                census.add("declaration after a statement", demo)
        case "GCCAsmStmt":
            census.add("inline asm", demo)
        case _:
            pass
    if parent is not None and parent is state.get("body") and kind not in ("DeclStmt",):
        state["body_seen_statement"] = True
    if kind == "CompoundStmt" and parent_kind == "FunctionDecl":
        state["body"] = node
        state["body_seen_statement"] = False


def demos() -> list[pathlib.Path]:
    """Every teaching demo: an examples/src .c with a BUILD AND RUN block."""
    return sorted(
        path for path in SRC.rglob("*.c") if MARK in path.read_text(errors="replace")
    )


def main() -> int:
    """Print the report.

    Returns:
        The exit status.
    """
    census: Census = Census()
    for demo in demos():
        dump: subprocess.CompletedProcess[str] = subprocess.run(
            [
                "clang",
                "-std=gnu23",
                f"-I{SRC}",
                f"-I{SRC / 'lib' / 'libctype'}",
                f"-I{SRC / 'lib' / 'libstdlib'}",
                f"-I{SRC / 'lib' / 'libstr'}",
                "-fsyntax-only",
                "-Xclang",
                "-ast-dump=json",
                str(demo),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        tree: dict[str, object] = json.loads(dump.stdout)
        state: dict[str, object] = {
            "file": "",
            "demo": str(demo),
            "name": demo.relative_to(SRC).as_posix(),
            "function": None,
        }
        walk(tree, None, state, census)
    print(f"# Construct inventory of the {len(demos())} teaching demos\n")
    print("| Construct | Uses | Files | Which files (up to 6) |")
    print("| -- | --: | --: | -- |")
    for construct in sorted(census.counts):
        files: list[str] = sorted(census.files[construct])
        shown: str = ", ".join(pathlib.Path(name).stem for name in files[:6])
        more: str = f", … +{len(files) - 6}" if len(files) > 6 else ""
        print(
            f"| {construct} | {census.counts[construct]} | {len(files)} | "
            f"{shown}{more} |",
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
