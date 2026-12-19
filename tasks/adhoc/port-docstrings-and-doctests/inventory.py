"""Inventory the docstrings and doctests of the Python engine port.

Parses every module of ``port/python/spimulator_py`` with :mod:`ast` (nothing
is imported) and lists each module, class and function with whether it has a
docstring and whether that docstring holds a doctest (a ``>>>`` line).  Run
from anywhere: ``python3 tasks/adhoc/port-docstrings-and-doctests/inventory.py``.
``--missing`` prints only the definitions that lack a docstring or a doctest;
``--totals`` prints only the per-module table.
"""

import argparse
import ast
import dataclasses
import pathlib
import sys

REPOSITORY_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
PACKAGE: pathlib.Path = REPOSITORY_ROOT / "port" / "python" / "spimulator_py"

type Definition = ast.FunctionDef | ast.AsyncFunctionDef | ast.ClassDef


@dataclasses.dataclass(frozen=True)
class Entry:
    """One module, class or function of the package.

    Attributes:
        module: the module's file name without ``.py``.
        qualified_name: the dotted name inside the module, ``""`` for the
            module itself.
        kind: ``"module"``, ``"class"``, ``"function"`` (a module-level function
            or a method) or ``"nested function"`` (defined inside a function,
            where the doctest runner does not look).
        line: the definition's line number (1 for a module).
        has_docstring: whether it has a docstring.
        has_doctest: whether that docstring holds a ``>>>`` line.
    """

    module: str
    qualified_name: str
    kind: str
    line: int
    has_docstring: bool
    has_doctest: bool


def entry_of(
    module: str,
    qualified_name: str,
    kind: str,
    line: int,
    node: ast.Module | Definition,
) -> Entry:
    r"""Build the entry for one node from its docstring.

    Example:
        >>> tree: ast.Module = ast.parse('def f():\n    "Doc. >>> f()"')
        >>> entry: Entry = entry_of("m", "f", "function", 1, tree.body[0])
        >>> entry.has_docstring, entry.has_doctest
        (True, True)
    """
    docstring: str | None = ast.get_docstring(node)
    return Entry(
        module=module,
        qualified_name=qualified_name,
        kind=kind,
        line=line,
        has_docstring=docstring is not None,
        has_doctest=docstring is not None and ">>>" in docstring,
    )


def definitions_in(
    module: str,
    prefix: str,
    body: list[ast.stmt],
    inside_function: bool = False,
) -> list[Entry]:
    r"""List the classes and functions defined in a body, nested ones included.

    Args:
        module: the module's name, copied into each entry.
        prefix: the dotted name of the enclosing definition, ``""`` at module
            level.
        body: the statements to search; compound statements (``if``, ``try``)
            are searched too.
        inside_function: whether the body belongs to a function.

    Returns:
        list[Entry]: one entry per definition, in source order.

    Example:
        >>> source: str = "class A:\n    def f(self):\n        pass"
        >>> entries: list[Entry] = definitions_in("m", "", ast.parse(source).body)
        >>> [(entry.qualified_name, entry.kind) for entry in entries]
        [('A', 'class'), ('A.f', 'function')]
    """
    entries: list[Entry] = []
    for statement in body:
        match statement:
            case ast.FunctionDef() | ast.AsyncFunctionDef() | ast.ClassDef():
                name: str = f"{prefix}{statement.name}"
                is_class: bool = isinstance(statement, ast.ClassDef)
                kind: str = (
                    "class"
                    if is_class
                    else "nested function"
                    if inside_function
                    else "function"
                )
                entries.append(
                    entry_of(module, name, kind, statement.lineno, statement),
                )
                entries.extend(
                    definitions_in(
                        module,
                        f"{name}.",
                        statement.body,
                        inside_function or not is_class,
                    ),
                )
            case _:
                # A definition inside an if/try/with/for block still counts.
                for field in ("body", "orelse", "finalbody", "handlers"):
                    inner: list[ast.stmt] = [
                        node
                        for node in getattr(statement, field, [])
                        if isinstance(node, ast.stmt)
                    ]
                    entries.extend(
                        definitions_in(module, prefix, inner, inside_function),
                    )
    return entries


def inventory() -> list[Entry]:
    """List every module, class and function of the package, in file order."""
    entries: list[Entry] = []
    for path in sorted(PACKAGE.glob("*.py")):
        tree: ast.Module = ast.parse(path.read_text(encoding="utf-8"))
        entries.append(entry_of(path.stem, "", "module", 1, tree))
        entries.extend(definitions_in(path.stem, "", tree.body))
    return entries


def main() -> int:
    """Print the inventory and its totals.

    Returns:
        0 always: this is a report, not a gate.
    """
    parser: argparse.ArgumentParser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--missing", action="store_true")
    parser.add_argument("--totals", action="store_true")
    arguments: argparse.Namespace = parser.parse_args()
    entries: list[Entry] = inventory()
    if not arguments.totals:
        for entry in entries:
            if arguments.missing and entry.has_docstring and entry.has_doctest:
                continue
            print(
                f"{entry.module}.py:{entry.line}\t{entry.kind}\t"
                f"{entry.qualified_name or '(module)'}\t"
                f"docstring={'yes' if entry.has_docstring else 'NO'}\t"
                f"doctest={'yes' if entry.has_doctest else 'no'}"
            )
    print(f"{'module':<18}{'defs':>6}{'docstring':>11}{'doctest':>9}")
    for module in sorted({entry.module for entry in entries}):
        rows: list[Entry] = [entry for entry in entries if entry.module == module]
        print(
            f"{module:<18}{len(rows):>6}"
            f"{sum(row.has_docstring for row in rows):>11}"
            f"{sum(row.has_doctest for row in rows):>9}"
        )
    for kind in ("module", "class", "function", "nested function"):
        rows = [entry for entry in entries if entry.kind == kind]
        print(
            f"{kind:<16} {len(rows):>4} total, "
            f"{sum(row.has_docstring for row in rows):>4} with a docstring, "
            f"{sum(row.has_doctest for row in rows):>4} with a doctest"
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
