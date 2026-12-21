"""Compare each chapter's words between the upstream DocBook XML and the port.

For every pair in PAIRS, strip the markup from both sides (XML tags, comments,
index terms and entity references; reStructuredText directives, roles,
inline markup and table borders), split into words with punctuation removed,
and print each stretch where the two word sequences differ, with a few words
of context. Run from anywhere; it writes one report per chapter to
``tasks/adhoc/pgu-restore-index-entries/data/`` and prints a count per chapter.

Code listings are left out on both sides: the XML includes them by entity and
the port by ``literalinclude``, and the code files are compared separately.
"""

import difflib
import html
import pathlib
import re

REPOSITORY: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
UPSTREAM: pathlib.Path = REPOSITORY / "pgu" / "upstreamSource"
PORT: pathlib.Path = REPOSITORY / "pgu" / "docs" / "source"
DATA: pathlib.Path = pathlib.Path(__file__).resolve().parent / "data"
CONTEXT: int = 6

PAIRS: list[tuple[str, str]] = [
    ("IntroductionCh.xml", "intro.rst"),
    ("MemoryCh.xml", "memory.rst"),
    ("FirstProgsCh.xml", "firstprog.rst"),
    ("FunctionsCh.xml", "functions.rst"),
    ("FilesCh.xml", "files.rst"),
    ("RecordsCh.xml", "records.rst"),
    ("RobustCh.xml", "robust.rst"),
    ("LinkingCh.xml", "linking.rst"),
    ("MemoryIntCh.xml", "memoryint.rst"),
    ("CountingCh.xml", "counting.rst"),
    ("OtherLangCh.xml", "otherlang.rst"),
    ("OptimizationCh.xml", "optimization.rst"),
    ("WhereNextCh.xml", "wherenext.rst"),
    ("InstructionsAp.xml", "instructionsap.rst"),
    ("SyscallAp.xml", "syscallap.rst"),
    ("ASCIIAp.xml", "asciiap.rst"),
    ("CTranslationAp.xml", "ctranslationap.rst"),
    ("GDBAp.xml", "gdbap.rst"),
    ("HistoryAp.xml", "historyap.rst"),
    ("FDLAp.xml", "fdlap.rst"),
    ("DedicationAp.xml", "dedicationap.rst"),
    ("CCh.xml", "cch.rst"),
]


def xml_words(text: str) -> list[str]:
    """The words of a DocBook chapter, markup removed.

    Args:
        text: the XML.

    Returns:
        list[str]: its words, in order.

    >>> xml_words("<para>A <emphasis>b</emphasis><indexterm><primary>x</primary></indexterm> c&amp;d</para>")
    ['A', 'b', 'c&d']
    """
    without_comments: str = re.sub(r"<!--.*?-->", " ", text, flags=re.DOTALL)
    without_index: str = re.sub(
        r"<indexterm\b.*?</indexterm>",
        "",
        without_comments,
        flags=re.DOTALL,
    )
    without_footnotes: str = re.sub(
        r"<footnote\b.*?</footnote>",
        " ",
        without_index,
        flags=re.DOTALL,
    )
    named: str = re.sub(
        r"FIXMEAMP(lt|gt|amp|percent|copy);",
        lambda found: {
            "lt": "\x01",
            "gt": "\x02",
            "amp": "&",
            "percent": "%",
            "copy": "©",
        }[found.group(1)],
        without_footnotes,
    )
    registers: str = re.sub(r"FIXMEAMP([a-z]+)(-indexed)?;", r"%\1", named)
    without_entities: str = re.sub(
        r"FIXMEamp[A-Za-z0-9.-]+;|&[A-Za-z0-9.-]+-s;|<xref[^>]*/>",
        " ",
        registers,
    )
    without_tags: str = re.sub(r"<[^>]+>", "", without_entities)
    angles: str = without_tags.replace("\x01", "<").replace("\x02", ">")
    return words(html.unescape(angles.replace("FIXMEamp", "&")))


