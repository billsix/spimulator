r"""Teaching mode: what the narration reads from an assembly file's text.

The C engine's explain-source.c (include/explain-source.h).  The assembler
does not keep the comment that heads each group of instructions, the labels,
the routines, or the SYMBOL TABLE comment blocks that name each routine's
variables, so each file the assembler reads is also registered here and
scanned once, line by line.  A line is blank, a full-line comment, or code;
code may define labels and may hold an instruction (anything that is not a
directive).  The scan keeps, for each line, the heading, bracket statement,
label and routine an instruction on that line would have, and it collects the
rows of every SYMBOL TABLE block: a routine's (``SYMBOL TABLE (routine: NAME``) and the file-scope
data's (``SYMBOL TABLE (global)``).

The C engine compares the label and routine strings it returns by address:
two lines of one routine share one string, and the same name in two files
is two strings.  :class:`SourceName` keeps that: compare them with ``is``.

Example:
    >>> reset()
    >>> register("# add one\nmain:\taddi $t0, $t0, 1\n")
    >>> current(), heading(1, 2), label(1, 2)
    (1, ('add one', 1), 'main')
"""

from dataclasses import dataclass, field

from . import console


class SourceName(str):
    """A name the scan kept: compared by identity, as C compares its pointers.

    A ``str`` subclass is never interned, so two names read from two places
    are two objects even when they are spelled alike.

    Example:
        >>> first: SourceName = SourceName("a")
        >>> first == SourceName("a"), first is SourceName("a")
        (True, False)
    """

    __slots__ = ()


@dataclass
class _LineRecord:
    """What an instruction on one source line belongs to.

    Attributes:
        heading: the group's heading comment, or None.
        heading_line: the heading's line number, or 0.
        statement_line: the line of the ``-.`` that opens the bracket the
            line is in, or 0; that line's record holds the statement.
        statement: on a bracket's first line, its C statement.
        label: the label defined on the line or on the label lines above it.
        routine: the routine the line belongs to.
        text: the line, without its newline; None past the last line.
    """

    heading: SourceName | None = None
    heading_line: int = 0
    statement_line: int = 0
    statement: str | None = None
    label: SourceName | None = None
    routine: SourceName | None = None
    text: str | None = None


@dataclass
class _SymbolRow:
    """One SYMBOL TABLE row: in routine, the storage location holds name.

    Attributes:
        routine: the routine the table belongs to.
        location: the storage as written, spaces removed (``-8($fp)``).
        name: the C variable.
    """

    routine: str
    location: str
    name: str


@dataclass
class _SourceFile:
    """One registered file.

    Attributes:
        startup: the file is the exception handler or other startup code.
        lines: one record per line, indexed by line number - 1.
        rows: the SYMBOL TABLE rows, newest first (as C links them).
    """

    startup: bool
    lines: list[_LineRecord] = field(default_factory=list)
    rows: list[_SymbolRow] = field(default_factory=list)


_files: list[_SourceFile] = []
_registering_startup: bool = False

_TABLE_MARK: str = "SYMBOL TABLE (routine:"
_GLOBAL_MARK: str = "SYMBOL TABLE (global)"
# The routine of a global table's rows: the file-scope data, named in every
# routine.  No label has parentheses, so it is never a routine's name.
_GLOBAL_TABLE: str = "(global)"
_MARKER: str = "doc-region-"
_SPACES: str = " \t\r"


def reset() -> None:
    """Forget every registered file (the machine is being reinitialized)."""
    _files.clear()


def set_startup(startup: bool) -> None:
    """Mark the files registered from now on as startup files, or not.

    Args:
        startup: True for the exception handler and the code that calls main.
    """
    global _registering_startup
    _registering_startup = startup


def current() -> int:
    """The index of the file being assembled; 0 before any is registered.

    Returns:
        int: the number of files registered.
    """
    return len(_files)


def _skip_spaces(text: str, at: int, end: int) -> int:
    r"""The first index at or after at, before end, that is not a space.

    Example:
        >>> _skip_spaces("  \tx", 0, 4)
        3
    """
    while at < end and text[at] in _SPACES:
        at += 1
    return at


