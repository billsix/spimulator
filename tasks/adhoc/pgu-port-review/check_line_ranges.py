"""Report each line-range ``literalinclude`` in the pgu book whose lines moved.

For every ``.. literalinclude::`` with a ``:lines:`` option in
``pgu/docs/source/*.rst``, the text those lines held when the option was last
written (``git blame`` on the option's line) is compared with the text they
hold now. A range whose text changed is reported with the range where the old
text now sits, if it still exists unchanged.

Run from anywhere; it reads only.
"""

import pathlib
import re
import subprocess

REPOSITORY: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
SOURCE: pathlib.Path = REPOSITORY / "pgu" / "docs" / "source"


def git(*arguments: str) -> str:
    """Run git in the repository and return its output.

    Args:
        *arguments: the git arguments.

    Returns:
        str: standard output.
    """
    return subprocess.run(
        ["git", "-C", str(REPOSITORY), *arguments],
        check=True,
        capture_output=True,
        text=True,
    ).stdout


def selected(text: str, spec: str) -> list[str]:
    """The lines a ``:lines:`` spec selects.

    Args:
        text: the file's text.
        spec: the spec, such as ``3-5,9``.

    Returns:
        list[str]: the selected lines.

    >>> selected("a\\nb\\nc\\nd", "2-3")
    ['b', 'c']
    >>> selected("a\\nb\\nc\\nd", "4,1")
    ['d', 'a']
    """
    lines: list[str] = text.splitlines()
    chosen: list[str] = []
    for part in spec.split(","):
        bounds: list[str] = part.strip().split("-")
        first: int = int(bounds[0])
        last: int = int(bounds[1]) if len(bounds) == 2 and bounds[1] else first
        chosen.extend(lines[first - 1 : last])
    return chosen


def find(text: str, block: list[str]) -> str | None:
    """Where BLOCK occurs in TEXT as consecutive lines, as a spec.

    Args:
        text: the file's text.
        block: the lines to find.

    Returns:
        str | None: ``first-last`` (1-based), or None when absent or ambiguous.

    >>> find("x\\na\\nb\\ny", ["a", "b"])
    '2-3'
    """
    lines: list[str] = text.splitlines()
    starts: list[int] = [
        index
        for index in range(len(lines) - len(block) + 1)
        if lines[index : index + len(block)] == block
    ]
    match starts:
        case [start]:
            return f"{start + 1}-{start + len(block)}"
        case _:
            return None


def main() -> None:
    """Print one line per changed range, then a count."""
    changed: int = 0
    total: int = 0
    for page in sorted(SOURCE.glob("*.rst")):
        page_lines: list[str] = page.read_text().splitlines()
        for number, line in enumerate(page_lines):
            include: re.Match[str] | None = re.match(
                r"\.\. literalinclude:: (\S+)", line
            )
            if include is None:
                continue
            options: list[tuple[int, str]] = []
            for offset, option in enumerate(page_lines[number + 1 :], start=number + 1):
                if not option.startswith("   :"):
                    break
                options.append((offset, option))
            spec_lines: list[tuple[int, str]] = [
                (offset, option.split(":lines:")[1].strip())
                for offset, option in options
                if ":lines:" in option
            ]
            if not spec_lines:
                continue
            total += 1
            offset, spec = spec_lines[0]
            target: pathlib.Path = (page.parent / include.group(1)).resolve()
            relative: str = str(target.relative_to(REPOSITORY))
            blame: str = git(
                "blame",
                "--porcelain",
                "-L",
                f"{offset + 1},{offset + 1}",
                "--",
                str(page.relative_to(REPOSITORY)),
            )
            commit: str = blame.split()[0]
            try:
                then: str = git("show", f"{commit}:{relative}")
            except subprocess.CalledProcessError:
                print(
                    f"{page.name}:{offset + 1} {relative} {spec}: not in {commit[:8]}"
                )
                changed += 1
                continue
            now: str = target.read_text()
            old_block: list[str] = selected(then, spec)
            if selected(now, spec) == old_block:
                continue
            changed += 1
            print(
                f"{page.name}:{offset + 1} {relative} {spec} (written {commit[:8]}):"
                f" now at {find(now, old_block)}",
            )
    print(f"{changed} of {total} line ranges changed")


if __name__ == "__main__":
    main()
