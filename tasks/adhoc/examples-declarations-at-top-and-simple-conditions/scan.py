"""List late declarations and compound conditions in the teaching C under examples/src.

The examples' teaching style (tasks/reference/example-c-teaching-style.md) wants every
local declared in one block at the top of its function, and every if/while/for/do test
to be one comparison or one ``&&``/``||`` of two values. This walks clang's JSON AST of
each tracked ``examples/src/**/*.c`` file, compiled with the flags meson records in
``builddir/compile_commands.json``, and prints one line per finding::

    path:line: late-declaration in main: i (in a for initializer)
    path:line: compound-condition in main: 3 && / || operators

Run from the repository root, after ``make shell`` has configured ``builddir``:
``python3 tasks/adhoc/examples-declarations-at-top-and-simple-conditions/scan.py``.
"""

import json
import pathlib
import shlex
import subprocess
import sys
from collections.abc import Iterator
from typing import Any

REPOSITORY_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
CONTAINER_ROOT: str = "/spimulator"
BOOLEAN_OPERATORS: frozenset[str] = frozenset({"&&", "||"})
CONDITION_STATEMENTS: frozenset[str] = frozenset(
    {"IfStmt", "WhileStmt", "ForStmt", "DoStmt"}
)

type Node = dict[str, Any]


def compile_arguments(entry: dict[str, Any]) -> tuple[pathlib.Path, list[str]]:
    """Turn a compile_commands.json entry into a syntax-only clang AST dump command.

    Args:
        entry: One entry of meson's compile database, recorded under the container's
            ``/spimulator`` path.

    Returns:
        The directory to run in (mapped to this checkout) and the clang arguments.
    """
    directory: pathlib.Path = pathlib.Path(
        entry["directory"].replace(CONTAINER_ROOT, str(REPOSITORY_ROOT), 1)
    )
    words: list[str] = (
        entry["arguments"] if "arguments" in entry else shlex.split(entry["command"])
    )
    kept: list[str] = [
        word for word in words if word.startswith(("-I", "-D", "-std", "-f", "-nostd"))
    ]
    return directory, ["clang", *kept, "-fsyntax-only", "-Xclang", "-ast-dump=json"]


def offset_of(location: Node) -> int:
    """Return a location's byte offset, using the expansion site inside a macro."""
    expansion: Node = location.get("expansionLoc", location)
    return int(expansion.get("offset", -1))


def children(node: Node) -> list[Node]:
    """Return a node's child nodes (clang omits ``inner`` on leaves)."""
    return node.get("inner", [])


def boolean_operator_count(node: Node) -> int:
    """Count the ``&&``/``||`` operators in an expression, looking through parentheses."""
    own: int = (
        1
        if node.get("kind") == "BinaryOperator"
        and node.get("opcode") in BOOLEAN_OPERATORS
        else 0
    )
    return own + sum(boolean_operator_count(child) for child in children(node))


COMPARISON_OPERATORS: frozenset[str] = frozenset({"==", "!=", "<", "<=", ">", ">="})
SIMPLE_OPERANDS: frozenset[str] = frozenset(
    {"DeclRefExpr", "IntegerLiteral", "CharacterLiteral", "FloatingLiteral"}
)


def strip_implicit(node: Node) -> Node:
    """Look through the implicit casts and parentheses clang wraps around an operand."""
    match node.get("kind"):
        case "ImplicitCastExpr" | "ParenExpr":
            return strip_implicit(children(node)[0])
        case _:
            return node


def expression_operands(node: Node) -> int:
    """Count comparisons in an expression with an operand that is not a name or constant."""
    own: int = 0
    if (
        node.get("kind") == "BinaryOperator"
        and node.get("opcode") in COMPARISON_OPERATORS
    ):
        own = int(
            any(
                strip_implicit(operand).get("kind") not in SIMPLE_OPERANDS
                for operand in children(node)
            )
        )
    return own + sum(expression_operands(child) for child in children(node))


def is_negated_parenthesis(node: Node) -> bool:
    """Tell whether an expression is ``!( ... )`` over a compound condition."""
    match node:
        case {
            "kind": "UnaryOperator",
            "opcode": "!",
            "inner": [{"kind": "ParenExpr", **_rest}],
        }:
            return boolean_operator_count(node) > 0
        case _:
            return False


def condition_of(statement: Node) -> Node | None:
    """Return the test expression of an if/while/for/do statement, if it has one."""
    match statement["kind"]:
        case "IfStmt" | "WhileStmt":
            return children(statement)[0]
        case "DoStmt":
            return children(statement)[1]
        case "ForStmt":
            # clang lists init, condition variable, condition, increment, body; absent
            # parts are empty objects.
            condition: Node = children(statement)[2]
            return condition or None
        case _:
            return None