def _is_name_character(character: str) -> bool:
    r"""True for a character a label may hold (C ``isalnum`` or ``_.$``).

    Example:
        >>> _is_name_character("$"), _is_name_character("\xe9")
        (True, False)
    """
    return (character.isascii() and character.isalnum()) or character in "_.$"


def _name_end(text: str, at: int, end: int) -> int:
    """The end of the name that starts at at.

    Example:
        >>> _name_end("main: nop", 0, 9)
        4
    """
    while at < end and _is_name_character(text[at]):
        at += 1
    return at


def _comment_body(text: str, start: int, end: int) -> tuple[int, int]:
    """A full-line comment's text without its marker and decoration.

    Drops the leading ``#``, spaces and dashes, and the trailing spaces and
    dashes.

    Returns:
        tuple[int, int]: the body's start and end in text.

    Example:
        >>> line: str = "# -- add one --"
        >>> body: tuple[int, int] = _comment_body(line, 0, len(line))
        >>> line[body[0] : body[1]]
        'add one'
    """
    while start < end and text[start] in "# \t-\r":
        start += 1
    while end > start and text[end - 1] in " \t-\r":
        end -= 1
    return start, end


def _table_field(line: str, number: int) -> str:
    """One ``|``-separated field of a table row, trimmed; "" when there is none.

    Args:
        line: the row.
        number: the field, counted from 0.

    Example:
        >>> _table_field("#  sum  | -8($fp) | int", 1)
        '-8($fp)'
        >>> _table_field("# sum", 1)
        ''
    """
    parts: list[str] = line.split("|")
    if number >= len(parts):
        return ""
    return parts[number].lstrip(" \t#").rstrip(" \t\r")


def _add_symbol_row(source: _SourceFile, routine: str, line: str) -> None:
    """Add the SYMBOL TABLE row on the comment line to source, for routine.

    A header row, a rule, and a row whose variable lives only in a register
    (its location is a dash) add nothing.

    Example:
        >>> source: _SourceFile = _SourceFile(False)
        >>> _add_symbol_row(source, "main", "# sum | -8( $fp ) | int")
        >>> _add_symbol_row(source, "main", "# i   | -   | int")
        >>> source.rows
        [_SymbolRow(routine='main', location='-8($fp)', name='sum')]
    """
    name: str = _table_field(line, 0)
    location: str = _table_field(line, 1)
    # A location that starts with a digit, a sign, a parenthesis or a name
    # character is storage; an em dash or a hyphen alone is "none".
    has_location: bool = location != "" and (
        _is_name_character(location[0])
        or location[0] == "("
        or (location[0] == "-" and len(location) > 1)
    )
    if name == "" or name == "C variable" or not has_location:
        return
    source.rows.insert(
        0,
        _SymbolRow(routine, _without_data_suffix(location), name),
    )


def _without_data_suffix(location: str) -> str:
    """A row's location without spaces, and ``buf (.data)`` as ``buf``.

    The label is the operand a load or store writes.

    Example:
        >>> _without_data_suffix("buf (.data)"), _without_data_suffix("(.data)")
        ('buf', '(.data)')
    """
    compact: str = location.replace(" ", "").replace("\t", "")
    return compact.removesuffix("(.data)") if len(compact) > len("(.data)") else compact


def _quoted_scan(text: str) -> list[tuple[int, str]]:
    r"""The characters of text outside quotes, with their indexes.

    A quoted character or string (``'#'``, ``"a(b"``) is skipped, its
    backslash escapes included; an unclosed quote runs to the end.

    Example:
        >>> _quoted_scan("a'#'b(")
        [(0, 'a'), (4, 'b'), (5, '(')]
    """
    kept: list[tuple[int, str]] = []
    quote: str = ""
    at: int = 0
    while at < len(text):
        character: str = text[at]
        if quote != "":
            if character == "\\" and at + 1 < len(text):
                at += 1
            elif character == quote:
                quote = ""
            else:
                pass  # inside the quotes
        elif character in "'\"":
            quote = character
        else:
            kept.append((at, character))
        at += 1
    return kept


def _trailing_comment(code: str) -> str | None:
    """The ``#`` comment after the code on a line, without the ``#``.

    A ``#`` inside a quoted character or string is not a comment.

    Returns:
        str | None: None when the line has no comment.

    Example:
        >>> _trailing_comment("li $t0, '#'  # -.  x = '#';")
        " -.  x = '#';"
        >>> _trailing_comment("nop") is None
        True
    """
    for at, character in _quoted_scan(code):
        if character == "#":
            return code[at + 1 :]
    return None


