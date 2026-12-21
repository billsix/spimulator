"""Put upstream's index terms back into the pgu book as ``.. index::`` entries.

The pgu book rewrites the x86 text for MIPS, so a term is kept only when its
primary text (case ignored, without a leading ``%`` or ``.``, as whole words
or their plural) occurs in the
port's text from the block's start to the end of the anchor word's paragraph;
terms for x86 instructions and registers fall away.

For each chapter, the words of the upstream DocBook XML (with a marker where
each ``<indexterm>`` stood) are aligned with the words of the port's
reStructuredText, line by line. Each term lands on the port line of the word
it followed, then moves up to the start of the block that holds it: a
paragraph, a whole list, a table, a code block, or the body of a section after
its title. The terms of one block share one directive. A file that already
holds an ``.. index::`` is left alone, so a second run changes nothing.

Run from anywhere; it rewrites ``pgu/docs/source/*.rst``, prints per chapter
the terms placed and the directives written, and lists the dropped terms in
``data/dropped/``.
"""

import difflib
import html
import pathlib
import re
import sys

REPOSITORY: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from word_diff import PAIRS, words

UPSTREAM: pathlib.Path = REPOSITORY / "pgu" / "upstreamSource"
PORT: pathlib.Path = REPOSITORY / "pgu" / "docs" / "source"
DROPPED: pathlib.Path = pathlib.Path(__file__).resolve().parent / "data" / "dropped"
MARK: str = "\x04"
NAMED: dict[str, str] = {"lt": "<", "gt": ">", "amp": "&", "percent": "%", "copy": "©"}
LIST_ITEM: re.Pattern[str] = re.compile(r"^(\s*)([-*+]|\d+\.|#\.)\s")
HEADING_UNDERLINE: re.Pattern[str] = re.compile(r"^([=\-~^\"'`#*+:.])\1{2,}\s*$")
LABEL: re.Pattern[str] = re.compile(r"^\s*\.\. _[^:]+:\s*$")
INSIDE_ALLOWED: re.Pattern[str] = re.compile(
    r"^\s*\.\. (admonition|note|warning|tip|important)::",
)


def clean(text: str) -> str:
    """The plain text of an index term's XML.

    Args:
        text: the content of a ``<primary>`` or ``<secondary>``.

    Returns:
        str: the term, entities resolved and markup removed.

    >>> clean("<literal>FIXMEAMPeax;</literal> register")
    '%eax register'
    """
    named: str = re.sub(
        r"FIXME[aA][mM][pP](lt|gt|amp|percent|copy);",
        lambda found: NAMED[found.group(1)],
        text,
    )
    registers: str = re.sub(r"FIXME[aA][mM][pP]([a-z]+)(-indexed)?;", r"%\1", named)
    without_tags: str = re.sub(r"<[^>]+>", "", registers)
    return " ".join(html.unescape(without_tags).split())


def xml_words_and_terms(text: str) -> tuple[list[str], list[tuple[int, str]]]:
    """The words of an XML chapter, and each index term with the word it follows.

    Args:
        text: the XML.

    Returns:
        tuple[list[str], list[tuple[int, str]]]: the words, and for each term the
        number of words before it and its ``primary; secondary`` text.

    >>> xml_words_and_terms("<para>A b<indexterm><primary>x</primary><secondary>y</secondary></indexterm> c</para>")
    (['A', 'b', 'c'], [(2, 'x; y')])
    """
    terms: list[str] = []

    def keep(found: re.Match[str]) -> str:
        body: str = found.group(0)
        primary: re.Match[str] | None = re.search(
            r"<primary>(.*?)</primary>", body, re.DOTALL
        )
        secondary: re.Match[str] | None = re.search(
            r"<secondary>(.*?)</secondary>",
            body,
            re.DOTALL,
        )
        if primary is None:
            return " "
        term: str = clean(primary.group(1))
        if secondary is not None:
            term += "; " + clean(secondary.group(1))
        terms.append(term)
        return f" {MARK}{len(terms) - 1}{MARK} "

    without_comments: str = re.sub(r"<!--.*?-->", " ", text, flags=re.DOTALL)
    marked: str = re.sub(
        r"<indexterm\b.*?</indexterm>", keep, without_comments, flags=re.DOTALL
    )
    footnotes_reduced: str = re.sub(
        r"<footnote\b.*?</footnote>",
        lambda found: (
            " " + " ".join(re.findall(f"{MARK}\\d+{MARK}", found.group(0))) + " "
        ),
        marked,
        flags=re.DOTALL,
    )
    named: str = re.sub(
        r"FIXMEAMP(lt|gt|amp|percent|copy);",
        lambda found: {"lt": "\x01", "gt": "\x02"}.get(
            found.group(1), NAMED[found.group(1)]
        ),
        footnotes_reduced,
    )
    registers: str = re.sub(r"FIXMEAMP([a-z]+)(-indexed)?;", r"%\1", named)
    without_entities: str = re.sub(
        r"FIXMEamp[A-Za-z0-9.-]+;|&[A-Za-z0-9.-]+-s;|<xref[^>]*/>",
        " ",
        registers,
    )
    without_tags: str = re.sub(r"<[^>]+>", "", without_entities)
    angles: str = without_tags.replace("\x01", "<").replace("\x02", ">")
    plain: str = html.unescape(angles.replace("FIXMEamp", "&"))
    found_words: list[str] = []
    placed: list[tuple[int, str]] = []
    for token in plain.split():
        marker: re.Match[str] | None = re.fullmatch(f"{MARK}(\\d+){MARK}", token)
        if marker is not None:
            placed.append((len(found_words), terms[int(marker.group(1))]))
        else:
            found_words.extend(words(token))
    return found_words, placed


