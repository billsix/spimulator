#!/usr/bin/env python3
"""Count the Haskell port's items with a Haddock comment and with an example.

Reads every ``port/haskell/src/*.hs`` (ormolu's layout is assumed: a top-level
declaration starts in column 0, and a record field or a constructor starts its
own line unless the whole type fits on one) and prints, per kind of item, how
many there are, how many carry a Haddock comment (``-- |`` above, or ``-- ^``
after), and how many of those comments hold a ``>>>`` example that doctest
runs.  A signature that names several bindings counts once per name, and the
only constructor of a type counts as described by the type's comment.

Run from anywhere::

    python3 tasks/adhoc/port-haskell-docstrings-and-doctests/inventory.py
    python3 tasks/adhoc/port-haskell-docstrings-and-doctests/inventory.py --list
    python3 tasks/adhoc/port-haskell-docstrings-and-doctests/inventory.py --ref master

``--list`` also names each item without a comment and each binding without an
example; ``--ref`` reads the files from a git revision instead of the working
tree.
"""

import argparse
import dataclasses
import pathlib
import re
import subprocess
import sys

REPOSITORY_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
SOURCE_DIRECTORY: str = "port/haskell/src"

NAME: str = r"[a-z_][A-Za-z0-9_']*"
SIGNATURE_PATTERN: re.Pattern[str] = re.compile(
    rf"^(?P<names>{NAME}(?:, {NAME})*)(?: ::.*)?$",
)
TYPE_PATTERN: re.Pattern[str] = re.compile(
    r"^(?P<kind>data|newtype|type|class|instance|foreign import)\b(?P<rest>.*)$",
)
FIELD_PATTERN: re.Pattern[str] = re.compile(
    rf"^\s+(?:[{{,] )?(?P<name>{NAME}) ::",
)
CONSTRUCTOR_PATTERN: re.Pattern[str] = re.compile(
    r"^\s+[=|] (?P<name>[A-Z][A-Za-z0-9_']*)\b",
)
COMMENT_OPENER_PATTERN: re.Pattern[str] = re.compile(r"^\s+[={|,] -- \|")
KINDS: tuple[str, ...] = (
    "module",
    "data",
    "type",
    "instance",
    "foreign import",
    "constructor",
    "field",
    "binding",
)


@dataclasses.dataclass(frozen=True)
class Item:
    """One item of a source file.

    Attributes:
        path: The file, relative to the repository root.
        kind: One of ``KINDS``.
        name: The item's name (the file's stem for a module).
        documented: Whether a Haddock comment is attached.
        has_example: Whether that comment holds a ``>>>`` line.
    """

    path: str
    kind: str
    name: str
    documented: bool
    has_example: bool


def comment_above(lines: list[str], index: int) -> list[str]:
    """Return the Haddock comment attached to the declaration at ``index``.

    Pragma lines between the comment and the declaration are skipped.  A
    comment block that does not open with ``-- |`` is not Haddock.

    >>> comment_above(["-- | Adds.", "-- more", "{-# INLINE add #-}", "add :: Int"], 3)
    ['-- | Adds.', '-- more']
    >>> comment_above(["-- a note", "add :: Int"], 1)
    []
    >>> comment_above(["", "add :: Int"], 1)
    []
    """
    block: list[str] = []
    cursor: int = index - 1
    while cursor >= 0:
        stripped: str = lines[cursor].strip()
        if stripped.startswith("--"):
            block.append(stripped)
        elif not stripped.startswith("{-#"):
            break
        cursor -= 1
    block.reverse()
    return block if block != [] and block[0].startswith("-- |") else []


def has_example(comment: list[str]) -> bool:
    """Tell whether a comment holds an example that doctest runs.

    >>> has_example(["-- | Adds.", "--", "-- >>> add 1 2", "-- 3"])
    True
    >>> has_example(["-- | Adds."])
    False
    """
    return any(line.startswith("-- >>>") for line in comment)


def members_of(path: str, lines: list[str], start: int) -> list[Item]:
    """List the constructors and fields of the type declared at ``start``.

    A member is documented by a ``-- |`` comment above it (which ormolu may
    put after the ``{``, ``=``, ``|`` or ``,`` that precedes the member) or a
    ``-- ^`` comment on its line or the next.

    >>> source: list[str] = ["data T", "  = -- | first", "    A Int", "  | B", "  deriving (Eq)"]
    >>> [(item.kind, item.name, item.documented) for item in members_of("m.hs", source, 0)]
    [('constructor', 'A', True), ('constructor', 'B', False)]
    >>> source = ["data R = R", "  { -- | x", "    a :: Int,", "    b :: Int -- ^ y", "  }"]
    >>> [(item.kind, item.name, item.documented) for item in members_of("m.hs", source, 0)]
    [('constructor', 'R', False), ('field', 'a', True), ('field', 'b', True)]
    """
    items: list[Item] = []
    header: str = lines[start]
    # The constructors on the header line: data T = A | B Int deriving (Eq), and
    # the one constructor of a record, data R = R.
    if " = " in header and not header.rstrip().endswith(("=", "{")):
        body: str = header.split(" = ", 1)[1].split(" deriving")[0]
        items.extend(
            Item(path, "constructor", part.split()[0], False, False)
            for part in body.split(" | ")
        )
    pending_comment: bool = False
    for index in range(start + 1, len(lines)):
        line: str = lines[index]
        if line != "" and not line.startswith(" "):
            break
        stripped: str = line.strip()
        after: bool = "-- ^" in line or (
            index + 1 < len(lines) and lines[index + 1].strip().startswith("-- ^")
        )
        field: re.Match[str] | None = FIELD_PATTERN.match(line)
        constructor: re.Match[str] | None = CONSTRUCTOR_PATTERN.match(line)
        bare_constructor: re.Match[str] | None = re.match(
            r"^\s+(?P<name>[A-Z][A-Za-z0-9_']*)\b", line
        )
        if COMMENT_OPENER_PATTERN.match(line) or stripped.startswith("-- |"):
            pending_comment = True
        elif stripped.startswith("--"):
            pass
        elif field is not None:
            items.append(
                Item(path, "field", field["name"], pending_comment or after, False)
            )
            pending_comment = False
        elif constructor is not None:
            items.append(Item(path, "constructor", constructor["name"], after, False))
            pending_comment = False
        elif bare_constructor is not None and pending_comment:
            items.append(
                Item(path, "constructor", bare_constructor["name"], True, False)
            )
            pending_comment = False
    return items