def _open_parentheses(text: str) -> int:
    """How many more ``(`` than ``)`` text holds, outside quotes.

    Example:
        >>> _open_parentheses("f(a, ')'"), _open_parentheses("g(x))")
        (1, -1)
    """
    return sum(
        (1 if character == "(" else -1 if character == ")" else 0)
        for _, character in _quoted_scan(text)
    )


def _lines(text: str) -> list[tuple[int, int]]:
    r"""The start and end of each line of text (the last may be empty).

    Example:
        >>> _lines("a\nbc")
        [(0, 1), (2, 4)]
        >>> _lines("a\n")
        [(0, 1), (2, 2)]
    """
    spans: list[tuple[int, int]] = []
    start: int = 0
    while True:
        newline: int = text.find("\n", start)
        if newline < 0:
            spans.append((start, len(text)))
            return spans
        spans.append((start, newline))
        start = newline + 1


def _routine_names(text: str, spans: list[tuple[int, int]]) -> set[str]:
    r"""The names the file declares ``.globl`` or calls with ``jal``.

    They are where the file's routines start.

    Example:
        >>> source: str = ".globl main\nmain: jal helper\n"
        >>> sorted(_routine_names(source, _lines(source)))
        ['helper', 'main']
    """
    names: set[str] = set()
    for start, end in spans:
        if start >= end:
            continue
        word: int = _skip_spaces(text, start, end)
        # Step over the labels defined on the line.
        while True:
            stop: int = _name_end(text, word, end)
            if stop > word and stop < end and text[stop] == ":":
                word = _skip_spaces(text, stop + 1, end)
            else:
                break
        word_end: int = _name_end(text, word, end)
        if text[word:word_end] in (".globl", "jal"):
            name: int = _skip_spaces(text, word_end, end)
            name_stop: int = _name_end(text, name, end)
            if name_stop > name and text[name] != "$":
                names.add(text[name:name_stop])
    return names


