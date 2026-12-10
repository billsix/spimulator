"""Move each late local declaration in the teaching C to its function's top block.

For every function defined in an ``examples/src`` file of the compile database, a
local declared after the top block (after the first statement, inside a nested block,
or in a ``for`` initializer; the same classes as ``scan.py``) is hoisted:

- ``int x = e;`` becomes ``int x;`` at the end of the top block and ``x = e;`` in place;
- ``for (int i = 0; ...)`` becomes ``int i;`` at the top and ``for (i = 0; ...)``;
- a declaration with no initializer, a ``static`` one, or an array with an initializer
  moves to the top whole, and its line is deleted where it was.

A top-level ``const`` is dropped from the hoisted declaration, since the variable is now
assigned. The same name declared twice with the same type is hoisted once. Anything the
rewrite cannot do safely is printed as ``MANUAL`` and left alone: a statement with
several declarators, a name that clashes with another variable of the function (a
different type, a top-block or file-scope name it would shadow), and a declaration
inside a macro. ``SKIPPED_FILES`` (the musl-derived libraries) are never touched.

Run from the repository root, in the image, after ``make shell`` configured
``builddir``; it rewrites files in place and is idempotent (a second run changes
nothing):
``python3 tasks/adhoc/examples-declarations-at-top-and-simple-conditions/hoist_declarations.py``.
"""

import json
import pathlib
import subprocess
import sys
from dataclasses import dataclass
from typing import Any

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

from scan import (  # noqa: E402  (the sibling module, found through sys.path)
    REPOSITORY_ROOT,
    Node,
    children,
    compile_arguments,
)

SKIPPED_FILES: frozenset[str] = frozenset(
    {
        # Adapted from musl (LICENSE-musl beside them): third-party code, left as
        # written, like libstr's compound condition.
        "examples/src/lib/libstdlib/libstdlib.c",
        "examples/src/lib/libstr/libstr.c",
        "examples/src/lib/libctype/libctype.c",
    }
)


@dataclass(frozen=True)
class Edit:
    """Replace ``source[start:end]`` with ``text``."""

    start: int
    end: int
    text: str


@dataclass(frozen=True)
class Late:
    """One late variable and the declaration statement it is in."""

    variable: Node
    statement: Node
    in_for: bool


def offset(location: Node) -> int:
    """Byte offset of a location, or -1 when it comes from a macro expansion."""
    if "expansionLoc" in location or "spellingLoc" in location:
        return -1
    return int(location.get("offset", -1))


def end_offset(range_node: Node) -> int:
    """Byte offset just past a range's last token, or -1 inside a macro."""
    end: Node = range_node["end"]
    begin: int = offset(end)
    return -1 if begin < 0 else begin + int(end.get("tokLen", 0))


def line_start(source: bytes, at: int) -> int:
    """Offset of the first byte of the line holding ``at``."""
    return source.rfind(b"\n", 0, at) + 1


def line_end(source: bytes, at: int) -> int:
    """Offset just past the newline ending the line holding ``at``."""
    newline: int = source.find(b"\n", at)
    return len(source) if newline < 0 else newline + 1


def late_variables(body: Node) -> tuple[list[Node], list[Late]]:
    """Split a function body's locals into the top block's and the late ones."""
    statements: list[Node] = children(body)
    leading: int = next(
        (i for i, s in enumerate(statements) if s["kind"] != "DeclStmt"),
        len(statements),
    )
    top: list[Node] = statements[:leading]
    late: list[Late] = []

    def walk(node: Node, in_for: bool) -> None:
        child: Node
        for child in children(node):
            match child.get("kind"):
                case "DeclStmt":
                    variable: Node
                    for variable in children(child):
                        if variable.get("kind") == "VarDecl":
                            late.append(Late(variable, child, in_for))
                    walk(child, in_for=False)
                case "ForStmt":
                    parts: list[Node] = children(child)
                    walk({"inner": [parts[0]]}, in_for=True)
                    walk({"inner": parts[1:]}, in_for=False)
                case "FunctionDecl" | "RecordDecl":
                    continue
                case _:
                    walk(child, in_for=False)

    walk({"inner": statements[leading:]}, in_for=False)
    return top, late


def references(node: Node) -> list[Node]:
    """Every DeclRefExpr's referenced declaration under a node."""
    found: list[Node] = []
    if node.get("kind") == "DeclRefExpr" and "referencedDecl" in node:
        found.append(node["referencedDecl"])
    child: Node
    for child in children(node):
        found.extend(references(child))
    return found