def items_of(path: str, text: str) -> list[Item]:
    """List the items of one source file, its module comment first.

    >>> source: str = "-- | M.\\nmodule M where\\n\\n-- | F.\\n--\\n-- >>> f\\n-- 1\\nf, g :: Int\\nf = 1\\ng = 2\\n"
    >>> [(item.kind, item.name, item.documented, item.has_example) for item in items_of("M.hs", source)]
    [('module', 'M', True, False), ('binding', 'f', True, True), ('binding', 'g', True, True)]
    >>> source = "-- | R.\\ndata R = R\\n  { a :: Int\\n  }\\n"
    >>> [(item.kind, item.name, item.documented) for item in items_of("M.hs", source)]
    [('data', 'R', True), ('constructor', 'R', True), ('field', 'a', False)]
    """
    lines: list[str] = text.splitlines()
    items: list[Item] = []
    seen: set[str] = set()
    for index, line in enumerate(lines):
        if line.startswith("module "):
            comment: list[str] = comment_above(lines, index)
            items.append(
                Item(
                    path,
                    "module",
                    pathlib.PurePath(path).stem,
                    comment != [],
                    has_example(comment),
                )
            )
            continue
        declaration: re.Match[str] | None = TYPE_PATTERN.match(line)
        if declaration is not None:
            comment = comment_above(lines, index)
            kind: str = (
                "data"
                if declaration["kind"] in ("data", "newtype")
                else declaration["kind"]
            )
            words: list[str] = declaration["rest"].split()
            name: str = " ".join(words[:2]) if kind == "instance" else words[0]
            if kind == "foreign import":
                name = declaration["rest"].split("::")[0].split()[-1]
            items.append(Item(path, kind, name, comment != [], has_example(comment)))
            if kind == "data":
                members: list[Item] = members_of(path, lines, index)
                # A type's only constructor is described by the type's comment.
                alone: bool = (
                    sum(member.kind == "constructor" for member in members) == 1
                )
                items.extend(
                    dataclasses.replace(member, documented=True)
                    if alone and member.kind == "constructor" and comment != []
                    else member
                    for member in members
                )
            continue
        signature: re.Match[str] | None = SIGNATURE_PATTERN.match(line)
        is_signature: bool = signature is not None and (
            " ::" in line
            or (index + 1 < len(lines) and lines[index + 1].startswith("  ::"))
        )
        if signature is not None and is_signature:
            comment = comment_above(lines, index)
            for binding in signature["names"].split(", "):
                if binding not in seen:
                    seen.add(binding)
                    items.append(
                        Item(
                            path,
                            "binding",
                            binding,
                            comment != [],
                            has_example(comment),
                        )
                    )
    return items


def source_files(revision: str | None) -> dict[str, str]:
    """Read every source file, from the working tree or a git revision.

    Args:
        revision: A git revision, or None for the working tree.

    Returns:
        Each file's text, keyed by its path relative to the repository root.
    """
    if revision is None:
        return {
            str(path.relative_to(REPOSITORY_ROOT)): path.read_text(encoding="utf-8")
            for path in sorted((REPOSITORY_ROOT / SOURCE_DIRECTORY).glob("*.hs"))
        }
    names: list[str] = subprocess.run(
        [
            "git",
            "-C",
            str(REPOSITORY_ROOT),
            "ls-tree",
            "--name-only",
            revision,
            SOURCE_DIRECTORY + "/",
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
        for name in sorted(names)
        if name.endswith(".hs")
    }


def main() -> int:
    """Print the counts, and with ``--list`` the items that lack something.

    Returns:
        0.
    """
    parser: argparse.ArgumentParser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", action="store_true", dest="list_missing")
    parser.add_argument("--ref")
    arguments: argparse.Namespace = parser.parse_args()
    items: list[Item] = [
        item
        for path, text in source_files(arguments.ref).items()
        for item in items_of(path, text)
    ]
    print(f"{'kind':<16}{'total':>7}{'comment':>9}{'example':>9}")
    for kind in KINDS:
        of_kind: list[Item] = [item for item in items if item.kind == kind]
        print(
            f"{kind:<16}{len(of_kind):>7}"
            f"{sum(item.documented for item in of_kind):>9}"
            f"{sum(item.has_example for item in of_kind):>9}"
        )
    if arguments.list_missing:
        for item in items:
            if not item.documented:
                print(f"no comment  {item.path}  {item.kind} {item.name}")
        for item in items:
            if item.kind == "binding" and not item.has_example:
                print(f"no example  {item.path}  {item.name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