def register(text: str) -> None:
    r"""Register text as the file the assembler reads next.

    Instructions stored from now on belong to it.

    Args:
        text: the file's bytes, one character per byte.

    Example:
        >>> reset()
        >>> register("\t.globl main\n# SYMBOL TABLE (routine: main)\n"
        ...          "#  sum | -8($fp) | int\n\nmain:\n# x = 1\n\tli $t0, 1\n")
        >>> routine(1, 7), heading(1, 7), variable(1, 7, "-8( $fp)")
        ('main', ('x = 1', 6), 'sum')
    """
    source: _SourceFile = _SourceFile(_registering_startup)
    _files.append(source)
    spans: list[tuple[int, int]] = _lines(text)
    routines: set[str] = _routine_names(text, spans)

    # The state the scan carries from line to line.
    heading_text: SourceName | None = None  # of the group being scanned
    heading_line: int = 0
    run_first: SourceName | None = None  # first comment of the run just above
    run_first_line: int = 0
    run_is_above_label: bool = False  # a label line came after the run
    pending_label: SourceName | None = None  # defined, not yet attached
    routine_name: SourceName | None = None
    table_routine: str | None = None  # inside a SYMBOL TABLE block
    bracket_line: int = 0  # the ``-.`` line of the open bracket; 0 for none
    bracket_depth: int = 0  # its statement's unclosed parentheses

    for line_number, (line_start, end) in enumerate(spans, start=1):
        if line_start == len(text):
            # The line after a final newline (or of an empty file): counted,
            # but the scan stops at the end of the text, so it has no text.
            source.lines.append(_LineRecord())
            continue
        record: _LineRecord = _LineRecord(text=text[line_start:end])
        source.lines.append(record)
        start: int = _skip_spaces(text, line_start, end)
        if start == end:
            # A blank line separates a comment from the code below it, and
            # ends a bracket.
            run_first = None
            table_routine = None
            bracket_line = 0
        elif text[start] == "#":
            # A full-line comment ends a bracket.
            bracket_line = 0
            body_start: int
            body_end: int
            body_start, body_end = _comment_body(text, start, end)
            body: str = text[body_start:body_end]
            mark: int = (
                text.find(_TABLE_MARK, body_start, end)
                if len(body) >= len(_TABLE_MARK)
                else -1
            )
            global_mark: int = (
                text.find(_GLOBAL_MARK, body_start, end)
                if len(body) >= len(_GLOBAL_MARK)
                else -1
            )
            if mark >= 0:
                name: int = _skip_spaces(text, mark + len(_TABLE_MARK), end)
                table_routine = text[name : _name_end(text, name, end)]
            elif global_mark >= 0:
                table_routine = _GLOBAL_TABLE
            elif table_routine is not None and "|" in text[start:end]:
                _add_symbol_row(source, table_routine, text[start:end])
            elif table_routine is not None and body == "" and end - start > 20:
                # A full-width rule closes the table.
                table_routine = None
            else:
                pass  # an ordinary comment, or a short blank one inside a table
            # A statement comment heads the code below it; a SYMBOL TABLE
            # block does not, and a comment after a label replaces one above
            # the label.
            if table_routine is not None:
                run_first = None
            elif body.startswith(_MARKER):
                pass  # a marker the book's build reads, not a statement comment
            elif (run_first is None or run_is_above_label) and body != "":
                run_first = SourceName(body)
                run_first_line = line_number
                run_is_above_label = False
            else:
                pass  # a later line of the run already kept
        else:
            table_routine = None
            # Labels defined on the line.
            while True:
                stop: int = _name_end(text, start, end)
                if stop > start and stop < end and text[stop] == ":":
                    label_name: SourceName = SourceName(text[start:stop])
                    if pending_label is None:
                        pending_label = label_name
                    if label_name in routines:
                        routine_name = label_name
                    # A label starts a new group, and ends a bracket.
                    heading_text = None
                    heading_line = 0
                    bracket_line = 0
                    start = _skip_spaces(text, stop + 1, end)
                else:
                    break
            if start < end and text[start] not in "#.":
                if run_first is not None:
                    heading_text = run_first
                    heading_line = run_first_line
                record.heading = heading_text
                record.heading_line = heading_line
                record.label = pending_label
                record.routine = routine_name
                pending_label = None
                run_first = None
                # A bracket in the comment column: ``-.  STATEMENT`` on its
                # first instruction, ``|`` on each middle one, ``-'`` on the
                # last.  While the statement has an unclosed parenthesis, the
                # text after a later mark continues it.
                comment: str | None = _trailing_comment(text[start:end])
                mark: str = comment.lstrip(" \t\r") if comment is not None else ""
                after: str
                if mark.startswith("-."):
                    after = mark[2:].strip(" \t\r")
                    bracket_line = line_number if after != "" else 0
                    if bracket_line != 0:
                        record.statement = after
                        bracket_depth = _open_parentheses(after)
                elif mark.startswith(("-'", "|")) and bracket_line != 0:
                    after = mark[1 if mark.startswith("|") else 2 :].strip(" \t\r")
                    first: _LineRecord = source.lines[bracket_line - 1]
                    if (
                        bracket_depth > 0
                        and after != ""
                        and first.statement is not None
                    ):
                        first.statement = f"{first.statement} {after}"
                        bracket_depth += _open_parentheses(after)
                else:
                    # An instruction outside a bracket ends any bracket.
                    bracket_line = 0
                record.statement_line = bracket_line
                if mark.startswith("-'"):
                    bracket_line = 0
            elif start < end and text[start] == ".":
                # A directive (data, or a segment switch) ends the comment run
                # above it and takes any label for itself, and ends a bracket.
                pending_label = None
                run_first = None
                bracket_line = 0
            else:
                # A label alone on its line: the comment run above it, if any,
                # still heads the code below, unless another follows the label.
                run_is_above_label = run_first is not None


def register_file(name: str) -> None:
    """Register the file name by reading it.

    A file that cannot be read registers as empty (the assembler reports the
    error).

    Args:
        name: the path, one character per byte.
    """
    text: str = ""
    try:
        with open(console.to_bytes(name), "rb") as stream:
            text = console.from_bytes(stream.read())
    except OSError:
        pass
    register(text)


