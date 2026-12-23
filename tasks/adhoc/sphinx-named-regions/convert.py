"""Give every include of the pgu book that selects by position a named doc-region.

For each row of REGIONS it puts `doc-region-begin NAME` above the first line and
`doc-region-end NAME` below the last, in the example's own comment syntax, and makes
the include name the region.  A second run finds nothing to do.

It prints each listing whose text changes, which must be only those whose edges
REGIONS moves on purpose (marked `moved`).
"""

import difflib
import pathlib

from slices import BOOK, ROOT, Include, bounds, by_position, includes, shown

SRC: pathlib.Path = ROOT / "examples" / "src"

# target, lines it shows today: (first, last, name).  The numbers are those of the
# files before this script ran; "moved" rows start or end at a whole statement
# where the old include cut one, or showed the wrong lines.
REGIONS: dict[tuple[str, int, int], tuple[int, int, str]] = {
    ("intro/exit/exit.c", 66, 66): (66, 66, "start"),
    ("intro/helloworld/helloworld.asm", 77, 83): (76, 83, "main"),
    ("intro/print1through10/print1through10.c", 50, 62): (50, 62, "start"),
    ("intro/print1through10/print1through10.asm", 83, 119): (82, 119, "main"),
    ("intro/increment-ints/increment-ints.c", 51, 63): (51, 63, "start"),
    # moved: ended on the comment of the next statement.
    ("intro/increment-ints/increment-ints-1.asm", 76, 95): (
        76,
        93,
        "print pre-increment",
    ),
    ("intro/yes/yes.c", 57, 59): (57, 59, "start"),
    ("intro/yes/yes.asm", 66, 72): (65, 72, "main"),
    ("algorithms/fizzbuzz/fizzbuzz.c", 70, 98): (70, 98, "my_main"),
    # moved: began in the prologue and ended after the first branch.
    ("algorithms/fizzbuzz/fizzbuzz.asm", 101, 137): (119, 157, "fizz buzz ladder"),
    ("algorithms/sieve/sieve.c", 73, 115): (73, 115, "my_main"),
    ("algorithms/sieve/sieve.asm", 94, 137): (94, 137, "allocate and mark"),
    ("algorithms/bubble-sort/bubble-sort.c", 98, 129): (98, 129, "my_main"),
    ("algorithms/bubble-sort/bubble-sort.asm", 90, 111): (90, 111, "read loop"),
    ("algorithms/binary-search/binary-search.c", 126, 150): (126, 150, "my_main"),
    # moved: began and ended inside a statement.
    ("algorithms/binary-search/binary-search.asm", 241, 251): (
        239,
        255,
        "compare and halve",
    ),
    ("transforms/tr/tr.c", 54, 62): (54, 62, "start"),
    # moved: ended on a label.
    ("transforms/tr/tr.asm", 57, 83): (56, 81, "main loop"),
    ("transforms/rot13/rot13.c", 82, 94): (82, 94, "start"),
    # moved: left out the jump that closes the loop.
    ("transforms/rot13/rot13.asm", 59, 102): (58, 103, "main loop"),
    ("transforms/head/head.c", 68, 111): (68, 111, "my_main"),
    ("transforms/head/head.asm", 176, 197): (176, 197, "read loop"),
    ("transforms/rev/rev.c", 72, 119): (72, 119, "my_main"),
    ("transforms/rev/rev.asm", 92, 135): (91, 135, "main to flush"),
    ("transforms/expand/expand.c", 61, 113): (61, 113, "my_main"),
    # moved: left out the test of the read's result.
    ("transforms/expand/expand.asm", 76, 114): (75, 115, "main to first read"),
    ("transforms/uniq/uniq.c", 79, 123): (79, 123, "my_main"),
    # moved: ended inside the newline case.
    ("transforms/uniq/uniq.asm", 81, 123): (80, 125, "main to newline"),
    ("transforms/nl/nl.c", 64, 114): (64, 114, "my_main"),
    # moved: ended inside a statement.
    ("transforms/nl/nl.asm", 69, 119): (68, 123, "main to line number"),
    ("transforms/base64/base64.c", 63, 136): (63, 136, "my_main"),
    # moved: ended on a blank line.
    ("transforms/base64/base64.asm", 75, 124): (74, 123, "main to first byte"),
    ("transforms/tac/tac.c", 55, 133): (55, 133, "my_main"),
    # moved: ended inside a statement.
    ("transforms/tac/tac.asm", 79, 132): (78, 134, "main to buffer growth"),
    ("transforms/wc/wc.c", 62, 112): (62, 112, "my_main"),
    ("transforms/wc/wc.asm", 114, 203): (113, 203, "main"),
    ("fileio/cat/cat.c", 64, 102): (64, 102, "my_main"),
    # moved: left out the jump that closes the loop.
    ("fileio/cat/cat.asm", 133, 149): (133, 150, "read loop"),
    ("fileio/cp/cp.c", 52, 89): (52, 89, "my_main"),
    ("fileio/cp/cp.asm", 98, 116): (98, 116, "open both files"),
    ("fileio/cksum/cksum.asm", 201, 215): (201, 215, "byte loop"),
    ("fileio/touch/touch.c", 62, 78): (62, 78, "my_main"),
    ("fileio/touch/touch.asm", 75, 108): (74, 108, "main"),
    # moved: left out the function's closing brace.
    ("fileio/comm/comm.c", 79, 146): (79, 147, "my_main"),
    ("arguments/echo/echo.c", 65, 76): (65, 76, "my_main"),
    # moved: began in the data and ended inside a statement.
    ("arguments/echo/echo.asm", 91, 122): (94, 133, "argv loop"),
    ("arguments/factorial/factorial.c", 78, 89): (78, 89, "my_main"),
    # moved: ended on a blank line.
    ("arguments/factorial/factorial.asm", 105, 188): (104, 187, "main and loop"),
    ("arguments/gcd/gcd.c", 80, 93): (80, 93, "my_main"),
    ("arguments/gcd/gcd.asm", 175, 187): (175, 187, "gcd loop"),
    ("arguments/factor/factor.c", 47, 91): (47, 91, "my_main"),
    # moved: ended on the comment of statements it did not show.
    ("arguments/factor/factor.asm", 78, 131): (77, 137, "main to print factor"),
    ("arguments/seq/seq.c", 62, 81): (62, 81, "my_main"),
    ("arguments/seq/seq.asm", 101, 152): (100, 152, "main to print number"),
    ("arguments/tee/tee.c", 81, 119): (81, 119, "my_main"),
    # moved: ended inside a statement.
    ("arguments/tee/tee.asm", 126, 184): (125, 189, "main to first read"),
    ("recursion/fibonacci/fibonacci.asm", 258, 289): (258, 289, "fib_rec"),
    # moved: ended on a blank line.
    ("recursion/hanoi/hanoi.c", 91, 101): (91, 100, "hanoi"),
    ("recursion/hanoi/hanoi.asm", 166, 216): (166, 215, "hanoi"),
    ("recursion/queens/queens.c", 103, 117): (103, 116, "solve"),
    # moved: ended on a label.
    ("recursion/queens/queens.asm", 174, 229): (174, 233, "solve"),
    # The tests after these two repeat the pattern.
    ("lib/libctype-demo/ctype-demo.c", 52, 65): (52, 65, "first tests"),
    ("lib/libctype-demo/ctype-demo.asm", 69, 99): (68, 98, "first test"),
    ("lib/libstdlib-demo/bsearch-demo.asm", 109, 113): (109, 113, "int_cmp"),
    # moved: ended on the comment of the next instruction.
    ("lib/libstdlib/libstdlib.asm", 349, 371): (349, 373, "bsearch loop"),
    ("lib/libstdlib-demo/atexit-demo.c", 39, 55): (39, 55, "handlers and start"),
    # moved: showed a comment and `.text`, not the loop.
    ("lib/libstdlib/libstdlib.asm", 408, 420): (504, 527, "exit loop"),
}