def rst_words_by_line(lines: list[str]) -> list[tuple[str, int]]:
    """The words of a reStructuredText file, each with its line index.

    Directive lines and options, code includes, comments, footnote bodies,
    substitution definitions and heading underlines hold no words; table and
    admonition bodies do.

    Args:
        lines: the file's lines.

    Returns:
        list[tuple[str, int]]: each word and the index of its line.

    >>> rst_words_by_line(["A *b*", "", ".. note::", "", "   c :ref:`d <e>`", ".. _x:", "f", "==="])
    [('A', 0), ('b', 0), ('c', 4), ('d', 4), ('f', 6)]
    """
    found: list[tuple[str, int]] = []
    skipping_indent: int | None = None
    for index, line in enumerate(lines):
        stripped: str = line.strip()
        indent: int = len(line) - len(line.lstrip())
        if skipping_indent is not None:
            if stripped == "" or indent > skipping_indent:
                continue
            skipping_indent = None
        if stripped == "" or HEADING_UNDERLINE.match(stripped) or LABEL.match(line):
            continue
        if re.fullmatch(r"[+|=\- ]*", stripped) or re.match(r"^:\w[\w-]*:", stripped):
            continue
        directive: re.Match[str] | None = re.match(r"\.\.\s+([\w-]+)::", stripped)
        if directive is not None:
            if directive.group(1) in {"admonition", "table", "list-table", "container"}:
                found.extend(
                    (word, index) for word in words(stripped.split("::", 1)[1])
                )
                continue
            if directive.group(1) in {"note", "warning", "tip", "important", "only"}:
                continue
            skipping_indent = indent
            continue
        if stripped == ".." or stripped.startswith((".. [", ".. |", ".. ")):
            skipping_indent = indent
            continue
        titled: str = re.sub(r":\w+:`([^`<]+?)\s*<[^>]*>`", r"\1", line)
        roles: str = re.sub(r":(ref|numref|doc):`[^`]*`", "", titled)
        links: str = re.sub(r"`([^`<]*?)\s*<[^>]*>`__?", r"\1", roles)
        references: str = re.sub(r"\s*\[[#\w]*\]_", "", links)
        found.extend((word, index) for word in words(references.replace("|", " ")))
    return found


def mentions(passage: str, term: str) -> bool:
    """True when PASSAGE uses TERM's primary text as a word (or its plural).

    Args:
        passage: the port's text, lower-cased.
        term: an index term, ``primary`` or ``primary; secondary``.

    Returns:
        bool: whether the primary text occurs as whole words.

    >>> mentions("the return value comes back", "ret")
    False
    >>> mentions("two calls to power", "call")
    True
    >>> mentions("the stack pointer $sp", "%esp")
    False
    """
    primary: str = term.split(";")[0].strip().lstrip("%.").lower()
    return re.search(rf"(?<!\w){re.escape(primary)}(s|es)?(?!\w)", passage) is not None


def indent_of(line: str) -> int:
    """The number of leading spaces.

    Args:
        line: a line.

    Returns:
        int: its indentation.

    >>> indent_of("   a")
    3
    """
    return len(line) - len(line.lstrip())


def is_definition_item(lines: list[str], index: int) -> bool:
    """True when line INDEX is the term of a definition list item.

    Args:
        lines: the file's lines.
        index: a line's index.

    Returns:
        bool: whether the line is a term: not a directive or a literal block's
        lead-in, and followed directly by a more-indented line.

    >>> is_definition_item(["O", "   Overflow flag."], 0)
    True
    >>> is_definition_item(["Some text::", "   code"], 0)
    False
    """
    line: str = lines[index]
    following: str = lines[index + 1] if index + 1 < len(lines) else ""
    return (
        line.strip() != ""
        and not line.rstrip().endswith("::")
        and not line.lstrip().startswith("..")
        and following.strip() != ""
        and indent_of(following) > indent_of(line)
    )