def _record_of(file: int, line: int) -> _LineRecord | None:
    """The record of line of file, or None when there is no such line."""
    if file < 1 or file > len(_files):
        return None
    lines: list[_LineRecord] = _files[file - 1].lines
    if line < 1 or line > len(lines):
        return None
    return lines[line - 1]


def line_text(file: int, line: int) -> str | None:
    r"""Line line of file, without its newline, or None when there is none.

    Example:
        >>> reset()
        >>> register("nop\n")
        >>> line_text(1, 1), line_text(1, 3), line_text(2, 1)
        ('nop', None, None)
    """
    record: _LineRecord | None = _record_of(file, line)
    return record.text if record is not None else None


def is_startup(file: int) -> bool:
    """True when file is a startup file; False for file 0."""
    return 1 <= file <= len(_files) and _files[file - 1].startup


def heading(file: int, line: int) -> tuple[SourceName | None, int]:
    """The heading of the group line of file belongs to, and its line number.

    The heading is the first line of the run of full-line comments directly
    above the group's first instruction, without its comment marker.

    Returns:
        tuple[SourceName | None, int]: (None, 0) when the line has none.
    """
    record: _LineRecord | None = _record_of(file, line)
    if record is None:
        return None, 0
    return record.heading, record.heading_line


def statement(file: int, line: int) -> tuple[str | None, int]:
    r"""The C statement of the bracket line of file is in, and its ``-.`` line.

    The statement is the text after the ``-.`` that opens the bracket in the
    comment column, joined with the text after the later marks while it has
    an unclosed parenthesis.  A bracket is a run of instruction lines marked
    ``-.``, then ``|``, then ``-'``; a blank line, a full-line comment, a
    label or a directive ends it.

    Returns:
        tuple[str | None, int]: (None, 0) when the line is in no bracket.

    Example:
        >>> reset()
        >>> register("main:\tli $a0, 1  # -.  f(1,\n\tli $v0, 1  #  |  2);\n"
        ...          "\tsyscall  # -'\n\tnop  # x\n")
        >>> statement(1, 3), statement(1, 4)
        (('f(1, 2);', 1), (None, 0))
    """
    record: _LineRecord | None = _record_of(file, line)
    if record is None or record.statement_line == 0:
        return None, 0
    first_line: int = record.statement_line
    return _files[file - 1].lines[first_line - 1].statement, first_line


def label(file: int, line: int) -> SourceName | None:
    """The label defined on line of file or on the label lines above it."""
    record: _LineRecord | None = _record_of(file, line)
    return record.label if record is not None else None


def routine(file: int, line: int) -> SourceName | None:
    """The routine line of file belongs to, or None.

    It is the nearest label at or above the line that the file declares
    ``.globl`` or calls with ``jal``.
    """
    record: _LineRecord | None = _record_of(file, line)
    return record.routine if record is not None else None


def variable(file: int, line: int, operand: str) -> str | None:
    r"""The C variable the SYMBOL TABLE of line's routine gives for operand.

    Operand (``-8($fp)``, a data label) is compared without spaces.  A row
    of the routine's own table wins over a row of the file's
    ``SYMBOL TABLE (global)``.

    Returns:
        str | None: None when neither table has a row for it.

    Example:
        >>> reset()
        >>> register("\t.globl main\n# SYMBOL TABLE (global)\n"
        ...          "#  total | total | int\n#  n | n | int\n\n"
        ...          "# SYMBOL TABLE (routine: main)\n#  m | n | int\n\n"
        ...          "main:\tlw $t0, total\n\tlw $t0, n\n")
        >>> variable(1, 9, "total"), variable(1, 10, "n")
        ('total', 'm')
    """
    if _record_of(file, line) is None:
        return None
    routine_name: SourceName | None = routine(file, line)
    # C copies the operand into a 64-byte buffer.
    compact: str = operand.replace(" ", "").replace("\t", "")[:63]
    global_name: str | None = None
    for row in _files[file - 1].rows:
        if row.location != compact:
            pass  # another variable's storage
        elif routine_name is not None and row.routine == routine_name:
            return row.name
        elif global_name is None and row.routine == _GLOBAL_TABLE:
            global_name = row.name
        else:
            pass  # another routine's variable at the same place
    return global_name
