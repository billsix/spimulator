#!/usr/bin/env python3
"""Count the Rust port's items with a doc comment and with a doc test.

Reads every ``port/rust/src/*.rs`` (rustfmt's layout is assumed: an item starts
its own line, and indentation gives nesting) and prints, per kind of item, how
many there are, how many carry a ``///`` (or, for a module file, ``//!``) doc
comment, and how many of those hold a fenced example that ``cargo test``
compiles and runs.  Items inside a ``#[cfg(test)]`` module are not counted.

Run from anywhere::

    python3 tasks/adhoc/port-rust-docstrings-and-doctests/inventory.py
    python3 tasks/adhoc/port-rust-docstrings-and-doctests/inventory.py --list
    python3 tasks/adhoc/port-rust-docstrings-and-doctests/inventory.py --ref master

``--list`` also names each function without a doc test; ``--ref`` reads the
files from a git revision instead of the working tree.
"""

import argparse
import dataclasses
import pathlib
import re
import subprocess
import sys

REPOSITORY_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
SOURCE_DIRECTORY: str = "port/rust/src"

ITEM_PATTERN: re.Pattern[str] = re.compile(
    r"^(?P<indent>\s*)(?P<public>pub(?:\([^)]*\))?\s+)?"
    r"(?:(?:const|unsafe|async|extern\s+\"C\")\s+)*"
    r"(?P<kind>fn|struct|enum|trait|type|const|static|mod|union|impl)\b"
    r"\s*(?P<name>\w+)?",
)
FENCE_PATTERN: re.Pattern[str] = re.compile(r"^\s*//[/!]\s?```(?P<info>.*)$")
NOT_RUN: frozenset[str] = frozenset(
    {"text", "ignore", "no_run", "compile_fail", "c", "console", "sh"}
)


@dataclasses.dataclass(frozen=True)
class Item:
    """One item of a source file.

    Attributes:
        path: The file, relative to the repository root.
        kind: ``module``, ``fn``, ``method``, ``nested fn``, ``struct`` and so on.
        name: The item's name (the file's stem for a module).
        public: Whether the item is declared ``pub`` (any form).
        documented: Whether a doc comment is attached.
        doctested: Whether that comment holds an example cargo runs.
    """

    path: str
    kind: str
    name: str
    public: bool
    documented: bool
    doctested: bool


def has_run_example(doc_lines: list[str]) -> bool:
    """Tell whether a doc comment opens a fence that ``cargo test`` runs.

    >>> has_run_example(["/// ```", "/// assert!(true);", "/// ```"])
    True
    >>> has_run_example(["/// ```text", "/// 1 + 1", "/// ```"])
    False
    >>> has_run_example(["/// No example."])
    False
    """
    inside: bool = False
    for line in doc_lines:
        match: re.Match[str] | None = FENCE_PATTERN.match(line)
        if match is None:
            continue
        if inside:
            inside = False
            continue
        inside = True
        info: set[str] = {
            word.strip() for word in match["info"].split(",") if word.strip()
        }
        if not info & NOT_RUN:
            return True
    return False


def doc_above(lines: list[str], index: int) -> list[str]:
    """Return the ``///`` lines attached to the item that starts at ``index``.

    Attribute lines between the comment and the item are skipped.

    >>> doc_above(["/// Adds.", "#[inline]", "fn add() {}"], 2)
    ['/// Adds.']
    >>> doc_above(["", "fn add() {}"], 1)
    []
    """
    doc_lines: list[str] = []
    cursor: int = index - 1
    while cursor >= 0:
        stripped: str = lines[cursor].strip()
        if stripped.startswith("///"):
            doc_lines.append(stripped)
        elif not (
            stripped.startswith("#[") or (doc_lines == [] and stripped.endswith(")]"))
        ):
            break
        cursor -= 1
    doc_lines.reverse()
    return doc_lines