def rst_words(text: str) -> list[str]:
    """The words of a reStructuredText chapter, markup removed.

    Args:
        text: the reStructuredText.

    Returns:
        list[str]: its words, in order.

    >>> rst_words(".. index:: x\\n\\nA ``b`` *c* :ref:`d <e>`\\n\\n.. literalinclude:: f\\n   :linenos:\\n\\ng\\n===\\n")
    ['A', 'b', 'c', 'd', 'g']
    """
    kept_lines: list[str] = []
    in_directive: bool = False
    for line in text.splitlines():
        stripped: str = line.strip()
        if re.match(r"\.\.\s+[\w-]+::", stripped) or stripped == "..":
            in_directive = stripped.startswith(("..  ", ".. ")) and not re.match(
                r"\.\.\s+(note|warning|tip|important|caution|admonition)::",
                stripped,
            )
            in_directive = in_directive or stripped == ".."
            if not in_directive:
                kept_lines.append(re.sub(r"^\s*\.\.\s+[\w-]+::", "", line))
            continue
        if in_directive and (stripped == "" or line.startswith((" ", "\t"))):
            continue
        in_directive = False
        if re.fullmatch(r"[=\-~^\"'`#*+:.]{3,}", stripped):
            continue
        if re.fullmatch(r"[+|=\- ]*", stripped):
            continue
        kept_lines.append(line)
    joined: str = "\n".join(kept_lines)
    without_footnotes: str = re.sub(
        r"^\.\. \[[#\w]*\].*?(?=^\S|\Z)",
        "",
        joined,
        flags=re.MULTILINE | re.DOTALL,
    )
    references: str = re.sub(r"\s*\[[#\w]*\]_", "", without_footnotes)
    titled_roles: str = re.sub(r":\w+:`([^`<]+?)\s*<[^>]*>`", r"\1", references)
    roles: str = re.sub(r":(ref|numref|doc):`[^`]*`", "", titled_roles)
    links: str = re.sub(r"`([^`<]*?)\s*<[^>]*>`__?", r"\1", roles)
    targets: str = re.sub(r"^\s*\.\. _[^:]+:\s*$", "", links, flags=re.MULTILINE)
    return words(targets.replace("|", " "))


def words(text: str) -> list[str]:
    """Split text into words, stripping the punctuation and markup around each.

    Args:
        text: plain text.

    Returns:
        list[str]: the non-empty words.

    >>> words("``a``, (b) c.")
    ['a', 'b', 'c']
    """
    return [
        stripped
        for token in text.split()
        if (stripped := token.strip("`*_.,;:!?()[]{}\"'\\“”‘’"))
        and stripped not in {"-", "#"}
    ]


def report(upstream_name: str, port_name: str) -> int:
    """Write the differing stretches of one chapter; return how many there are.

    Args:
        upstream_name: the XML file in upstreamSource/.
        port_name: the reStructuredText file in docs/source/.

    Returns:
        int: the number of differing stretches.
    """
    old: list[str] = xml_words((UPSTREAM / upstream_name).read_text(errors="replace"))
    new: list[str] = rst_words((PORT / port_name).read_text())
    matcher: difflib.SequenceMatcher[str] = difflib.SequenceMatcher(
        None,
        old,
        new,
        autojunk=False,
    )
    lines: list[str] = []
    count: int = 0
    for tag, old_start, old_end, new_start, new_end in matcher.get_opcodes():
        match tag:
            case "equal":
                continue
            case "replace" | "delete" | "insert":
                count += 1
                before: str = " ".join(old[max(0, old_start - CONTEXT) : old_start])
                after: str = " ".join(old[old_end : old_end + CONTEXT])
                lines.append(
                    f"--- {tag} at upstream word {old_start}\n"
                    f"  context: ...{before} [[ ]] {after}...\n"
                    f"  upstream: {' '.join(old[old_start:old_end])}\n"
                    f"  port:     {' '.join(new[new_start:new_end])}\n",
                )
            case _:
                raise ValueError(tag)
    DATA.mkdir(exist_ok=True)
    (DATA / f"{port_name}.txt").write_text("".join(lines))
    return count


def main() -> None:
    """Report every chapter."""
    for upstream_name, port_name in PAIRS:
        print(f"{report(upstream_name, port_name):5d}  {port_name}")


if __name__ == "__main__":
    main()
