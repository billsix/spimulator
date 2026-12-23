#!/usr/bin/env python3
#
# SHARED, VENDORED TOOL -- keep the copies byte-identical.
# Canonical: runClaudeInContainer tasks/reference/check_sphinx_regions.py
#   (github.com/billsix/runClaudeInContainer), mirrored in
#   github.com/billsix/runCrushInContainer; copied into a project's tools/.
#   Edit the canonical, then re-copy it over the others.
# The rule it checks: tasks/reference/sphinx-book-conventions.md, "Include code
# by a named region, never by line number".
"""Check that a Sphinx book includes code by named regions that work.

A region is code between two comments in the source file:

    # doc-region-begin draw paddle 1
    ...
    # doc-region-end draw paddle 1

and a page shows it by that name:

    .. literalinclude:: ../src/demo.py
       :start-after: doc-region-begin draw paddle 1
       :end-before: doc-region-end draw paddle 1

Sphinx reports most mistakes in this with a warning or not at all, and shows the
wrong lines. This check fails on:

- an include that selects by position: `:lines:`, `:start-at:`, `:end-at:`, or a
  `:start-after:` / `:end-before:` that names no doc-region marker;
- a file, or a marker, that does not exist, and an end marker that comes before
  its begin marker;
- a name used twice in one file, or that begins another name there: Sphinx takes
  the first line that contains the text;
- a region with nothing in it;
- a marker of another region inside the region, which would be printed.

An include with no selection shows a whole file and is fine.

Usage:
    check_sphinx_regions.py BOOK_DIR [BOOK_DIR ...] [--skip-missing]

--skip-missing passes over includes of a file that is not there, for a book that
quotes a checkout made at build time. Exit status: 0 if all is well, 1 if not.
"""

import argparse
import collections
import pathlib
import re
import sys

# A literalinclude directive and the option lines under it. Group "indent" lets
# the options of a nested directive be told from the text after it.
_DIRECTIVE: re.Pattern[str] = re.compile(
    r"^(?P<indent>[ \t]*)\.\. literalinclude:: (?P<target>\S+)[ \t]*\n"
    r"(?P<options>(?:(?P=indent)[ \t]+:[^\n]*(?:\n|\Z))*)",
    re.MULTILINE,
)
# One option line, ":name: value".
_OPTION: re.Pattern[str] = re.compile(
    r"^[ \t]+:(?P<name>[a-z-]+):[ \t]*(?P<value>.*?)[ \t]*$",
    re.MULTILINE,
)
# A marker alone on its line, after any language's comment opener ("#", "//",
# "--", ";;", "%", "/*", "<!--"), so that a marker quoted in a string is not one.
_MARKER: re.Pattern[str] = re.compile(
    r"^[ \t]*[^\w\s\"'`]+[ \t]*doc-region-(?P<kind>begin|end) (?P<name>.+?)"
    r"[ \t]*(?:\*/|-->)?[ \t]*$",
)
_POSITIONAL: tuple[str, ...] = ("lines", "start-at", "end-at")


def _markers(lines: list[str]) -> list[tuple[int, str, str]]:
    """Every marker of a file: its line's index, "begin" or "end", and its name.

    Example:
        >>> _markers(["x = 1", "# doc-region-begin a b", "/* doc-region-end a b */"])
        [(1, 'begin', 'a b'), (2, 'end', 'a b')]
        >>> _markers(['s = "# doc-region-begin a"'])
        []
    """
    return [
        (index, match["kind"], match["name"])
        for index, line in enumerate(lines)
        if (match := _MARKER.match(line)) is not None
    ]


def _name_errors(lines: list[str]) -> list[str]:
    """The names in one file that Sphinx could take for another region's.

    Example:
        >>> _name_errors(["# doc-region-begin draw", "# doc-region-begin draw x"])
        ["doc-region-begin 'draw' also matches 'draw x'"]
        >>> _name_errors(["# doc-region-end a", "# doc-region-end a"])
        ["doc-region-end 'a' appears 2 times"]
    """
    errors: list[str] = []
    for kind in ("begin", "end"):
        counts: collections.Counter[str] = collections.Counter(
            name for _, its_kind, name in _markers(lines) if its_kind == kind
        )
        errors += [
            f"doc-region-{kind} '{name}' appears {count} times"
            for name, count in sorted(counts.items())
            if count > 1
        ]
        errors += [
            f"doc-region-{kind} '{shorter}' also matches '{longer}'"
            for shorter in sorted(counts)
            for longer in sorted(counts)
            if shorter != longer and longer.startswith(shorter)
        ]
    return errors