def items_of(path: str, text: str) -> list[Item]:
    """List the items of one source file, its module doc comment first.

    >>> source: str = "//! M.\\n/// S.\\npub struct S;\\nimpl S {\\n    fn f() {\\n        fn g() {}\\n    }\\n}\\n"
    >>> [(item.kind, item.name, item.documented) for item in items_of("m.rs", source)]
    [('module', 'm', True), ('struct', 'S', True), ('method', 'f', False), ('nested fn', 'g', False)]
    """
    lines: list[str] = text.splitlines()
    module_doc: list[str] = [line for line in lines if line.startswith("//!")]
    items: list[Item] = [
        Item(
            path,
            "module",
            pathlib.PurePosixPath(path).stem,
            True,
            module_doc != [],
            has_run_example(module_doc),
        ),
    ]
    # The enclosing items, innermost last, as (indentation, kind).
    enclosing: list[tuple[int, str]] = []
    test_module_indent: int | None = None
    for index, line in enumerate(lines):
        match: re.Match[str] | None = ITEM_PATTERN.match(line)
        if match is None:
            continue
        indent: int = len(match["indent"])
        if test_module_indent is not None:
            if indent > test_module_indent:
                continue
            test_module_indent = None
        while enclosing != [] and enclosing[-1][0] >= indent:
            enclosing.pop()
        kind: str = match["kind"]
        if kind == "mod" and index > 0 and "cfg(test)" in lines[index - 1]:
            test_module_indent = indent
            continue
        parent: str = enclosing[-1][1] if enclosing != [] else "file"
        enclosing.append((indent, kind))
        if kind == "impl" or match["name"] is None:
            continue
        if kind == "mod" and line.rstrip().endswith(";"):
            # A declaration of a module that has its own file, counted there.
            continue
        if kind == "const" and parent == "fn":
            # A constant local to a function body is not an item rustdoc lists.
            continue
        if kind == "fn":
            match parent:
                case "impl" | "trait":
                    kind = "method"
                case "fn":
                    kind = "nested fn"
                case _:
                    kind = "fn"
        doc_lines: list[str] = doc_above(lines, index)
        items.append(
            Item(
                path,
                kind,
                match["name"],
                match["public"] is not None,
                doc_lines != [],
                has_run_example(doc_lines),
            ),
        )
    return items


def source_texts(revision: str | None) -> dict[str, str]:
    """Read every source file, from the working tree or from a git revision.

    Args:
        revision: A git revision, or ``None`` for the working tree.

    Returns:
        The text of each ``.rs`` file, keyed by its repository-relative path.
    """
    if revision is None:
        return {
            str(path.relative_to(REPOSITORY_ROOT)): path.read_text(encoding="utf-8")
            for path in sorted((REPOSITORY_ROOT / SOURCE_DIRECTORY).glob("*.rs"))
        }
    names: list[str] = subprocess.run(
        [
            "git",
            "-C",
            str(REPOSITORY_ROOT),
            "ls-tree",
            "-r",
            "--name-only",
            revision,
            SOURCE_DIRECTORY,
        ],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.split()
    return {
        name: subprocess.run(
            ["git", "-C", str(REPOSITORY_ROOT), "show", f"{revision}:{name}"],
            check=True,
            capture_output=True,
            text=True,
        ).stdout
        for name in names
        if name.endswith(".rs")
    }


def main() -> int:
    """Print the counts, and with ``--list`` the functions without a doc test.

    Returns:
        The process's exit status, always 0.
    """
    parser: argparse.ArgumentParser = argparse.ArgumentParser(
        description=__doc__.splitlines()[0]
    )
    parser.add_argument(
        "--list", action="store_true", help="name each function without a doc test"
    )
    parser.add_argument(
        "--ref", default=None, help="a git revision to read instead of the working tree"
    )
    arguments: argparse.Namespace = parser.parse_args()
    items: list[Item] = [
        item
        for path, text in source_texts(arguments.ref).items()
        for item in items_of(path, text)
    ]
    kinds: list[str] = sorted({item.kind for item in items})
    print(f"{'kind':<10} {'total':>5} {'public':>6} {'doc':>5} {'doc test':>8}")
    for kind in kinds:
        of_kind: list[Item] = [item for item in items if item.kind == kind]
        print(
            f"{kind:<10} {len(of_kind):>5} {sum(item.public for item in of_kind):>6} "
            f"{sum(item.documented for item in of_kind):>5} {sum(item.doctested for item in of_kind):>8}",
        )
    if arguments.list:
        for item in items:
            if item.kind in {"fn", "method", "nested fn"} and not item.doctested:
                visibility: str = "pub" if item.public else "private"
                documented: str = "doc" if item.documented else "NO DOC"
                print(
                    f"{item.path}: {item.kind} {item.name} ({visibility}, {documented})"
                )
    return 0


if __name__ == "__main__":
    sys.exit(main())
