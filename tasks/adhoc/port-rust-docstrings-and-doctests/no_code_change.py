#!/usr/bin/env python3
"""Show that the Rust port's code is the same as at a base revision.

For every ``port/rust/src/*.rs`` the script takes the file at the base
revision and in the working tree, removes the doc comments (``///`` and
``//!`` lines) and the trailing ``#[cfg(test)]`` module, formats both with
rustfmt (a doc comment on a field can make rustfmt lay an enum variant out on
several lines), and compares the two texts.  It prints one line per file and
exits 1 if any differ.

Run from anywhere::

    python3 tasks/adhoc/port-rust-docstrings-and-doctests/no_code_change.py master
"""

import pathlib
import subprocess
import sys

REPOSITORY_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
SOURCE_DIRECTORY: str = "port/rust/src"


def code_only(text: str) -> str:
    """Remove the doc comments and the trailing test module, then format.

    Args:
        text: A Rust source file.

    Returns:
        The remaining code as rustfmt lays it out.

    >>> code_only("//! M.\\n/// F.\\nfn f() {}\\n\\n#[cfg(test)]\\nmod tests {}\\n")
    'fn f() {}\\n'
    """
    kept: list[str] = []
    for line in text.splitlines():
        if line == "#[cfg(test)]":
            break
        if not line.lstrip().startswith(("///", "//!")):
            kept.append(line)
    return subprocess.run(
        [
            "rustfmt",
            "--edition",
            "2021",
            "--config",
            "max_width=100",
            "--emit",
            "stdout",
        ],
        input="\n".join(kept) + "\n",
        check=True,
        capture_output=True,
        text=True,
    ).stdout


def main() -> int:
    """Compare every source file with the revision named on the command line.

    Returns:
        0 when every file's code is unchanged, 1 otherwise.
    """
    revision: str = sys.argv[1]
    status: int = 0
    for path in sorted((REPOSITORY_ROOT / SOURCE_DIRECTORY).glob("*.rs")):
        name: str = str(path.relative_to(REPOSITORY_ROOT))
        before: str = subprocess.run(
            ["git", "-C", str(REPOSITORY_ROOT), "show", f"{revision}:{name}"],
            check=True,
            capture_output=True,
            text=True,
        ).stdout
        same: bool = code_only(before) == code_only(path.read_text(encoding="utf-8"))
        print(f"{'same' if same else 'DIFFERENT'}  {name}")
        if not same:
            status = 1
    return status


if __name__ == "__main__":
    sys.exit(main())
