"""List comparisons whose operand is a computation, under decision 1 of the task.

Decision 1 of ``tasks/examples-declarations-at-top-and-simple-conditions.md``: a
comparison operand that is a computation goes into a named variable first; a name, a
constant, a plain array element ``a[i]`` (index a name or constant) and a plain
dereference ``*p`` stay.  ``scan.py`` counts every operand that is not a name or a
constant, which is broader.  This prints ``path:line: function: operand-kind`` for each
comparison the decision splits, skipping ``SKIPPED_FILES`` (the musl-derived libraries).

Run from the repository root, in the image:
``python3 tasks/adhoc/examples-declarations-at-top-and-simple-conditions/computed_operands.py``.
"""

import json
import pathlib
import subprocess
import sys
from collections.abc import Iterator
from typing import Any

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

from scan import (  # noqa: E402
    COMPARISON_OPERATORS,
    CONDITION_STATEMENTS,
    REPOSITORY_ROOT,
    Node,
    children,
    compile_arguments,
    condition_of,
    offset_of,
    strip_implicit,
)

SKIPPED_FILES: frozenset[str] = frozenset(
    {
        # Adapted from musl (LICENSE-musl beside them): third-party code.
        "examples/src/lib/libstdlib/libstdlib.c",
        "examples/src/lib/libstr/libstr.c",
        "examples/src/lib/libctype/libctype.c",
    }
)
SIMPLE: frozenset[str] = frozenset(
    {"DeclRefExpr", "IntegerLiteral", "CharacterLiteral", "FloatingLiteral"}
)


def is_plain(node: Node) -> bool:
    """A name, a constant, ``a[i]`` with plain parts, or ``*p`` of a name."""
    bare: Node = strip_implicit(node)
    match bare.get("kind"):
        case kind if kind in SIMPLE:
            return True
        case "ArraySubscriptExpr":
            # a[i], and a[i][j] (argv[1][0]): every part plain.
            return all(is_plain(part) for part in children(bare))
        case "UnaryOperator" if bare.get("opcode") == "*":
            return strip_implicit(children(bare)[0]).get("kind") in SIMPLE
        case "UnaryOperator" if bare.get("opcode") == "-":
            # A negative constant, -1.
            return strip_implicit(children(bare)[0]).get("kind") in SIMPLE - {
                "DeclRefExpr"
            }
        case _:
            return False


def computed(node: Node) -> Iterator[str]:
    """Yield the kind of each non-plain operand of each comparison in an expression."""
    if node.get("kind") == "BinaryOperator" and node.get("opcode") in COMPARISON_OPERATORS:
        operand: Node
        for operand in children(node):
            if not is_plain(operand):
                bare: Node = strip_implicit(operand)
                yield f"{bare.get('kind')} {bare.get('opcode', '')}".strip()
    child: Node
    for child in children(node):
        yield from computed(child)


def main() -> int:
    """Print one line per computed comparison operand in the examples."""
    database: list[dict[str, Any]] = json.loads(
        (REPOSITORY_ROOT / "builddir" / "compile_commands.json").read_text()
    )
    done: set[str] = set()
    entry: dict[str, Any]
    for entry in database:
        relative: str = entry["file"].removeprefix("../")
        if not relative.startswith("examples/src/") or relative in SKIPPED_FILES:
            continue
        if relative in done:
            continue
        done.add(relative)
        directory, arguments = compile_arguments(entry)
        result: subprocess.CompletedProcess[str] = subprocess.run(
            [*arguments, str(REPOSITORY_ROOT / relative)],
            cwd=directory,
            capture_output=True,
            text=True,
            check=False,
        )
        if result.returncode != 0:
            continue
        source: bytes = (REPOSITORY_ROOT / relative).read_bytes()
        ast: Node = json.loads(result.stdout)
        current_file: str = ""
        declaration: Node
        for declaration in children(ast):
            current_file = declaration.get("loc", {}).get("file", current_file)
            if declaration.get("kind") != "FunctionDecl" or not current_file.endswith(
                pathlib.Path(relative).name
            ):
                continue

            def walk(node: Node) -> Iterator[tuple[int, str]]:
                if node.get("kind") in CONDITION_STATEMENTS:
                    condition: Node | None = condition_of(node)
                    if condition is not None:
                        at: int = offset_of(condition.get("range", {}).get("begin", {}))
                        kind: str
                        for kind in computed(condition):
                            yield at, kind
                child: Node
                for child in children(node):
                    yield from walk(child)

            at: int
            kind: str
            for at, kind in walk(declaration):
                line: int = source.count(b"\n", 0, at) + 1
                print(f"{relative}:{line}: {declaration['name']}: {kind}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
