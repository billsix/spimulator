"""Repoint the pgu book's stale line-range includes at the code they meant.

For each ``.. literalinclude::`` with a ``:lines:`` option whose text changed
since the option was written (see ``check_line_ranges.py``), the old and new
versions of the included file are aligned line by line with difflib. The new
range runs from the new position of the first old line in the range that still
exists to the new position of the last one. The option becomes
``:start-at:``/``:end-at:`` on those lines' text when each is unique in the
file, so a later edit to the file cannot move the range again; otherwise a new
``:lines:``.

Prints each change (old first/last line, new first/last line) for review.
A second run changes nothing: a range whose text did not change is skipped,
and a page without ``:lines:`` options has nothing to do.
"""

import difflib
import pathlib
import re

from check_line_ranges import REPOSITORY, SOURCE, git, selected


def new_position(old: list[str], new: list[str], index: int, *, at_start: bool) -> int:
    """Where old line INDEX went in NEW, as the boundary of a range.

    An unchanged line maps to itself. A line in a rewritten stretch maps to
    that stretch's first new line when it starts a range, its last when it
    ends one, so the range keeps the whole rewritten stretch.

    Args:
        old: the old lines.
        new: the new lines.
        index: the old line.
        at_start: True for a range's first line, False for its last.

    Returns:
        int: the new line's index.

    >>> new_position(["a", "b", "c"], ["a", "x", "y", "c"], 1, at_start=False)
    2
    >>> new_position(["a", "b", "c"], ["a", "x", "y", "c"], 1, at_start=True)
    1
    """
    matcher: difflib.SequenceMatcher[str] = difflib.SequenceMatcher(
        None,
        old,
        new,
        autojunk=False,
    )
    for tag, old_first, old_end, new_first, new_end in matcher.get_opcodes():
        if not old_first <= index < old_end:
            continue
        match tag:
            case "equal":
                return new_first + index - old_first
            case "replace":
                return new_first if at_start else new_end - 1
            case "delete":
                return new_first if at_start else new_first - 1
            case _:
                continue
    raise ValueError(f"line {index} is in no opcode")


def first_containing(lines: list[str], text: str, after: int) -> int | None:
    """The first line at or after AFTER that contains TEXT, as Sphinx searches.

    Args:
        lines: the file's lines.
        text: the string.
        after: the first line to look at.

    Returns:
        int | None: the line's index, or None.

    >>> first_containing(["# main: x", "main:", "  jr $ra"], "main:", 0)
    0
    """
    return next(
        (index for index in range(after, len(lines)) if text in lines[index]),
        None,
    )


def anchor(lines: list[str], index: int, after: int) -> str | None:
    """Line INDEX's text, when Sphinx's search from AFTER would stop on it.

    Args:
        lines: the file's lines.
        index: the line.
        after: where the search starts.

    Returns:
        str | None: the stripped text, or None when it is short or an earlier
        line from AFTER on also contains it.

    >>> anchor(["# main: start", "main:", "  li $v0, 10"], 1, 0) is None
    True
    >>> anchor(["main:", "  li $v0, 10"], 1, 0)
    'li $v0, 10'
    """
    text: str = lines[index].strip()
    if len(text) < 4 or first_containing(lines, text, after) != index:
        return None
    return text


def new_options(old_text: str, new_text: str, spec: str) -> list[str] | None:
    """The options that select, in NEW_TEXT, what SPEC selected in OLD_TEXT.

    Args:
        old_text: the file when the spec was written.
        new_text: the file now.
        spec: the old ``:lines:`` spec (one range).

    Returns:
        list[str] | None: the option lines, or None when nothing maps.
    """
    bounds: list[str] = spec.split("-")
    first: int = int(bounds[0]) - 1
    last: int = int(bounds[-1]) - 1
    old: list[str] = old_text.splitlines()
    new: list[str] = new_text.splitlines()
    start: int = new_position(old, new, first, at_start=True)
    end: int = new_position(old, new, last, at_start=False)
    if end < start:
        return None
    start_text: str | None = anchor(new, start, 0)
    end_text: str | None = anchor(new, end, start + 1)
    if start_text is not None and start != end:
        if end_text is not None:
            return [f"   :start-at: {start_text}", f"   :end-at: {end_text}"]
        following: int = end + 1
        while following < len(new) and new[following].strip() == "":
            following += 1
        if following < len(new):
            before_text: str | None = anchor(new, following, start + 1)
            if before_text is not None:
                return [f"   :start-at: {start_text}", f"   :end-before: {before_text}"]
    if start == end:
        return [f"   :lines: {start + 1}"]
    return [f"   :lines: {start + 1}-{end + 1}"]


def main() -> None:
    """Rewrite each stale range's option and print the change."""
    for page in sorted(SOURCE.glob("*.rst")):
        lines: list[str] = page.read_text().splitlines()
        for number in range(len(lines) - 1, -1, -1):
            include: re.Match[str] | None = re.match(
                r"\.\. literalinclude:: (\S+)",
                lines[number],
            )
            if include is None:
                continue
            offset: int = number + 1
            while offset < len(lines) and not lines[offset].startswith("   :lines:"):
                if not lines[offset].startswith("   :"):
                    break
                offset += 1
            if offset >= len(lines) or not lines[offset].startswith("   :lines:"):
                continue
            spec: str = lines[offset].split(":lines:")[1].strip()
            target: pathlib.Path = (page.parent / include.group(1)).resolve()
            relative: str = str(target.relative_to(REPOSITORY))
            commit: str = git(
                "blame",
                "--porcelain",
                "-L",
                f"{offset + 1},{offset + 1}",
                "--",
                str(page.relative_to(REPOSITORY)),
            ).split()[0]
            old_text: str = git("show", f"{commit}:{relative}")
            new_text: str = target.read_text()
            if selected(new_text, spec) == selected(old_text, spec):
                continue
            replacement: list[str] | None = new_options(old_text, new_text, spec)
            old_block: list[str] = selected(old_text, spec)
            if replacement is None:
                print(f"UNMAPPED {page.name}:{offset + 1} {relative} {spec}")
                continue
            lines[offset : offset + 1] = replacement
            print(f"{page.name}:{offset + 1} {relative} {spec}")
            print(f"    was: {old_block[0].strip()!r} .. {old_block[-1].strip()!r}")
            print(f"    now: {' | '.join(option.strip() for option in replacement)}")
        page.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