def late_declarations(body: Node) -> Iterator[tuple[int, str, str]]:
    """Yield (offset, name, where) for each local declared after the top block.

    The top block is the run of declaration statements that opens the function body;
    any declaration after the first other statement, inside a nested block, or in a
    ``for`` initializer is late.

    Args:
        body: The function's CompoundStmt.

    Yields:
        The byte offset of the declaration, the variable's name, and where it sits.
    """
    statements: list[Node] = children(body)
    leading: int = next(
        (
            index
            for index, statement in enumerate(statements)
            if statement["kind"] != "DeclStmt"
        ),
        len(statements),
    )

    def walk(node: Node, where: str) -> Iterator[tuple[int, str, str]]:
        for child in children(node):
            match child.get("kind"):
                case "VarDecl":
                    yield offset_of(child["loc"]), child["name"], where
                case "ForStmt":
                    initializer: Node = children(child)[0]
                    yield from walk(initializer, "in a for initializer")
                    yield from walk(
                        {"inner": children(child)[1:]},
                        "inside a nested block",
                    )
                case "FunctionDecl" | "RecordDecl":
                    continue
                case _:
                    yield from walk(child, where)

    for statement in statements[leading:]:
        place: str = (
            "after the first statement"
            if statement["kind"] == "DeclStmt"
            else "inside a nested block"
        )
        yield from walk({"inner": [statement]}, place)


def compound_conditions(body: Node) -> Iterator[tuple[int, str]]:
    """Yield (offset, description) for each test with more than one ``&&``/``||`` or a ``!(...)``."""

    def walk(node: Node) -> Iterator[tuple[int, str]]:
        if node.get("kind") in CONDITION_STATEMENTS:
            condition: Node | None = condition_of(node)
            if condition is not None:
                count: int = boolean_operator_count(condition)
                line: int = offset_of(condition.get("range", {}).get("begin", {}))
                if count > 1:
                    yield line, f"{count} && / || operators"
                elif is_negated_parenthesis(condition):
                    yield line, "! over a parenthesised condition"
                if expression_operands(condition) > 0:
                    yield line, "expression operand"
        for child in children(node):
            yield from walk(child)

    yield from walk(body)


def scan(path: pathlib.Path, ast: Node) -> Iterator[str]:
    """Yield the report lines for one translation unit's functions defined in ``path``."""
    source: bytes = (REPOSITORY_ROOT / path).read_bytes()

    def line_of(offset: int) -> str:
        return "?" if offset < 0 else str(source.count(b"\n", 0, offset) + 1)

    current_file: str = ""
    for declaration in children(ast):
        current_file = declaration.get("loc", {}).get("file", current_file)
        defined_here: bool = current_file.endswith(path.name)
        body: Node | None = next(
            (
                child
                for child in children(declaration)
                if child.get("kind") == "CompoundStmt"
            ),
            None,
        )
        if (
            declaration.get("kind") != "FunctionDecl"
            or body is None
            or not defined_here
        ):
            continue
        name: str = declaration["name"]
        # clang records a line only when it changes, so lines come from byte offsets.
        for offset, variable, where in late_declarations(body):
            yield f"{path}:{line_of(offset)}: late-declaration in {name}: {variable} ({where})"
        for offset, description in compound_conditions(body):
            kind: str = (
                "expression-operand"
                if description == "expression operand"
                else "compound-condition"
            )
            yield f"{path}:{line_of(offset)}: {kind} in {name}: {description}"


def main() -> int:
    """Scan every example in the compile database and print the findings."""
    database: list[dict[str, Any]] = json.loads(
        (REPOSITORY_ROOT / "builddir" / "compile_commands.json").read_text()
    )
    findings: list[str] = []
    for entry in database:
        relative: str = entry["file"].removeprefix("../")
        if not relative.startswith("examples/src/"):
            continue
        directory, arguments = compile_arguments(entry)
        result: subprocess.CompletedProcess[str] = subprocess.run(
            [*arguments, str(REPOSITORY_ROOT / relative)],
            cwd=directory,
            capture_output=True,
            text=True,
            check=False,
        )
        if result.returncode != 0:
            print(
                f"{relative}: clang failed: {result.stderr.strip()[:200]}",
                file=sys.stderr,
            )
            continue
        findings.extend(scan(pathlib.Path(relative), json.loads(result.stdout)))
    print("\n".join(findings))
    return 0


if __name__ == "__main__":
    sys.exit(main())
