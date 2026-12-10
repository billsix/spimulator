"""Rewrite each read-in-the-condition loop of the teaching C as decision 2 shapes it.

Decision 2 of ``tasks/examples-split-computed-comparison-operands.md``: a loop whose
condition reads input reads at the top of a ``while (1)`` body and breaks out on end
of input, so the comparison tests a named variable:

- ``while (os_read(ARGS) > 0) {`` becomes ``while (1) {`` then
  ``bytes_read = os_read(ARGS);`` and ``if (bytes_read <= 0) break;``, and the
  function's top block gains ``long bytes_read;``;
- ``while ((x = CALL(ARGS)) > 0) BODY`` and ``while ((x = CALL(ARGS)) != -1) BODY``
  read into ``x`` the same way (a one-statement BODY gets braces);
- ``while (GUARD && …)`` keeps ``GUARD`` as the loop's condition and reads inside.

Run from the repository root; it rewrites ``FILES`` in place and is idempotent (a
second run finds no loop to rewrite):
``python3 tasks/adhoc/examples-split-computed-comparison-operands/split_read_loops.py``.
"""

import pathlib
import re
import sys

REPOSITORY_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
FILES: tuple[str, ...] = (
    "arguments/tee/tee.c",
    "fileio/cat/cat.c",
    "fileio/cksum/cksum-1-stdin.c",
    "fileio/cksum/cksum.c",
    "fileio/comm/comm.c",
    "fileio/cp/cp.c",
    "fileio/nologin/nologin.c",
    "transforms/cut/cut.c",
    "transforms/expand/expand.c",
    "transforms/head/head-1-count.c",
    "transforms/head/head.c",
    "transforms/nl/nl.c",
    "transforms/od/od.c",
    "transforms/rev/rev.c",
    "transforms/rot13/rot13.c",
    "transforms/tac/tac.c",
    "transforms/tail/tail.c",
    "transforms/uniq/uniq.c",
    "transforms/wc/wc.c",
)

# while ([GUARD && ]os_read(ARGS) > 0) {
PLAIN_READ: re.Pattern[str] = re.compile(
    r"^(?P<indent> *)while \((?:(?P<guard>[^()&]+?) && )?os_read\((?P<args>[^()]*)\) > 0\) \{$",
    re.MULTILINE,
)
# while ([GUARD && ](x = CALL(ARGS)) > 0|!= -1) {  or  ...) STATEMENT;
ASSIGNED_READ: re.Pattern[str] = re.compile(
    r"^(?P<indent> *)while \((?:(?P<guard>[^()&]+?) && )?\((?P<name>\w+) = "
    r"(?P<call>os_read|read_char)\((?P<args>[^()]*(?:\([^()]*\))?[^()]*)\)\) "
    r"(?P<test>> 0|!= -1)\) (?P<rest>\{|[^{\n]+;)$",
    re.MULTILINE,
)
FUNCTION_START: re.Pattern[str] = re.compile(r"^\w[^\n;]*\)\s*\{$", re.MULTILINE)
DECLARATION: re.Pattern[str] = re.compile(
    r"^  (?:static |const |unsigned |long |int |char |double |float )+[^=(;]*(?:=[^;]*)?;"
)

END_TEST: dict[str, str] = {"> 0": "<= 0", "!= -1": "== -1"}


def declare(text: str, at: int, declaration: str) -> str:
    """Add ``declaration`` to the top block of the function holding offset ``at``."""
    starts: list[re.Match[str]] = [
        m for m in FUNCTION_START.finditer(text) if m.start() < at
    ]
    body: int = starts[-1].end() + 1
    lines: list[str] = text[body:].split("\n")
    count: int = 0
    while count < len(lines) and DECLARATION.match(lines[count]):
        count += 1
    block: str = "\n".join(lines[:count])
    if re.search(rf"\b{re.escape(declaration)}", block):
        return text
    insert: int = body + sum(len(line) + 1 for line in lines[:count])
    return text[:insert] + f"  {declaration}\n" + text[insert:]


def rewrite(text: str) -> str:
    """Rewrite every read-in-the-condition loop of one file."""
    match: re.Match[str] | None = PLAIN_READ.search(text)
    while match is not None:
        indent: str = match["indent"]
        condition: str = match["guard"] or "1"
        replacement: str = (
            f"{indent}while ({condition}) {{\n"
            f"{indent}  bytes_read = os_read({match['args']});\n"
            f"{indent}  if (bytes_read <= 0) break; /* end of input, or an error */"
        )
        text = text[: match.start()] + replacement + text[match.end() :]
        text = declare(text, match.start(), "long bytes_read;")
        match = PLAIN_READ.search(text)
    match = ASSIGNED_READ.search(text)
    while match is not None:
        indent = match["indent"]
        condition = match["guard"] or "1"
        end_test: str = END_TEST[match["test"]]
        rest: str = match["rest"]
        head: str = (
            f"{indent}while ({condition}) {{\n"
            f"{indent}  {match['name']} = {match['call']}({match['args']});\n"
            f"{indent}  if ({match['name']} {end_test}) break; /* end of input */"
        )
        if rest != "{":
            head += f"\n{indent}  {rest}\n{indent}}}"
        text = text[: match.start()] + head + text[match.end() :]
        match = ASSIGNED_READ.search(text)
    return text


def main() -> int:
    """Rewrite FILES; print each file changed."""
    name: str
    for name in FILES:
        path: pathlib.Path = REPOSITORY_ROOT / "examples" / "src" / name
        before: str = path.read_text()
        after: str = rewrite(before)
        if after != before:
            path.write_text(after)
            print(f"rewrote {name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
