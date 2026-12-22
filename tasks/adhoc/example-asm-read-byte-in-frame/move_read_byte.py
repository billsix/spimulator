#!/usr/bin/env python3
"""Move the transforms' read byte `c` from `.data` into main's stack frame.

Each listed demo keeps the C's `char c` (whose address goes to `os_read`) in
`.data` as `oneByte`.  For each file this script:

- drops the `oneByte:    .space 1` line and the global SYMBOL TABLE row for `c`;
- adds a row for `c` at `-N($fp)` to main's SYMBOL TABLE, after its lowest slot;
- rewrites `la $a1, oneByte` as `addiu $a1, $fp, -N` and `lb`/`lbu` of
  `oneByte` as a load of `-N($fp)`, keeping the comment column;
- grows main's frame from `old` to `new` bytes when the slot is new (prologue
  and every epilogue between `main:` and the next routine's SYMBOL TABLE).

The prose in each file's header is edited by hand.  Paths are relative to the
repository root, found from this file's location.  Running it twice changes
nothing the second time (a file without `oneByte` is skipped).
"""

import dataclasses
import pathlib
import re


@dataclasses.dataclass(frozen=True)
class Plan:
    """Where one demo's `c` goes.

    Attributes:
        path: the `.asm` file, relative to `examples/src/transforms`.
        slot: the positive offset N of `c`'s slot, `-N($fp)`.
        old_frame: main's frame size before the change.
        new_frame: main's frame size after it (equal when a slot was unused).
    """

    path: str
    slot: int
    old_frame: int
    new_frame: int


PLANS: list[Plan] = [
    Plan(path="base64/base64.asm", slot=36, old_frame=32, new_frame=36),
    Plan(path="cut/cut.asm", slot=36, old_frame=32, new_frame=36),
    Plan(path="expand/expand.asm", slot=20, old_frame=16, new_frame=20),
    Plan(path="head/head.asm", slot=32, old_frame=32, new_frame=32),
    Plan(path="nl/nl.asm", slot=28, old_frame=24, new_frame=28),
    Plan(path="od/od.asm", slot=28, old_frame=24, new_frame=28),
    Plan(path="rev/rev.asm", slot=24, old_frame=20, new_frame=24),
    Plan(path="tac/tac.asm", slot=32, old_frame=32, new_frame=32),
    Plan(path="tail/tail.asm", slot=36, old_frame=32, new_frame=36),
    Plan(path="tail/tail-dynamic.asm", slot=44, old_frame=44, new_frame=44),
    Plan(path="uniq/uniq.asm", slot=20, old_frame=16, new_frame=20),
]

# An instruction line: leading spaces, the instruction, spaces, then `#` and
# the comment (group 1 = indent + instruction + padding, group 2 = comment).
INSTRUCTION_WITH_COMMENT: re.Pattern[str] = re.compile(r"^(\s+\S[^#]*?\s+)(#.*)$")

# A load of the byte label: `lb`/`lbu`, a register, then `oneByte`.
LOAD_OF_ONE_BYTE: re.Pattern[str] = re.compile(r"^(\s+)(lbu?) (\$\w+), oneByte\b")

# A SYMBOL TABLE row whose memory addr is a frame slot, `-N($fp)`; group 1 = N.
FRAME_SLOT_ROW: re.Pattern[str] = re.compile(r"^#  [^|]*\| -(\d+)\(\$fp\)")


def with_comment_column(old_line: str, instruction: str) -> str:
    """Return `instruction` padded so its comment stays in `old_line`'s column.

    Args:
        old_line: the line being replaced, an instruction with a `#` comment.
        instruction: the new instruction text, indentation included.

    Returns:
        The new line, keeping the old comment (or no comment if it had none).

    >>> with_comment_column("        la $a1, x    # c", "        addiu $a1, $fp, -8")
    '        addiu $a1, $fp, -8 # c'
    """
    match INSTRUCTION_WITH_COMMENT.match(old_line):
        case None:
            return instruction
        case found:
            width: int = len(found.group(1))
            return instruction.ljust(width - 1) + " " + found.group(2)


def row_like(template: str, cells: list[str]) -> str:
    """Return a SYMBOL TABLE row with `template`'s column widths.

    Args:
        template: an existing row of the same table.
        cells: the six cell values, left to right; the bytes cell is centred
            the way the tables write it (`   1   `).

    Returns:
        The new row; the last cell is not padded.
    """
    widths: list[int] = [len(cell) for cell in template.split("|")]
    parts: list[str] = [
        ("#  " + cells[0]).ljust(widths[0]),
        (" " + cells[1]).ljust(widths[1]),
        (" " + cells[2]).ljust(widths[2]),
        (" " + cells[3]).ljust(widths[3]),
        cells[4].center(widths[4]),
        " " + cells[5],
    ]
    return "|".join(parts)