def _region_errors(lines: list[str], options: dict[str, str]) -> list[str]:
    """What is wrong with one include's selection from a file's lines.

    Example:
        >>> code = ["# doc-region-begin a", "x = 1", "# doc-region-end a"]
        >>> a = {"start-after": "doc-region-begin a", "end-before": "doc-region-end a"}
        >>> _region_errors(code, a)
        []
        >>> _region_errors(code[:1] + code[2:], a)
        ["region 'a' is empty"]
        >>> _region_errors(code, {"lines": "1-3"})
        ['selects by position (:lines:); name a doc-region']
        >>> _region_errors(code, {**a, "end-before": "doc-region-end b"})
        ["no marker 'doc-region-end b' after the region's start"]
    """
    positional: list[str] = [f":{name}:" for name in _POSITIONAL if name in options]
    positional += [
        f":{option}:"
        for option, kind in (("start-after", "begin"), ("end-before", "end"))
        if option in options and f"doc-region-{kind} " not in options[option]
    ]
    if positional:
        return [f"selects by position ({', '.join(positional)}); name a doc-region"]

    markers: list[tuple[int, str, str]] = _markers(lines)

    def marker_index(option: str, kind: str, after: int) -> int | None:
        """The line of the marker that option names, past the line `after`."""
        name: str = options[option].split(f"doc-region-{kind} ", 1)[1]
        return next(
            (
                index
                for index, its_kind, its_name in markers
                if index > after and its_kind == kind and its_name == name
            ),
            None,
        )

    first: int = -1
    last: int = len(lines)
    if "start-after" in options:
        found: int | None = marker_index("start-after", "begin", -1)
        if found is None:
            return [f"no marker '{options['start-after']}'"]
        first = found
    if "end-before" in options:
        found = marker_index("end-before", "end", first)
        if found is None:
            return [f"no marker '{options['end-before']}' after the region's start"]
        last = found
    if first == -1 and last == len(lines):
        return []  # the whole file

    name: str = (options.get("start-after") or options["end-before"]).split(" ", 1)[1]
    inside: list[str] = [
        f"doc-region-{kind} {its_name}"
        for index, kind, its_name in markers
        if first < index < last
    ]
    if inside:
        return [f"region '{name}' would print the marker '{inside[0]}'"]
    elif not any(line.strip() for line in lines[first + 1 : last]):
        return [f"region '{name}' is empty"]
    else:
        return []


def check(book: pathlib.Path, skip_missing: bool) -> tuple[int, list[str]]:
    """The number of includes in a book's pages, and every problem found.

    Args:
        book: the directory that holds the pages (.rst and .md).
        skip_missing: pass over an include whose file is not there.
    """
    count: int = 0
    errors: list[str] = []
    named: dict[pathlib.Path, str] = {}
    for page in sorted([*book.rglob("*.rst"), *book.rglob("*.md")]):
        text: str = page.read_text()
        for directive in _DIRECTIVE.finditer(text):
            count += 1
            where: str = f"{page}:{text.count(chr(10), 0, directive.start()) + 1}"
            shown: str = directive["target"]
            # A path that starts with "/" is relative to the source directory.
            target: pathlib.Path = (
                book / shown[1:] if shown.startswith("/") else page.parent / shown
            ).resolve()
            if not target.is_file():
                if not skip_missing:
                    errors.append(f"{where}: {shown}: no such file")
                continue
            named[target] = shown
            options: dict[str, str] = {
                option["name"]: option["value"]
                for option in _OPTION.finditer(directive["options"])
            }
            errors += [
                f"{where}: {shown}: {problem}"
                for problem in _region_errors(target.read_text().splitlines(), options)
            ]
    for target, shown in sorted(named.items()):
        errors += [
            f"{shown}: {problem}"
            for problem in _name_errors(target.read_text().splitlines())
        ]
    return count, errors


def main() -> int:
    """Check each book named on the command line; see the module's docstring."""
    parser: argparse.ArgumentParser = argparse.ArgumentParser(
        description="Check that a Sphinx book includes code by named regions.",
    )
    parser.add_argument("book", nargs="+", type=pathlib.Path)
    parser.add_argument("--skip-missing", action="store_true")
    arguments: argparse.Namespace = parser.parse_args()
    status: int = 0
    for book in arguments.book:
        if not book.is_dir():
            raise SystemExit(f"check_sphinx_regions: no directory {book}")
        count: int
        errors: list[str]
        count, errors = check(book, arguments.skip_missing)
        for error in errors:
            print(error)
        print(f"{book}: {count} includes, {len(errors)} problems")
        if errors:
            status = 1
    return status


if __name__ == "__main__":
    sys.exit(main())