def hoist_function(
    source: bytes, body: Node, function: str, path: str
) -> tuple[list[Edit], list[str]]:
    """The edits that hoist one function's late declarations, and the MANUAL notes."""
    top, late = late_variables(body)
    if not late:
        return [], []
    notes: list[str] = []
    top_names: set[str] = {
        v["name"] for s in top for v in children(s) if v.get("kind") == "VarDecl"
    }
    # Same name, different declaration: a clash unless every declaration of the name
    # among the late ones has one type, and no other declaration is referenced.
    by_name: dict[str, list[Late]] = {}
    entry: Late
    for entry in late:
        by_name.setdefault(entry.variable["name"], []).append(entry)
    referenced: list[Node] = references(body)

    def clashes(name: str) -> str | None:
        entries: list[Late] = by_name[name]
        if name in top_names:
            return "the top block declares the same name"
        types: set[str] = {e.variable["type"]["qualType"] for e in entries}
        if len(types) > 1:
            return f"declared with {len(types)} types"
        if len(entries) > 1 and any(
            e.variable.get("storageClass") == "static" for e in entries
        ):
            return "two static variables of that name would become one"
        ids: set[str] = {e.variable["id"] for e in entries}
        other: list[Node] = [
            r for r in referenced if r.get("name") == name and r.get("id") not in ids
        ]
        if other:
            return "it would hide another variable of that name used in the function"
        return None

    edits: list[Edit] = []
    hoisted: list[str] = []
    seen: set[str] = set()
    for entry in late:
        variable: Node = entry.variable
        name: str = variable["name"]
        statement: Node = entry.statement
        where: str = f"{path}: {function}: {name}"
        if sum(1 for v in children(statement) if v.get("kind") == "VarDecl") > 1:
            notes.append(f"MANUAL {where}: several declarators in one statement")
            continue
        reason: str | None = clashes(name)
        if reason is not None:
            notes.append(f"MANUAL {where}: {reason}")
            continue
        begin: int = offset(statement["range"]["begin"])
        stop: int = end_offset(statement["range"])
        name_at: int = offset(variable["loc"])
        if min(begin, stop, name_at) < 0:
            notes.append(f"MANUAL {where}: inside a macro")
            continue
        text: str = source[begin:stop].decode()
        type_text: str = source[begin:name_at].decode()
        qual_type: str = variable["type"]["qualType"]
        has_init: bool = "init" in variable
        is_array: bool = "[" in qual_type
        is_static: bool = variable.get("storageClass") == "static"
        if is_array and has_init and not is_static and references(variable):
            notes.append(f"MANUAL {where}: an array initialized from other variables")
            continue
        if entry.in_for:
            if not has_init:
                notes.append(f"MANUAL {where}: a for initializer with no value")
                continue
            declaration: str = f"{type_text}{name};"
            edits.append(Edit(begin, name_at, ""))
        elif not has_init or is_array or is_static:
            declaration = text if text.endswith(";") else text + ";"
            start: int = line_start(source, begin)
            finish: int = line_end(source, stop)
            if source[start:begin].strip() or source[stop:finish].strip():
                notes.append(f"MANUAL {where}: shares its line with other code")
                continue
            edits.append(Edit(start, finish, ""))
        else:
            declaration = f"{type_text}{name};"
            edits.append(Edit(begin, name_at, ""))
        top_level_const: bool = qual_type.endswith(" const") or (
            qual_type.startswith("const ") and "*" not in qual_type
        )
        if top_level_const and not (is_static or (is_array and has_init)):
            declaration = declaration.replace("const ", "", 1)
        if name in seen:
            continue
        seen.add(name)
        hoisted.append(declaration)
    if not hoisted:
        return edits, notes
    statements: list[Node] = children(body)
    if top:
        anchor: int = line_end(source, end_offset(top[-1]["range"]))
        indent_from: int = offset(top[0]["range"]["begin"])
        suffix: str = ""
    else:
        first: int = offset(statements[0]["range"]["begin"])
        anchor = line_start(source, first)
        indent_from = first
        suffix = "\n"
    indent: str = source[line_start(source, indent_from) : indent_from].decode()
    block: str = "".join(f"{indent}{d}\n" for d in hoisted) + suffix
    edits.append(Edit(anchor, anchor, block))
    return edits, notes


def rewrite(path: str, ast: Node) -> list[str]:
    """Hoist every late declaration of one file; return its MANUAL notes."""
    file_path: pathlib.Path = REPOSITORY_ROOT / path
    source: bytes = file_path.read_bytes()
    edits: list[Edit] = []
    notes: list[str] = []
    current_file: str = ""
    declaration: Node
    for declaration in children(ast):
        current_file = declaration.get("loc", {}).get("file", current_file)
        body: Node | None = next(
            (c for c in children(declaration) if c.get("kind") == "CompoundStmt"),
            None,
        )
        if (
            declaration.get("kind") != "FunctionDecl"
            or body is None
            or not current_file.endswith(pathlib.Path(path).name)
        ):
            continue
        function_edits, function_notes = hoist_function(
            source, body, declaration["name"], path
        )
        edits.extend(function_edits)
        notes.extend(function_notes)
    edit: Edit
    for edit in sorted(edits, key=lambda e: (e.start, e.end), reverse=True):
        source = source[: edit.start] + edit.text.encode() + source[edit.end :]
    if edits:
        file_path.write_bytes(source)
        print(f"rewrote {path}: {len(edits)} edits")
    return notes


def main() -> int:
    """Rewrite every example in the compile database; print what was left by hand."""
    database: list[dict[str, Any]] = json.loads(
        (REPOSITORY_ROOT / "builddir" / "compile_commands.json").read_text()
    )
    notes: list[str] = []
    done: set[str] = set()
    entry: dict[str, Any]
    for entry in database:
        relative: str = entry["file"].removeprefix("../")
        if (
            not relative.startswith("examples/src/")
            or relative in SKIPPED_FILES
            or relative in done
        ):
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
            print(f"{relative}: clang failed: {result.stderr.strip()[:200]}")
            continue
        notes.extend(rewrite(relative, json.loads(result.stdout)))
    print("\n".join(notes))
    return 0


if __name__ == "__main__":
    sys.exit(main())
