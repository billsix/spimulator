#!/usr/bin/env python3
"""Lay out the hand translation of spimcc.c as examples/src/lang/spimcc/spimcc.asm.

part1.txt, part2.txt and part3.txt hold the translation: for each C function, the
instructions, registers, labels and branches, written by hand in a shorthand.  This
script does the clerical part.  It gives each parameter and local (read from the C) a
-N($fp) slot, writes the SYMBOL TABLEs, prologues and epilogues, puts the C statement's
bracket in the comment column, and gives each string literal a .data label.

The shorthand, one item to a line:

    fn NAME                 start a function; `end` or `noreturn` closes it
    : NAME what it is | ...  the roles of its parameters and locals
    .label:                 a label, written NAME_label
    > TEXT                  start the bracket of the C statement TEXT
    // TEXT                 a comment line of its own
    = f(a, b)               the statement `f(a, b);`
    = set x = y             the statement `x = y;`
    = x <- f(a)             the statement `x = f(a);`
    = inc x, = dec x        the statements `x++;` and `x--;`
    = cat(x, y)             strcpy(&x[strlen(x)], y);
    = puts(x)               print_string(x);
    = return x, = return    a return statement
    ? A else .l             if (A), going to .l when A is false; also ?if, ?elseif
                            and ?while
    bf A, .l / bt A, .l     inside a bracket: go to .l when A is false / true
    f(a, b)                 inside a bracket: a call
    name_of x               inside a bracket: $t0 = &names[symbol_name[x]]
    back .l, skip .l        the jump at the end of a loop, or over an else
    ret                     go to the function's epilogue
    anything else           an instruction; a bare variable name is its operand

` ; note` after any of them is the instruction's note.

Usage: layout.py    (writes the .asm file; a second run writes the same bytes)
"""

import pathlib
import re
import subprocess