# The book quotes the narration of these with line numbers, so the begin marker
# takes the place of a blank line and no instruction moves.
KEEP_LINE_NUMBERS: frozenset[str] = frozenset(
    {
        "intro/print1through10/print1through10.asm",
        "recursion/fibonacci/fibonacci.asm",
    }
)


def _insert_markers(
    target: pathlib.Path, regions: list[tuple[int, int, str]]
) -> None:
    """Write each region's two markers into target, last region first."""
    comment: str = "//" if target.suffix == ".c" else "#"
    lines: list[str] = target.read_text().splitlines()
    for first, last, name in sorted(regions, reverse=True):
        if any(line.endswith(f"doc-region-begin {name}") for line in lines):
            continue
        begin: str = f"{comment} doc-region-begin {name}"
        lines.insert(last, f"{comment} doc-region-end {name}")
        if str(target.relative_to(SRC)) in KEEP_LINE_NUMBERS:
            blank: int = max(i for i in range(first - 1) if not lines[i])
            del lines[blank]
            lines.insert(first - 2, begin)
        else:
            lines.insert(first - 1, begin)
    target.write_text("\n".join(lines) + "\n")


def main() -> None:
    """Convert the book; see the module's docstring."""
    page: pathlib.Path = BOOK / "examplesap.rst"
    before: list[Include] = [i for i in includes(page) if by_position(i)]
    old_text: list[list[str]] = [shown(include) for include in before]
    text: str = page.read_text()
    markers: dict[pathlib.Path, list[tuple[int, int, str]]] = {}
    for include in reversed(before):
        target: str = str(include.target.relative_to(SRC))
        first: int
        last: int
        first, last = bounds(include)
        name: str
        if target == "intro/helloworld/helloworld.c":
            name = "main"  # it has its markers
        else:
            region: tuple[int, int, str] = REGIONS[target, first + 1, last]
            name = region[2]
            markers.setdefault(include.target, []).append(region)
        directive: list[str] = [
            line
            for line in text[slice(*include.span)].splitlines()
            if not line.strip().startswith(
                (":lines:", ":start-at:", ":end-at:", ":start-after:", ":end-before:")
            )
        ]
        # After the target and :language:, where the others have it.
        directive[2:2] = [
            f"   :start-after: doc-region-begin {name}",
            f"   :end-before: doc-region-end {name}",
        ]
        text = (
            text[: include.span[0]]
            + "\n".join(directive)
            + "\n"
            + text[include.span[1] :]
        )
    for path, regions in markers.items():
        _insert_markers(path, regions)
    page.write_text(text)

    after: dict[str, list[Include]] = {}
    for include in includes(page):
        after.setdefault(str(include.target), []).append(include)
    for include, old in zip(before, old_text, strict=True):
        candidates: list[list[str]] = [shown(i) for i in after[str(include.target)]]
        if old not in candidates:
            new: list[str] = max(
                candidates,
                key=lambda lines: difflib.SequenceMatcher(None, old, lines).ratio(),
            )
            print(f"== {include.target.relative_to(SRC)}")
            for line in difflib.unified_diff(old, new, lineterm="", n=0):
                if not line.startswith(("---", "+++", "@@")):
                    print(f"   {line}")


if __name__ == "__main__":
    main()
