#!/usr/bin/env python3
"""Point demos at a shared library .asm in place of their private copy.

For one step (a shared routine) and its list of demos, this:

- removes the private procedure from each demo's .asm (its comment block,
  label and body, up to the `jr $ra` that ends it), and its .data labels;
- renames the demo's `jal OLD` to `jal NEW` and the word OLD in its comments;
- adds the shared file to the `load:` line of the #CANONICAL block, which
  tools/check_asm_canonical.py reads;
- adds `-f SHARED` before `-f DEMO.asm` on each documented spimulator line of
  the demo's .c (BUILD AND RUN block).

Rows of the SYMBOL TABLE (global) naming a removed .data label are dropped.
The prose around the change is reviewed and edited by hand afterwards.  The
script is idempotent: a second run changes nothing.

Usage, from the repository root:
    python3 tasks/adhoc/multi-file-load/dedup.py STEP
    python3 tasks/adhoc/multi-file-load/dedup.py invocations

The second form adds the shared files to the example command lines in every
demo .asm header (see invocations()), after the steps have run.
"""

import dataclasses
import pathlib
import re
import sys

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
SRC: pathlib.Path = ROOT / "examples" / "src"


@dataclasses.dataclass(frozen=True)
class Step:
    """One shared routine and the demos that switch to it.

    Attributes:
        old: The label of the private copy in each demo.
        new: The label of the shared routine (its C name).
        prefix: The prefix of the private copy's internal labels.
        shared: The shared .asm, relative to examples/src.
        data_labels: The private copy's .data labels, removed with it.
        demos: The demos, as paths under examples/src without a suffix.
    """

    old: str
    new: str
    prefix: str
    shared: str
    data_labels: tuple[str, ...]
    demos: tuple[str, ...]


STEPS: dict[str, Step] = {
    "parse_int": Step(
        old="atoi",
        new="parse_int",
        prefix="atoi_",
        shared="string-to-int.asm",
        data_labels=(),
        demos=(
            "algorithms/binary-search/binary-search",
            "algorithms/fizzbuzz/fizzbuzz",
            "algorithms/pascals-triangle/pascals-triangle",
            "algorithms/sieve/sieve",
            "arguments/factor/factor",
            "arguments/gcd/gcd",
            "arguments/seq/seq",
            "recursion/fibonacci/fibonacci",
            "recursion/hanoi/hanoi",
            "recursion/queens/queens",
            "transforms/head/head",
            "transforms/tail/tail",
            "transforms/tail/tail-dynamic",
        ),
    ),
    "print_uint": Step(
        old="print_uint",
        new="print_uint",
        prefix="pu_",
        shared="print-uint.asm",
        data_labels=("digitsBuf",),
        demos=(
            "arguments/factorial/factorial",
            "fileio/cksum/cksum-1-stdin",
            "fileio/cksum/cksum",
            "fileio/cksum/cksum-core",
            "fileio/cksum/cksum-core-test",
        ),
    ),
    "print_double": Step(
        old="print_double",
        new="print_double",
        prefix="pd_",
        shared="print-double.asm",
        data_labels=("nanMsg", "infMsg"),
        demos=(
            "algorithms/rpn/rpn",
            "algorithms/rpn/rpn-eval",
            "algorithms/rpn/rpn-eval-test",
            "lang/calc/calc-sdt",
            "lang/calc/calc-tree",
            "lang/calc/calc-eval",
            "lang/calc/calc-eval-test",
        ),
    ),
    "comm_strcmp": Step(
        old="line_cmp",
        new="strcmp",
        prefix="lc_",
        shared="lib/libstr/libstr.asm",
        data_labels=(),
        demos=("fileio/comm/comm",),
    ),
}

# A label at the start of a line: `name:`.
LABEL: re.Pattern[str] = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*):")
# The instruction that returns from a procedure.
RETURN: re.Pattern[str] = re.compile(r"^\s+jr\s+\$ra\b")


def remove_procedure(lines: list[str], step: Step) -> list[str]:
    """Return LINES without the procedure step.old and its comment block.

    Args:
        lines: The .asm file's lines.
        step: The step naming the procedure and its internal-label prefix.

    Returns:
        The lines with the procedure removed (unchanged when it is absent).
    """
    starts: list[int] = [
        number for number, line in enumerate(lines) if line.startswith(f"{step.old}:")
    ]
    if not starts:
        return lines
    label: int = starts[0]
    first: int = label
    while first > 0 and lines[first - 1].startswith("#"):
        first -= 1
    last: int = label
    number: int = label + 1
    while number < len(lines):
        line: str = lines[number]
        match_label: re.Match[str] | None = LABEL.match(line)
        if match_label and not match_label.group(1).startswith(step.prefix):
            break
        if line.startswith("#"):
            break
        if RETURN.match(line):
            last = number
        number += 1
    while first > 0 and lines[first - 1].strip() == "":
        first -= 1
    return lines[:first] + lines[last + 1 :]