def insertion_line(lines: list[str], start: int) -> int:
    """Where the index directive for a word on line START goes.

    Args:
        lines: the file's lines.
        start: the word's line.

    Returns:
        int: the index of the line the directive is inserted before.
    """
    first: int = start
    for _ in range(len(lines)):
        while first > 0 and lines[first - 1].strip() != "":
            first -= 1
        if first + 1 < len(lines) and HEADING_UNDERLINE.match(lines[first + 1].strip()):
            return (
                first + 3
                if first + 2 < len(lines) and lines[first + 2].strip() == ""
                else first + 2
            )
        item: re.Match[str] | None = LIST_ITEM.match(lines[first])
        if item is not None:
            bullet_indent: int = len(item.group(1))
            line_index: int = first
            for earlier in range(first - 1, -1, -1):
                text: str = lines[earlier]
                if text.strip() == "" or indent_of(text) > bullet_indent:
                    continue
                if indent_of(text) == bullet_indent and LIST_ITEM.match(text):
                    line_index = earlier
                    continue
                break
            first = line_index
        elif is_definition_item(lines, first):
            item = LIST_ITEM.match("- ")
            term_indent: int = indent_of(lines[first])
            for earlier in range(first - 1, -1, -1):
                text = lines[earlier]
                if text.strip() == "" or indent_of(text) > term_indent:
                    continue
                if indent_of(text) == term_indent and is_definition_item(
                    lines, earlier
                ):
                    first = earlier
                    continue
                break
        indent: int = indent_of(lines[first])
        if indent == 0:
            break
        parent: int = first - 1
        while parent >= 0 and (
            lines[parent].strip() == "" or indent_of(lines[parent]) >= indent
        ):
            parent -= 1
        if parent < 0:
            break
        if INSIDE_ALLOWED.match(lines[parent]) and item is None:
            break
        first = parent
    while first > 0:
        above: int = first - 1
        while above >= 0 and lines[above].strip() == "":
            above -= 1
        if above >= 0 and LABEL.match(lines[above]):
            first = above
        else:
            break
    return first


def place(port_name: str, upstream_name: str) -> tuple[int, int]:
    """Insert one chapter's index entries.

    Args:
        port_name: the reStructuredText file in docs/source/.
        upstream_name: the XML file in upstreamSource/.

    Returns:
        tuple[int, int]: the terms placed and the directives written.
    """
    path: pathlib.Path = PORT / port_name
    text: str = path.read_text()
    if ".. index::" in text:
        return 0, 0
    old_words, terms = xml_words_and_terms(
        (UPSTREAM / upstream_name).read_text(errors="replace")
    )
    lines: list[str] = text.splitlines()
    by_line: list[tuple[str, int]] = rst_words_by_line(lines)
    matcher: difflib.SequenceMatcher[str] = difflib.SequenceMatcher(
        None,
        old_words,
        [word for word, _ in by_line],
        autojunk=False,
    )
    blocks: list[difflib.Match] = matcher.get_matching_blocks()

    def port_word(position: int) -> int:
        best: int = 0
        for block in blocks:
            if block.size == 0:
                continue
            if block.a <= position < block.a + block.size:
                return block.b + position - block.a
            if block.a + block.size <= position:
                best = block.b + block.size - 1
        return best

    entries: dict[int, list[str]] = {}
    dropped: list[str] = []
    for position, term in terms:
        anchor: int = port_word(max(position - 1, 0))
        anchor_line: int = by_line[min(anchor, len(by_line) - 1)][1]
        line: int = insertion_line(lines, anchor_line)
        paragraph_end: int = anchor_line
        while paragraph_end < len(lines) and lines[paragraph_end].strip() != "":
            paragraph_end += 1
        passage: str = " ".join(lines[line:paragraph_end]).lower()
        if not mentions(passage, term):
            dropped.append(term)
            continue
        if term not in entries.setdefault(line, []):
            entries[line].append(term)
    for line in sorted(entries, reverse=True):
        indent: str = " " * indent_of(lines[line]) if line < len(lines) else ""
        block: list[str] = [f"{indent}.. index::"]
        block.extend(f"{indent}   single: {term}" for term in entries[line])
        block.append("")
        if line > 0 and lines[line - 1].strip() != "":
            block.insert(0, "")
        lines[line:line] = block
    path.write_text("\n".join(lines) + "\n")
    DROPPED.mkdir(parents=True, exist_ok=True)
    (DROPPED / f"{port_name}.txt").write_text("".join(f"{term}\n" for term in dropped))
    return len(terms) - len(dropped), len(entries)


def main() -> None:
    """Place every chapter's terms."""
    for upstream_name, port_name in PAIRS:
        if port_name == "cch.rst":
            continue
        terms, directives = place(port_name, upstream_name)
        print(f"{terms:4d} terms {directives:4d} directives  {port_name}")


if __name__ == "__main__":
    main()
