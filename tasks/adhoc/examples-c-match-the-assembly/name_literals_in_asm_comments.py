"""Make the example assembly's comments quote the C as it now reads.

The brackets and SYMBOL TABLEs of each ``.asm`` file quote its C. Where a comment
quotes a string that the C now holds in a named array, this puts the name there:
``print_string("\\\\n");`` becomes ``print_string(nl);``, and a SYMBOL TABLE row whose
C variable is a quoted string gets the label as its name. Only comments change.
Idempotent. A quoted call argument that matches no string is printed.

Usage: python3 name_literals_in_asm_comments.py    (from anywhere)
"""

import pathlib
import re
import sys

from name_string_literals import SOURCES, STRING, text_of

# A named string in a .c file, e.g. `static const char nl[] = "\n";`.
NAMED: re.Pattern[str] = re.compile(
    rf"^static const char (\w+)\[\] =\s+({STRING}(?:\s*{STRING})*);",
    re.MULTILINE,
)
# A quoted string that is an argument in a comment, perhaps cut short with an
# ellipsis: `print_string("usage: ...")`.
ARGUMENT: re.Pattern[str] = re.compile(rf"(?<=[(,])(\s*)({STRING})(?=\s*[,)])")
# A SYMBOL TABLE row whose first column is a quoted string and whose second is a
# .data label: `#  "\n"        | newline (.data)   |`.
ROW: re.Pattern[str] = re.compile(r'^(#\s+)(".*?"\s*)(\|\s*)(\w+)( \(\.data\))')


def strings_of(assembly: pathlib.Path) -> dict[str, str]:
    """The strings the assembly's C names, from the longest matching file name."""
    stem: str = re.sub(r"-\d[\w-]*$", "", assembly.stem)
    for candidate in (assembly.with_suffix(".c"), assembly.with_name(stem + ".c")):
        if candidate.exists():
            found: list[tuple[str, str]] = NAMED.findall(candidate.read_text())
            return {text_of(literal): name for name, literal in found}
    return {}


def name_for(quoted: str, strings: dict[str, str]) -> str | None:
    """The name of a quoted string, which may be cut short with an ellipsis."""
    text: str = text_of(quoted)
    if text in strings:
        return strings[text]
    start: str = re.sub(r"\s*(\.\.\.|…)(\n)?$", "", text)
    matches: list[str] = [n for whole, n in strings.items() if whole.startswith(start)]
    return matches[0] if start != text and len(matches) == 1 else None


def main() -> int:
    """Rewrite the comments of every example .asm file."""
    changed: int = 0
    for path in sorted(SOURCES.rglob("*.asm")):
        strings: dict[str, str] = strings_of(path)
        if not strings:
            continue
        lines: list[str] = path.read_text().split("\n")
        for at, line in enumerate(lines):
            row: re.Match[str] | None = ROW.match(line)
            if row:
                name: str = row[4]
                lines[at] = (
                    row[1] + name.ljust(len(row[2])) + line[row.end(2) :]
                )
                continue
            # The comment starts at the first # that is not inside a string.
            comment: re.Match[str] | None = re.match(rf'(?:[^"#]|{STRING})*#', line)
            if comment is None:
                continue

            def rename(found: re.Match[str], where: str = f"{path.name}:{at + 1}") -> str:
                """The name for one quoted argument, or the argument as it is."""
                name: str | None = name_for(found[2], strings)
                if name is None:
                    print(f"kept  {where}: {found[2]}")
                return found[1] + (name or found[2])

            body: str = line[comment.end() :]
            lines[at] = line[: comment.end()] + ARGUMENT.sub(rename, body)
        new: str = "\n".join(lines)
        if new != path.read_text():
            path.write_text(new)
            changed += 1
    print(f"{changed} files changed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