def frame_line(line: str, plan: Plan) -> str:
    """Rewrite one prologue or epilogue line of main for the new frame size.

    Args:
        line: a line between `main:` and the next routine.
        plan: the file's plan.

    Returns:
        The line with `old_frame` (and its `$ra`/`$fp` save offsets) changed
        to `new_frame`, or the line unchanged.
    """
    old: int = plan.old_frame
    new: int = plan.new_frame
    rewrites: list[tuple[str, str]] = [
        (f"addiu $sp, $sp, -{old}", f"addiu $sp, $sp, -{new}"),
        (f"addiu $sp, $sp, {old}", f"addiu $sp, $sp, {new}"),
        (f"addiu $fp, $sp, {old}", f"addiu $fp, $sp, {new}"),
        (f"sw $ra, {old - 4}($sp)", f"sw $ra, {new - 4}($sp)"),
        (f"sw $fp, {old - 8}($sp)", f"sw $fp, {new - 8}($sp)"),
        (f"sw $fp, {old - 4}($sp)", f"sw $fp, {new - 4}($sp)"),
    ]
    instruction: str = line.split("#", maxsplit=1)[0].strip()
    for before, after in rewrites:
        if instruction == before:
            indent: str = line[: len(line) - len(line.lstrip())]
            return with_comment_column(line, indent + after)
    return line


def convert(text: str, plan: Plan) -> str:
    """Return the file text with `c` moved into main's frame.

    Args:
        text: the `.asm` file's contents.
        plan: where `c` goes.

    Returns:
        The converted text.

    Raises:
        ValueError: when main's SYMBOL TABLE has no frame-slot row.
    """
    lines: list[str] = text.split("\n")
    slot: str = f"-{plan.slot}($fp)"
    main_start: int = lines.index("main:")
    main_end: int = next(
        (
            index
            for index in range(main_start, len(lines))
            if "SYMBOL TABLE (routine:" in lines[index]
        ),
        len(lines),
    )
    table_start: int = next(
        index
        for index, line in enumerate(lines)
        if "SYMBOL TABLE (routine: main)" in line
    )
    slot_rows: list[int] = [
        index
        for index in range(table_start, main_start)
        if FRAME_SLOT_ROW.match(lines[index])
        and not lines[index].startswith("#  (saved")
    ]
    if not slot_rows:
        message: str = f"{plan.path}: main's table has no frame-slot row"
        raise ValueError(message)
    lowest: int = max(
        slot_rows,
        key=lambda index: int(FRAME_SLOT_ROW.match(lines[index]).group(1)),
    )
    new_row: str = row_like(
        lines[lowest],
        [
            "c",
            slot,
            "—",
            "char",
            "1",
            "read byte's stack slot; &c passed to os_read",
        ],
    )
    output: list[str] = []
    for index, line in enumerate(lines):
        in_main: bool = main_start <= index < main_end
        load: re.Match[str] | None = LOAD_OF_ONE_BYTE.match(line)
        if line.startswith("oneByte:"):
            continue
        if line.startswith("#  c ") and "oneByte (.data)" in line:
            continue
        if "la $a1, oneByte" in line:
            indent: str = line[: len(line) - len(line.lstrip())]
            output.append(
                with_comment_column(line, f"{indent}addiu $a1, $fp, -{plan.slot}"),
            )
        elif load is not None:
            output.append(
                with_comment_column(
                    line,
                    f"{load.group(1)}{load.group(2)} {load.group(3)}, {slot}",
                ),
            )
        elif in_main:
            output.append(frame_line(line, plan))
        else:
            output.append(line)
        if index == lowest:
            output.append(new_row)
    return "\n".join(output)


def main() -> None:
    """Convert every planned file that still has `oneByte`."""
    root: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
    transforms: pathlib.Path = root / "examples" / "src" / "transforms"
    for plan in PLANS:
        path: pathlib.Path = transforms / plan.path
        text: str = path.read_text()
        if "oneByte" not in text:
            print(f"skip {plan.path} (already converted)")
            continue
        path.write_text(convert(text, plan))
        print(f"converted {plan.path}")


if __name__ == "__main__":
    main()
