"""Remove the teaching mode's unreached level-2 template branches.

Every `if (level >= 2) { ... }` block in src/explain.c is deleted, and
the `level` parameter that only those blocks read is dropped from the
templates and their calls. Running it a second time changes nothing.
The compiler (-Werror, -Wunused-function) then names the helpers that
lost their last caller; those are removed by hand.

Run from anywhere in the repository:
    python3 tasks/adhoc/explain-remove-unreached-template-branches/remove_level_branches.py
"""

import pathlib
import re

REPOSITORY_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
SOURCE: pathlib.Path = REPOSITORY_ROOT / "src" / "explain.c"
GUARD: str = "if (level >= 2) {"


def remove_guarded_blocks(text: str) -> tuple[str, int]:
    """Delete each guarded block, with the line it starts on.

    Args:
        text: The C source.

    Returns:
        The source without the blocks, and how many were removed.

    Raises:
        ValueError: A block is followed by `else`, which this script does
            not handle.

    Example:
        >>> remove_guarded_blocks("a;\\n  if (level >= 2) {\\n    b();\\n  }\\nc;\\n")
        ('a;\\nc;\\n', 1)
    """
    removed: int = 0
    while (start := text.find(GUARD)) != -1:
        depth: int = 0
        end: int = start + len(GUARD) - 1
        for position in range(end, len(text)):
            match text[position]:
                case "{":
                    depth += 1
                case "}":
                    depth -= 1
                case _:
                    pass
            if depth == 0:
                end = position + 1
                break
        if text[end:].lstrip().startswith("else"):
            raise ValueError(f"an else follows the block at offset {start}")
        line_start: int = text.rfind("\n", 0, start) + 1
        line_end: int = text.find("\n", end) + 1
        text = text[:line_start] + text[line_end:]
        removed += 1
    return text, removed


def drop_level_parameter(text: str) -> str:
    """Drop `level` from the templates' signatures and calls.

    Args:
        text: The C source, after the guarded blocks are gone.

    Returns:
        The source with no `level` parameter or argument.

    Example:
        >>> drop_level_parameter("f(int level, int x); f(level, 1); g(int level); g(level);")
        'f(int x); f(1); g(void); g();'
    """
    text = re.sub(r"\(int level\)", "(void)", text)
    text = re.sub(r"\(\s*int level,\s*", "(", text)
    text = re.sub(r"\(level\)", "()", text)
    text = re.sub(r"\(\s*level,\s*", "(", text)
    return text.replace("render_dispatch(1, instruction)", "render_dispatch(instruction)")


def main() -> None:
    """Rewrite src/explain.c in place and report what changed."""
    original: str = SOURCE.read_text()
    without_blocks, removed = remove_guarded_blocks(original)
    result: str = drop_level_parameter(without_blocks)
    SOURCE.write_text(result)
    print(f"{removed} guarded blocks removed; {len(original.splitlines()) - len(result.splitlines())} lines fewer")


if __name__ == "__main__":
    main()