def remove_data(lines: list[str], step: Step) -> list[str]:
    """Return LINES without step's .data labels and their global-table rows.

    Args:
        lines: The .asm file's lines.
        step: The step naming the .data labels.

    Returns:
        The lines with each label's definition and table row removed.
    """
    kept: list[str] = []
    for line in lines:
        defines: bool = any(re.match(rf"^{label}:", line) for label in step.data_labels)
        # A global-table row: `#  name | label (.data) | ...`.
        row: bool = line.startswith("#  ") and any(
            re.search(rf"\|\s*{label}[ /(]", line) for label in step.data_labels
        )
        if not defines and not row:
            kept.append(line)
    return kept


def rename(lines: list[str], step: Step) -> list[str]:
    """Return LINES with `jal OLD` and the word OLD renamed to NEW.

    Args:
        lines: The .asm file's lines.
        step: The step naming the old and new labels.

    Returns:
        The renamed lines.
    """
    if step.old == step.new:
        return lines
    # The word OLD, not a longer label that starts with it (atoi_loop).
    word: re.Pattern[str] = re.compile(rf"\b{step.old}\b(?!_)")
    # An instruction line: code, the spaces before its comment, the comment.
    instruction: re.Pattern[str] = re.compile(r"^(\s+[^#\s][^#]*?)(\s+)(#.*)$")
    grow: int = len(step.new) - len(step.old)

    def rename_line(line: str) -> str:
        """Rename OLD in LINE, keeping an instruction's comment column."""
        found: re.Match[str] | None = instruction.match(line)
        if found is None or not word.search(found.group(1)):
            return word.sub(step.new, line)
        code: str = word.sub(step.new, found.group(1))
        spaces: str = " " * max(1, len(found.group(2)) - grow)
        return code + spaces + word.sub(step.new, found.group(3))

    return [rename_line(line) for line in lines]


def add_load(lines: list[str], shared: str) -> list[str]:
    """Return LINES with SHARED on the #CANONICAL block's load: line.

    Args:
        lines: The .asm file's lines.
        shared: The shared file, relative to the demo's directory.

    Returns:
        The lines with the load: line added or extended.
    """
    loads: list[int] = [
        number for number, line in enumerate(lines) if line.startswith("#  load: ")
    ]
    if loads:
        files: list[str] = lines[loads[0]].removeprefix("#  load: ").split()
        if shared in files:
            return lines
        return [
            *lines[: loads[0]],
            "#  load: " + " ".join([*files, shared]),
            *lines[loads[0] + 1 :],
        ]
    blocks: list[int] = [
        number for number, line in enumerate(lines) if line.startswith("#CANONICAL")
    ]
    if not blocks:
        return lines
    return [
        *lines[: blocks[0] + 1],
        f"#  load: {shared}",
        *lines[blocks[0] + 1 :],
    ]


def add_to_commands(text: str, demo: str, shared: str) -> str:
    """Return the .c TEXT with `-f SHARED` on each documented spimulator line.

    Args:
        text: The demo's .c source.
        demo: The demo's file name without suffix.
        shared: The shared file, relative to the demo's directory.

    Returns:
        The text with the spimulator lines extended.
    """
    # `spimulator -f DEMO.asm` or `spimulator-python -f DEMO.asm` (and the
    # numbered versions, DEMO-1.asm), not yet loading SHARED.
    command: re.Pattern[str] = re.compile(
        rf"((?:\$ )?spimulator(?:-\w+)? )((?:-f \S+ )*?)(-f {re.escape(demo)}(?:-\d+)?\.asm)",
    )

    def extend(found: re.Match[str]) -> str:
        """Insert -f SHARED after the files the line already loads first."""
        if f"-f {shared} " in found.group(2):
            return found.group(0)
        return f"{found.group(1)}{found.group(2)}-f {shared} {found.group(3)}"

    return command.sub(extend, text)


def invocations() -> None:
    """Add each demo's shared files to the invocation lines of its .asm header.

    The files are those of the demo's `load:` line; the header's example
    command lines (`#   spimulator -f DEMO.asm 5`) gain `-f SHARED` the way
    the .c's documented commands do.
    """
    for asm in sorted(SRC.rglob("*.asm")):
        text: str = asm.read_text()
        loads: list[str] = [
            shared
            for line in text.split("\n")
            if line.startswith("#  load: ")
            for shared in line.removeprefix("#  load: ").split()
        ]
        for shared in loads:
            text = add_to_commands(text, asm.stem, shared)
        asm.write_text(text)


def main(argv: list[str]) -> int:
    """Apply the step named on the command line to its demos.

    Args:
        argv: The command-line arguments after the program name.

    Returns:
        The exit status.
    """
    if argv[0] == "invocations":
        invocations()
        return 0
    step: Step = STEPS[argv[0]]
    for demo in step.demos:
        asm: pathlib.Path = SRC / f"{demo}.asm"
        c_source: pathlib.Path = SRC / f"{demo}.c"
        depth: int = len(pathlib.Path(demo).parts) - 1
        shared: str = "../" * depth + step.shared
        lines: list[str] = asm.read_text().split("\n")
        lines = add_load(
            rename(remove_data(remove_procedure(lines, step), step), step),
            shared,
        )
        asm.write_text("\n".join(lines))
        c_source.write_text(
            add_to_commands(c_source.read_text(), pathlib.Path(demo).name, shared),
        )
        print(f"{demo}: done")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