HERE: pathlib.Path = pathlib.Path(__file__).resolve().parent
ROOT: pathlib.Path = pathlib.Path(
    subprocess.run(
        ["git", "-C", str(HERE), "rev-parse", "--show-toplevel"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip(),
)
C_FILE: pathlib.Path = ROOT / "examples/src/lang/spimcc/spimcc.c"
ASM_FILE: pathlib.Path = C_FILE.with_suffix(".asm")
COMMENT_COLUMN: int = 37
WIDTH: int = 80
# The constants the assembly adds to the C's, each one a #define's value less one.
EXTRA_CONSTANTS: dict[str, tuple[int, str]] = {
    "WORD_LAST": (63, "WORD_MAX - 1"),
    "SOURCE_LAST": (131071, "SOURCE_MAX - 1"),
    "SHOWN_MAX": (88, "CELL_MAX - 8"),
    "GLOBAL_ROW_LAST": (1023, "ROUTINE_ROW_FIRST - 1"),
}
# What a punctuation character is called in a string's label.
CHARACTER_NAMES: dict[str, str] = {
    "+": "plus",
    "-": "minus",
    "*": "star",
    "/": "slash",
    "%": "percent",
    "&": "and",
    "|": "bar",
    "^": "caret",
    "<": "less",
    ">": "greater",
    "=": "equal",
    "!": "not",
    "~": "tilde",
    "(": "open",
    ")": "close",
    "[": "open_bracket",
    "]": "close_bracket",
    "{": "open_brace",
    "}": "close_brace",
    ";": "semicolon",
    ",": "comma",
    ":": "colon",
    "\n": "newline",
    "\t": "tab",
    " ": "blank",
    '"': "quote",
    "'": "tick",
    "\\": "backslash",
    "#": "hash",
    ".": "dot",
    "$": "dollar",
    "—": "dash",
}
TYPES: str = r"(?:const )?(?:char|void|u?int(?:8|16|32)_t|size_t|int)"
# A declaration: its type, stars, name, and an array's length in brackets.
DECLARATION: re.Pattern[str] = re.compile(
    rf"\s*({TYPES})\s*(\**)\s*(\w+)(?:\[(\w+)\])?",
)
# A call: a function's name and its arguments in parentheses.
CALL: re.Pattern[str] = re.compile(r"(\w+)\((.*)\)$", re.DOTALL)
# A C string or character literal.
QUOTED: str = r"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])+'"
# The branch taken when the relation is FALSE, and when it is TRUE.
FALSE_BRANCH: dict[str, str] = {
    "==": "bne",
    "!=": "beq",
    "<": "bge",
    ">=": "blt",
    ">": "ble",
    "<=": "bgt",
}
TRUE_BRANCH: dict[str, str] = {
    "==": "beq",
    "!=": "bne",
    "<": "blt",
    ">=": "bge",
    ">": "bgt",
    "<=": "ble",
}


class Variable:
    """A parameter, local or file-scope variable of the C."""

    def __init__(self, declaration: re.Match[str], constants: dict[str, int]) -> None:
        """Read one from a match of DECLARATION.

        Args:
            declaration: The match.
            constants: The C's #defines, for an array's length.
        """
        base: str = declaration.group(1)
        stars: str = declaration.group(2)
        length: str | None = declaration.group(4)
        self.name: str = declaration.group(3)
        self.array: bool = length is not None
        self.count: int = 1
        if length is not None:
            self.count = int(length) if length.isdigit() else constants[length]
        self.c_type: str = f"{base} {stars}".strip()
        element: int = 4
        if not stars:
            element = {"char": 1, "int8_t": 1, "uint8_t": 1}.get(base, 4)
        self.element: int = element
        self.bytes: int = element * self.count
        self.offset: int = 0
        self.role: str = ""

    def type_text(self) -> str:
        """The type as the table shows it."""
        return f"{self.c_type}[{self.count}]" if self.array else self.c_type


def split_arguments(text: str) -> list[str]:
    """The arguments in TEXT, split at commas outside strings and parentheses.

    >>> split_arguments('code, &length, ", ", {a, b}$t0')
    ['code', '&length', '", "', '{a, b}$t0']
    """
    parts: list[str] = [""]
    depth: int = 0
    # Each token is a quoted literal or one character.
    for token in re.findall(rf"{QUOTED}|.", text, re.DOTALL):
        if token in "([{":
            depth += 1
        elif token in ")]}":
            depth -= 1
        else:
            pass  # part of an argument, or the comma below
        if token == "," and depth == 0:
            parts.append("")
        else:
            parts[-1] += token
    return [part.strip() for part in parts if part.strip()]


def unescape(literal: str) -> str:
    r"""The text of a C string literal, its escapes decoded.

    >>> unescape(r'"a\n\""')
    'a\n"'
    """
    escapes: dict[str, str] = {"n": "\n", "t": "\t"}
    # A backslash and the character it escapes.
    return re.sub(
        r"\\(.)",
        lambda match: escapes.get(match.group(1), match.group(1)),
        literal[1:-1],
    )


class Program:
    """What the whole file shares: the C's declarations and the strings."""

    def __init__(self, c_text: str) -> None:
        """Read the constants and file-scope variables of the C.

        Args:
            c_text: spimcc.c.
        """
        self.c_text: str = c_text
        self.strings: dict[str, str] = {}
        self.constants: dict[str, int] = {}
        self.constant_notes: dict[str, str] = {}
        # "#define NAME NUMBER", with an optional comment after it.
        for match in re.finditer(
            r"^#define (\w+) (\d+)[ ]*(?:/\* (.*?) \*/)?$",
            c_text,
            re.MULTILINE,
        ):
            self.constants[match.group(1)] = int(match.group(2))
            self.constant_notes[match.group(1)] = match.group(3) or ""
        for name, (value, note) in EXTRA_CONSTANTS.items():
            self.constants[name] = value
            self.constant_notes[name] = note
        self.constant_notes["UNSIZED"] = "the length of `[]` until its initializer is read"
        self.globals: dict[str, Variable] = {}
        # A file-scope declaration: it starts at column 0 and ends in ";", with an
        # optional comment after it, which may run over several lines.
        for match in re.finditer(
            rf"^({TYPES}\s*\**\s*\w+(?:\[\w+\])?);[ ]*(?:/\* (.*?) \*/)?",
            c_text,
            re.MULTILINE | re.DOTALL,
        ):
            declaration: re.Match[str] | None = DECLARATION.match(match.group(1))
            assert declaration is not None
            variable: Variable = Variable(declaration, self.constants)
            variable.role = " ".join((match.group(2) or "").split())
            self.globals[variable.name] = variable

    def string(self, literal: str) -> str:
        """The .data label of a string literal.

        Args:
            literal: The literal, quotes included.

        Returns:
            The label; the same text always has the same one.
        """
        text: str = unescape(literal)
        if text in self.strings:
            return self.strings[text]
        name: str = ""
        if text == "":
            name = "empty"
        elif text == "_":
            name = "underscore"
        elif len(text) > 40 and re.search(r"\w", text) is None:
            name = "punctuators"
        elif re.search(r"\w", text) is None:
            name = "_".join(CHARACTER_NAMES[c] for c in text.strip(" ") or " ")
            name = (" " == text[:1] and text.strip(" ") and "blank_" or "") + name
        else:
            # Every run of characters that a label cannot hold becomes one "_".
            words: list[str] = re.sub(r"\W+", "_", text, flags=re.ASCII).strip("_").split("_")
            while words:
                candidate: str = "_".join([*filter(None, [name]), words[0]])
                if name and len(candidate) > 26:
                    break
                name = candidate
                words.pop(0)
        if name.count("blank") > 3:
            name = "indent"
        label: str = f"s_{name}"
        number: int = 2
        while label in self.strings.values():
            label = f"s_{name}_{number}"
            number += 1
        self.strings[text] = label
        return label

    def signature(self, name: str) -> tuple[str, str, str]:
        """A C function's signature, the comment above it, and its body.

        Args:
            name: The function's name in the assembly.

        Returns:
            The signature on one line, the comment's text, and the body.
        """
        c_name: str = "_start" if name == "main" else name
        # The definition at column 0: return type, name, parameters, "{".
        match: re.Match[str] | None = re.search(
            rf"^((?:__attribute__\(\(noreturn\)\) )?{TYPES}\s*\**\s*{c_name}\([^)]*\)) \{{(.*?)(?:^\}}| \}}$)",
            self.c_text,
            re.MULTILINE | re.DOTALL,
        )
        assert match is not None, name
        before: str = self.c_text[: match.start()]
        # The comment that ends on the line above the definition.
        comment: re.Match[str] | None = re.search(r"/\*((?:(?!\*/).)*)\*/\n$", before, re.DOTALL)
        text: str = ""
        if comment is not None and "----" not in comment.group(1):
            text = " ".join(comment.group(1).split())
        return " ".join(match.group(1).split()), text, match.group(2)


class Function:
    """One function: its frame, and the lines written so far."""

    def __init__(self, name: str, program: Program) -> None:
        """Read the function's parameters and locals from the C.

        Args:
            name: Its name in the assembly.
            program: The whole file.
        """
        self.name: str = name
        self.program: Program = program
        self.c_signature: str
        self.comment: str
        body: str
        self.c_signature, self.comment, body = program.signature(name)
        self.variables: dict[str, Variable] = {}
        self.parameters: list[str] = []
        self.lines: list[str] = []
        # The open bracket: its C text, and its (instruction, note) pairs.
        self.statement: str = ""
        self.group: list[tuple[str, str]] = []
        self.calls: list[str] = []
        self.returns: bool = False
        inside: str = self.c_signature[self.c_signature.rindex(f"{'_start' if name == 'main' else name}(") :]
        for part in inside[inside.index("(") + 1 : -1].split(","):
            match: re.Match[str] | None = DECLARATION.match(part)
            if match is not None:
                variable: Variable = Variable(match, program.constants)
                self.variables[variable.name] = variable
                self.parameters.append(variable.name)
        for line in body.splitlines():
            # A local: a declaration indented by two, ending in ";" (no initializer).
            match = re.fullmatch(rf"  ({TYPES}\s*\**\s*\w+(?:\[\w+\])?);.*", line)
            if match is not None:
                declaration: re.Match[str] | None = DECLARATION.match(match.group(1))
                assert declaration is not None
                variable = Variable(declaration, program.constants)
                self.variables[variable.name] = variable

    def label(self, short: str) -> str:
        """The full name of a `.short` label."""
        return f"{self.name}_{short.strip().lstrip('.')}"

    def flush(self) -> None:
        """Write the open bracket."""
        pairs: list[tuple[str, str]] = self.group
        self.group = []
        if not pairs:
            return
        text: str = self.statement
        self.statement = ""
        for name, (_, spelled) in EXTRA_CONSTANTS.items():
            text = text.replace(name, spelled)
        # A statement that does not fit goes on over the next marks when it can be
        # broken inside a parenthesis, or else on a comment line above.
        room: int = WIDTH - COMMENT_COLUMN - 6
        pieces: list[str] = [text]
        while len(pieces[-1]) > room:
            whole: str = pieces[-1]
            best: int = 0
            depth: int = sum(p.count("(") - p.count(")") for p in pieces[:-1])
            quoted: bool = False
            for index, character in enumerate(whole[:room]):
                if character == '"' and whole[index - 1] != "\\":
                    quoted = not quoted
                elif quoted:
                    pass  # a parenthesis or a blank inside a string
                elif character == "(":
                    depth += 1
                elif character == ")":
                    depth -= 1
                elif character == " " and depth > 0 and index > 4:
                    best = index
                else:
                    pass  # an ordinary character
            if best == 0:
                break
            pieces[-1:] = [whole[:best], "    " + whole[best + 1 :]]
        fits: bool = all(len(piece) <= room for piece in pieces)
        notes: bool = any(note for _, note in pairs[1 : len(pieces)])
        if not fits or len(pieces) > len(pairs) or notes:
            self.comment_above(text)
            pieces = ["(as above)" if len(pairs) > 1 else ""]
        written: list[str] = self.marked(pairs, pieces)
        # A line that is too long gives its text to a comment line above.
        if any(len(line) > WIDTH for line in written) and pieces != ["(as above)"]:
            long: list[int] = [i for i, line in enumerate(written) if len(line) > WIDTH]
            notes_moved: str = "; ".join(pairs[i][1] for i in long if pairs[i][1])
            pairs = [(c, "" if i in long else n) for i, (c, n) in enumerate(pairs)]
            shorter: list[str] = self.marked(pairs, pieces)
            if all(len(line) <= WIDTH for line in shorter):
                self.comment_above(notes_moved)
                written = shorter
            else:
                self.comment_above(f"{text}  {notes_moved}".strip())
                written = self.marked(pairs, ["(as above)" if len(pairs) > 1 else ""])
        self.lines += written

    def comment_above(self, text: str) -> None:
        """Write a comment on lines of its own.

        Args:
            text: The comment.
        """
        first: bool = True
        rest: str = text
        while rest:
            prefix: str = "        # " if first else "        #     "
            room: int = WIDTH - len(prefix)
            cut: int = len(rest) if len(rest) <= room else rest.rfind(" ", 0, room + 1)
            self.lines.append(prefix + rest[:cut])
            rest = rest[cut:].lstrip()
            first = False

    def marked(self, pairs: list[tuple[str, str]], pieces: list[str]) -> list[str]:
        """The lines of a bracket.

        Args:
            pairs: Each instruction and its note.
            pieces: The C statement, one piece for each of the first lines.

        Returns:
            The lines.
        """
        lines: list[str] = []
        for index, (instruction, note) in enumerate(pairs):
            shown: str = note
            mark: str = " |  "
            if 0 < index < len(pieces):
                shown = pieces[index]
            if len(pairs) == 1:
                shown = pieces[0] + (f"  {note}" if note and pieces[0] else note)
                mark = ""
            elif index == 0:
                shown = pieces[0] + (f"  {note}" if note else "")
                mark = "-.  "
            elif index == len(pairs) - 1:
                mark = "-'  "
            else:
                pass  # a middle line
            code: str = f"        {instruction}"
            if mark or shown:
                code = f"{code:<{COMMENT_COLUMN - 1}} # {mark}{shown}".rstrip()
            lines.append(code)
        return lines

    def value(self, operand: str, register: str) -> None:
        """Put a C operand's value in a register.

        Args:
            operand: A variable, constant, literal, register or address.
            register: The register.
        """
        program: Program = self.program
        if operand.startswith("{"):  # {C text}operand
            operand = operand[operand.rindex("}") + 1 :]
        # A local array plus a number of bytes, "header+16".
        offset: re.Match[str] | None = re.fullmatch(r"(\w+)\+(\d+)", operand)
        bare: str = operand.lstrip("&")
        if offset is not None:
            local: Variable = self.variables[offset.group(1)]
            self.emit(f"addiu {register}, $fp, {local.offset + int(offset.group(2))}")
        elif operand.startswith("$"):
            if operand != register:
                self.emit(f"move {register}, {operand}")
        elif operand.startswith('"'):
            self.emit(f"la   {register}, {program.string(operand)}")
        elif bare in self.variables:
            variable: Variable = self.variables[bare]
            if variable.array or operand.startswith("&"):
                self.emit(f"addiu {register}, $fp, {variable.offset}")
            else:
                self.emit(f"lw   {register}, {variable.offset}($fp)")
        elif bare in program.globals:
            if program.globals[bare].array or operand.startswith("&"):
                self.emit(f"la   {register}, {bare}")
            else:
                self.emit(f"lw   {register}, {bare}")
        else:
            assert bare in program.constants or re.match(r"-?\d|'", operand), (
                self.name,
                operand,
            )
            zero: bool = program.constants.get(bare) == 0
            self.emit(f"li   {register}, {'0' if zero else operand}")

    def emit(self, instruction: str, note: str = "") -> None:
        """Add an instruction to the open bracket."""
        self.group.append((instruction, note))

    def note(self, text: str) -> None:
        """Put a note on the last instruction of the open bracket."""
        if text:
            instruction: str
            instruction, _ = self.group.pop()
            self.group.append((instruction, text))

    def call(self, text: str) -> None:
        """Write a call: the arguments into $a0 to $a3, then `jal`.

        Args:
            text: The call, such as `append(code, &code_length, CODE_MAX, ":")`.
        """
        match: re.Match[str] | None = CALL.match(text)
        assert match is not None, text
        name: str = match.group(1)
        arguments: list[str] = split_arguments(match.group(2))
        for index, argument in enumerate(arguments):
            self.value(argument, f"$a{index}")
        self.emit(f"jal  {name}")

    def branch(self, condition: str, target: str, when: bool) -> None:
        """Go to a label when a condition is true, or when it is false.

        Args:
            condition: A relation, a call, or `!` and a call.
            target: The `.short` label.
            when: Which.
        """
        label: str = self.label(target)
        # LEFT RELATION RIGHT, where LEFT is a variable or a call.
        match: re.Match[str] | None = re.fullmatch(
            rf"(\w+(?:\((?:{QUOTED}|[^\"'])*\))?) (==|!=|<=|>=|<|>) ({QUOTED}|-?\w+)",
            condition,
        )
        if match is None:
            negated: bool = condition.startswith("!")
            self.call(condition.lstrip("!"))
            self.emit(f"{'bnez' if when != negated else 'beqz'} $v0, {label}")
            return
        left: str = match.group(1)
        relation: str = match.group(2)
        right: str = match.group(3)
        if self.program.constants.get(right) == 0:
            right = "0"  # spimulator takes a constant equal to 0 for an undefined one
        register: str = "$t0"
        if CALL.match(left):
            self.call(left)
            register = "$v0"
        else:
            self.value(left, "$t0")
        operation: str = (TRUE_BRANCH if when else FALSE_BRANCH)[relation]
        if right == "0":
            self.emit(f"{operation}z $".replace("$", f"{register}, {label}"))
            return
        if right in self.variables or right in self.program.globals:
            self.value(right, "$t1")
            right = "$t1"
        self.emit(f"{operation:<4} {register}, {right}, {label}")

    def store(self, register: str, target: str) -> None:
        """Store a register in a variable."""
        if target in self.variables:
            self.emit(f"sw   {register}, {self.variables[target].offset}($fp)")
        else:
            assert target in self.program.globals, (self.name, target)
            self.emit(f"sw   {register}, {target}")

    def statement_line(self, text: str, note: str) -> None:
        """Write one whole `= ...` statement.

        Args:
            text: What follows the `=`.
            note: Its note.
        """
        self.flush()
        # What the C shows for an operand written {C text}operand.
        shown: str = re.sub(r"\{([^{}]*)\}[$\w+]+", r"\1", text)
        self.statement = f"{shown};"
        parts: list[str] = text.split()
        if parts[0] == "return":
            if len(parts) > 1:
                operand: str = text.removeprefix("return ")
                if CALL.match(operand):
                    self.call(operand)
                else:
                    self.value(operand, "$v0")
            self.emit("RETURN")
        elif parts[0] == "set":
            target: str
            source: str
            target, source = text.removeprefix("set ").split(" = ", 1)
            self.statement = f"{target} = {source};"
            if source == "0" or self.program.constants.get(source) == 0:
                self.store("$zero", target)
            else:
                self.value(source, "$t0")
                self.store("$t0", target)
        elif parts[0] in {"inc", "dec"}:
            target = parts[1]
            sign: str = "++" if parts[0] == "inc" else "--"
            self.statement = f"{target}{sign};"
            self.value(target, "$t0")
            self.emit(f"addiu $t0, $t0, {'1' if sign == '++' else '-1'}")
            self.store("$t0", target)
        elif len(parts) > 1 and parts[1] == "<-":
            target, source = text.split(" <- ", 1)
            self.statement = f"{target} = {source};"
            self.call(source)
            self.store("$v0", target)
        elif text.startswith("puts("):
            argument: str = text[5:-1]
            self.statement = f"print_string({argument});"
            self.value(argument, "$a0")
            self.emit("li   $v0, 4")
            self.emit("syscall")
        elif text.startswith("cat("):
            target, source = split_arguments(text[4:-1])
            self.statement = f"strcpy(&{target}[strlen({target})], {source});"
            self.value(target, "$a0")
            self.emit("jal  strlen")
            self.value(target, "$t0")
            self.emit("addu $a0, $t0, $v0", f"&{target}[strlen({target})]")
            self.value(source, "$a1")
            self.emit("jal  strcpy")
        else:
            self.call(text)
        self.note(note)

    def instruction(self, text: str) -> None:
        """Write an instruction, its bare variable names made into operands.

        Args:
            text: The instruction.
        """
        operation: str
        rest: str
        operation, _, rest = text.partition(" ")
        operands: list[str] = [o.strip() for o in split_arguments(rest)]
        for index, operand in enumerate(operands):
            if operand.startswith("&"):
                operands[index] = str(self.variables[operand[1:]].offset)
            elif operand in self.variables:
                operands[index] = f"{self.variables[operand].offset}($fp)"
            elif operand.startswith("."):
                operands[index] = self.label(operand)
            else:
                pass  # a register, a number, or a .data label
        self.emit(f"{operation:<4} {', '.join(operands)}".rstrip())

    def line(self, text: str) -> None:
        """Read one line of the shorthand.

        Args:
            text: The line.
        """
        code: str = text
        note: str = ""
        # " ; note" at the end, the ";" outside every literal.
        match: re.Match[str] | None = re.fullmatch(
            rf"((?:{QUOTED}|[^\"'])*?) ; (.*)",
            text,
        )
        if match is not None and not text.startswith((">", "//")):
            code = match.group(1)
            note = match.group(2)
        # ".label:" alone on a line.
        if re.fullmatch(r"\.\w+:", code):
            self.flush()
            self.lines.append(f"{self.label(code[:-1])}:")
        elif code.startswith("// "):
            self.flush()
            self.comment_above(code[3:])
        elif code.startswith("> "):
            self.flush()
            self.statement = code[2:]
        elif code.startswith("= "):
            self.statement_line(code[2:], note)
        elif code.startswith("?"):
            keyword: str
            condition: str
            target: str
            keyword, condition = code[1:].split(" ", 1)
            condition, target = condition.rsplit(" else ", 1)
            self.flush()
            word: str = {"elseif": "else if", "while": "while"}.get(keyword, "if")
            # A flag's test, "x != 0", is written "x" in the C.
            shown: str = condition
            if condition.endswith(" != 0") and condition.split()[0] in FLAGS:
                shown = condition.removesuffix(" != 0")
            self.statement = f"{word} ({shown})"
            self.branch(condition, target, when=False)
            self.note(note)
        elif code.startswith(("bf ", "bt ")):
            condition, target = code[3:].rsplit(", ", 1)
            self.branch(condition, target, when=code.startswith("bt "))
            self.note(note)
        elif code.startswith(("back ", "skip ")):
            self.flush()
            self.statement = "(back to the loop's top)" if code.startswith("back ") else "(skip the else)"
            self.emit(f"j    {self.label(code[5:])}")
            self.note(note)
        elif code.startswith("name_of "):
            self.value(code[8:], "$t0")
            self.emit("sll  $t0, $t0, 2", "index * 4")
            self.emit("lw   $t0, symbol_name($t0)")
            self.emit("la   $t1, names")
            self.emit("addu $t0, $t1, $t0")
        elif code == "ret":
            self.emit("RETURN")
        elif CALL.match(code) and code.split("(")[0].isidentifier():
            self.call(code)
            self.note(note)
        else:
            self.instruction(code)
            self.note(note)


# The C's variables that are tested without a comparison.
FLAGS: frozenset[str] = frozenset(
    {
        "first_run",
        "in_run",
        "printable",
        "type_is_array",
        "is_or",
        "both_unsigned",
        "use_unsigned",
        "negative",
    },
)


def wrap(text: str, prefix: str) -> list[str]:
    """TEXT as comment lines of at most 78 columns, each after PREFIX."""
    lines: list[str] = []
    for word in text.split():
        if lines and len(lines[-1]) + 1 + len(word) <= 78:
            lines[-1] += f" {word}"
        else:
            lines.append(f"{prefix}{word}")
    return lines


def table(title: str, rows: list[tuple[str, str, str, str, str]]) -> list[str]:
    """A SYMBOL TABLE.

    Args:
        title: What follows `SYMBOL TABLE`.
        rows: Name, address, type, bytes and role; the register is always a dash.

    Returns:
        Its lines.
    """
    header: tuple[str, ...] = (
        "C variable",
        "memory addr",
        "register",
        "C type",
        "bytes",
        "role / notes",
    )
    cells: list[tuple[str, ...]] = [
        header,
        *((n, a, "—", t, b.rjust(3).center(5).rstrip(), r) for n, a, t, b, r in rows),
    ]
    widths: list[int] = [max(len(row[i]) for row in cells) for i in range(5)]

    def show(row: tuple[str, ...]) -> str:
        """One row, its cells padded to the columns' widths."""
        padded: list[str] = [c.ljust(w) for c, w in zip(row[:5], widths, strict=True)]
        return f"#  {' | '.join([*padded, row[5]])}".rstrip()

    rule: str = "-+-".join("-" * w for w in widths)
    return [
        f"#  SYMBOL TABLE {title}",
        "#",
        show(header),
        f"#  {rule}-+-{'-' * 27}",
        *(show(row) for row in cells[1:]),
    ]


def write_function(function: Function, body: list[str], roles: dict[str, str]) -> list[str]:
    """One function's lines, its comment block included.

    Args:
        function: The function.
        body: Its shorthand, `end` or `noreturn` last.
        roles: What each variable is.

    Returns:
        The assembly.
    """
    # A line has a call when it is a jal, a call by itself, or a statement or a test
    # with NAME( in it ("puts" is a syscall, and an operand such as 0($t1) is none).
    makes_calls: bool = any(
        re.search(
            r"^jal |^[a-z_]\w*\(|^(?:=|\?\w*|b[ft]) .*?\b(?!puts\b)[a-z_]\w*\(",
            re.sub(QUOTED, "", line.split(" ; ")[0]),
        )
        for line in body
    )
    used: int = 8 if makes_calls else 4
    rows: list[tuple[str, str, str, str, str]] = []
    for variable in function.variables.values():
        used += (variable.bytes + 3) // 4 * 4
        variable.offset = -used
        assert variable.name in roles, (function.name, variable.name)
        role: str = roles.pop(variable.name)
        if variable.name in function.parameters:
            role = f"parameter: {role}"
        rows.append(
            (
                variable.name + ("[]" if variable.array else ""),
                f"{variable.offset}($fp)",
                variable.type_text(),
                str(variable.bytes),
                role,
            ),
        )
    assert not roles, (function.name, roles)
    if makes_calls:
        rows.append(("(saved $ra)", "-4($fp)", "code addr", "4", "return address"))
    rows.append(
        ("(saved $fp)", f"{-8 if makes_calls else -4}($fp)", "frame ptr", "4", "caller's frame pointer"),
    )
    for line in body[:-1]:
        function.line(line)
    function.flush()
    lines: list[str] = function.lines
    # A return at the very end falls into the epilogue.
    epilogue: str = f"{function.name}_return"
    jump: str = f"j    {epilogue}"
    done: list[str] = [line.replace("RETURN", jump) for line in lines]
    if body[-1] == "end" and "RETURN" in lines[-1]:
        single: bool = "-'" not in lines[-1]
        done.pop()
        if not single:
            last: str = done[-1]
            code: str
            shown: str
            code, _, shown = last.partition(" # ")
            opened: bool = "-.  " in shown
            shown = shown.replace("-.  ", "") if opened else shown.replace(" |", "-'", 1)
            done[-1] = f"{code} # {shown}"
    result: list[str] = ["", "", f"# {function.c_signature}"]
    if function.comment:
        result += ["#", *wrap(function.comment, "#  ")]
    result += ["#", *table(f"(routine: {function.name})", rows), f"{function.name}:"]
    pushes: list[tuple[str, str]] = [(f"addiu $sp, $sp, -{used}", "")]
    if makes_calls:
        pushes.append((f"sw   $ra, {used - 4}($sp)", "-> -4($fp)"))
    pushes.append(
        (f"sw   $fp, {used - 8 if makes_calls else used - 4}($sp)", f"-> {-8 if makes_calls else -4}($fp)"),
    )
    pushes.append((f"addiu $fp, $sp, {used}", "$fp = top of our frame"))
    for index, name in enumerate(function.parameters):
        pushes.append((f"sw   $a{index}, {function.variables[name].offset}($fp)", name))
    result += bracket("prologue: build the frame", pushes)
    result += ["", *done]
    if body[-1] == "end":
        if any(jump in line for line in done):
            result.append(f"{epilogue}:")
        pops: list[tuple[str, str]] = []
        if makes_calls:
            pops.append(("lw   $ra, -4($fp)", ""))
        pops += [
            (f"lw   $fp, {-8 if makes_calls else -4}($fp)", "restore caller's $fp"),
            (f"addiu $sp, $sp, {used}", "pop the frame"),
            ("jr   $ra", ""),
        ]
        result += bracket("epilogue: return to the caller", pops)
    return result


def bracket(text: str, pairs: list[tuple[str, str]]) -> list[str]:
    """Several instructions joined by a bracket.

    Args:
        text: The first one's comment.
        pairs: Each instruction and its note.

    Returns:
        The lines.
    """
    lines: list[str] = []
    for index, (instruction, note) in enumerate(pairs):
        mark: str = "-." if index == 0 else ("-'" if index == len(pairs) - 1 else " |")
        shown: str = text if index == 0 else note
        code: str = f"        {instruction}"
        lines.append(f"{code:<{COMMENT_COLUMN - 1}} # {mark}  {shown}".rstrip())
    return lines


def global_section(program: Program) -> tuple[list[str], list[str]]:
    """The global SYMBOL TABLE and the .data section.

    Args:
        program: The whole file, every string seen.

    Returns:
        The table's lines and the section's.
    """
    rows: list[tuple[str, str, str, str, str]] = []
    data: list[str] = ["        .data"]
    for variable in program.globals.values():
        shown: str = variable.name + ("[]" if variable.array else "")
        rows.append(
            (shown, f"{variable.name} (.data)", variable.type_text(), str(variable.bytes), variable.role),
        )
        data.append("        .align 2")
        data.append(f"{variable.name + ':':<19} .space {(variable.bytes + 3) // 4 * 4}")
    # punctuators has an initializer, so the pattern for plain declarations missed it.
    literals: re.Match[str] | None = re.search(
        r"const char\* punctuators =\s*((?:\"[^\"]*\"\s*)+);",
        program.c_text,
    )
    assert literals is not None
    label: str = program.string('"' + "".join(re.findall(r'"([^"]*)"', literals.group(1))) + '"')
    rows.append(
        ("punctuators", "punctuators (.data)", "const char *", "4", "the punctuators, longest first"),
    )
    data += ["        .align 2", f"{'punctuators:':<19} .word {label}"]
    rows.append(('"..."', "s_* (.data)", "char[]", "—", "string literals, each named for its text"))
    data += ["", "# The string literals.  One with a backslash or a character past ASCII is", "# written as bytes."]
    for text, name in program.strings.items():
        value: str = f'.asciiz "{text}"'.replace("\n", "\\n").replace("\t", "\\t")
        value = f'.asciiz "{value[9:-1].replace(chr(34), chr(92) + chr(34))}"'
        if "\\" in text or not text.isascii():
            signed: list[str] = [str(b - 256 if b > 127 else b) for b in text.encode()]
            value = f".byte {', '.join([*signed, '0'])}    # {text!r}"
        data.append(f"{name + ':':<31} {value}")
    return table("(global)", rows), data


def main() -> None:
    """Write the assembly file."""
    program: Program = Program(C_FILE.read_text())
    program.globals["punctuators"] = Variable(
        re.fullmatch(DECLARATION, "const char* punctuators"),  # type: ignore[arg-type]
        program.constants,
    )
    functions: list[str] = []
    # Each function's shorthand: "fn NAME", then its lines up to "end" or "noreturn".
    text: str = "".join((HERE / f"part{n}.txt").read_text() for n in (1, 2, 3))
    for block in re.findall(r"^fn .*?^(?:end|noreturn)$", text, re.MULTILINE | re.DOTALL):
        body: list[str] = [line for line in block.splitlines() if line]
        name: str = body.pop(0).removeprefix("fn ")
        roles: dict[str, str] = {}
        if body[0].startswith(": "):
            for item in body.pop(0)[2:].split(" | "):
                variable: str
                role: str
                variable, role = item.split(" ", 1)
                roles[variable] = role
        functions += write_function(Function(name, program), body, roles)
    del program.globals["punctuators"]
    global_table: list[str]
    data: list[str]
    global_table, data = global_section(program)
    constants: list[str] = [
        f"{name:<17} = {value}{'    # ' + program.constant_notes[name] if program.constant_notes[name] else ''}"
        for name, value in program.constants.items()
        if name not in {"LOOP_LABELS_BYTES", "CELLS_BYTES"} and value != 0
    ]
    header: str = (HERE / "header.txt").read_text()
    canonical: str = (HERE / "canonical.txt").read_text().rstrip()
    header = header.replace("@CANONICAL@", canonical)
    lines: list[str] = [
        *header.replace("@GLOBAL_TABLE@", "\n".join(global_table)).splitlines(),
        "",
        "# The C's #defines, and a few that are one of them less one.  TOKEN_END, BASE_VOID",
        "# and PLACE_VALUE are 0, and written as 0: spimulator takes a constant equal to 0",
        "# for one that is not defined.",
        *constants,
        "",
        *data,
        "",
        "        .text",
        "        .globl main",
        *functions,
    ]
    ASM_FILE.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
