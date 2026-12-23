"""Replace the C constructs that the example assembly does not have, by stage.

Each stage is one construct of
``tasks/reference/example-c-assembly-mismatches.md``: ``statics`` (static locals,
and ``sizeof`` of the buffers they are), ``steps`` (``++`` and ``--`` as values)
and ``branches`` (``?:``, ``switch``, ``enum``, a shared loop variable). The edits
cover the C and the comments of the ``.asm`` that quote it. Every edit must match
the number of times given, or nothing is written.

Usage: python3 replace_constructs.py statics|steps|branches    (from anywhere)
"""

import pathlib
import re
import sys

SOURCES: pathlib.Path = pathlib.Path(__file__).resolve().parents[3] / "examples" / "src"

# (file, regular expression, replacement, how many matches there must be)
type Edit = tuple[str, str, str, int]

TEES: list[str] = ["arguments/tee/tee", "arguments/tee/tee-dynamic"]
RPNS: list[str] = [f"algorithms/rpn/{n}" for n in ("rpn", "rpn-3-float")]
EVALS: list[str] = [f"algorithms/rpn/{n}" for n in ("rpn-eval", "rpn-eval-test")]
TAILS: list[str] = ["transforms/tail/tail", "transforms/tail/tail-dynamic"]


def static_buffer(file: str, kind: str, before: str) -> list[Edit]:
    """Move the static local ``buf`` to file scope, above the line ``before``."""
    return [
        (file, rf"\n  static {kind} buf\[BUFSIZE\];", "", 1),
        (file, rf"\n({before})", rf"\nstatic {kind} buf[BUFSIZE];\n\n\1", 1),
    ]


MAIN: str = r"int my_main\(int argc, char\*\* argv\) \{"

STATICS: list[Edit] = [
    *[e for f in TEES for e in static_buffer(f + ".c", "char", MAIN)],
    *static_buffer("fileio/cat/cat.c", "char", MAIN),
    *static_buffer("fileio/cp/cp.c", "char", MAIN),
    *static_buffer("fileio/cksum/cksum.c", "unsigned char", MAIN),
    *static_buffer("fileio/cksum/cksum-core.c", "unsigned char", MAIN),
    *static_buffer(
        "fileio/nologin/nologin.c",
        "char",
        r"__attribute__\(\(noreturn\)\) void _start\(void\) \{",
    ),
    (
        "fileio/nologin/nologin.c",
        r'\n  static const char alt\[\] = ("[^"]*");',
        "",
        1,
    ),
    (
        "fileio/nologin/nologin.c",
        r"(static const char path\[\] = .*\n)",
        r'\1static const char altMessage[] = "The account is currently unavailable.\\n";'
        "\n",
        1,
    ),
    (
        "fileio/nologin/nologin.c",
        r"os_write\(STDOUT, alt, sizeof\(alt\) - 1\)",
        "print_string(altMessage)",
        1,
    ),
    (
        "fileio/nologin/nologin.asm",
        r"#  alt\[\]       \| altMessage",
        "#  altMessage  | altMessage",
        1,
    ),
    (
        "fileio/nologin/nologin.asm",
        r"os_write\(STDOUT, alt, \.\.\.\);",
        "print_string(altMessage);",
        1,
    ),
    *[
        (f + ".c", r"sizeof\(buf\)", "BUFSIZE", 1)
        for f in (
            *TEES,
            "fileio/cat/cat",
            "fileio/cp/cp",
            "fileio/cksum/cksum",
            "fileio/nologin/nologin",
        )
    ],
    *[
        (f, r"char buf\[16\];", "char buf[DIGITS_MAX];", 1)
        for f in ("print-int.c", "print-uint.c")
    ],
    *[
        (f, r"\(int\)sizeof\(buf\)", "DIGITS_MAX", 2)
        for f in ("print-int.c", "print-uint.c")
    ],
    *[
        (
            f,
            r'(#include "io.h"\n)',
            r"\1" "\n#define DIGITS_MAX 16 /* the digits of a 32-bit integer fit */\n",
            1,
        )
        for f in ("print-int.c", "print-uint.c")
    ],
    (
        "algorithms/bubble-sort/bubble-sort-core-test.c",
        r"\(int\)\(sizeof\(lens\) / sizeof\(lens\[0\]\)\)",
        "7",
        1,
    ),
    (
        "algorithms/rpn/rpn-eval-test.c",
        r"\(int\)\(sizeof\(cases\) / sizeof\(cases\[0\]\)\)",
        "10",
        1,
    ),
    (
        "fileio/cksum/cksum-core-test.c",
        r"\(int\)\(sizeof\(lens\) / sizeof\(lens\[0\]\)\)",
        "5",
        1,
    ),
    (
        "lang/calc/calc-eval-test.c",
        r"\(int\)\(sizeof\(cases\) / sizeof\(cases\[0\]\)\)",
        "8",
        1,
    ),
]

STEPS: list[Edit] = [
    *[
        edit
        for f in (*RPNS, *EVALS)
        for edit in (
            (
                f + ".c",
                r"stack\[depth\+\+\] = (value|result);",
                r"stack[depth] = \1;\n      depth++;",
                2,
            ),
            (
                f + ".c",
                r"(right|left) = stack\[--depth\];",
                r"depth--;\n      \1 = stack[depth];",
                2,
            ),
        )
    ],
    *[(f + ".c", r"fds\[nfds\+\+\] = fd;", "fds[nfds] = fd;\n    nfds++;", 1) for f in TEES],
    (
        "algorithms/rpn/rpn-eval.c",
        r"input\[n\+\+\] = \(char\)c;",
        "input[n] = (char)c;\n      n++;",
        1,
    ),
    (
        "fileio/cksum/cksum-core.c",
        r"buf\[len\+\+\] = \(unsigned char\)c;",
        "buf[len] = (unsigned char)c;\n      len++;",
        1,
    ),
    (
        "fileio/comm/comm.c",
        r"if \(len < room\) buffer\[len\+\+\] = c;",
        "if (len < room) {\n      buffer[len] = c;\n      len++;\n    }",
        1,
    ),
    (
        "lang/calc/calc-eval.c",
        r"line\[n\+\+\] = \(char\)c;",
        "line[n] = (char)c;\n        n++;",
        1,
    ),
    (
        "transforms/base64/base64.c",
        r"trio\[filled\+\+\] = \(unsigned char\)c;",
        "trio[filled] = (unsigned char)c;\n      filled++;",
        1,
    ),
    (
        "transforms/cut/cut.c",
        r"v = v \* 10 \+ \(\*text\+\+ - '0'\);",
        "v = v * 10 + (*text - '0');\n    text++;",
        2,
    ),
    ("transforms/cut/cut.c", r"line\[len\+\+\] = c;", "line[len] = c;\n      len++;", 1),
    ("transforms/tac/tac.c", r"buf\[total\+\+\] = c;", "buf[total] = c;\n    total++;", 1),
    *[
        (
            f + ".c",
            r"cur_line\[cur_line_len\+\+\] = c;",
            "cur_line[cur_line_len] = c;\n      cur_line_len++;",
            1,
        )
        for f in TAILS
    ],
    (
        "transforms/uniq/uniq.c",
        r"cur_line\[cur_len\+\+\] = c;",
        "cur_line[cur_len] = c;\n      cur_len++;",
        1,
    ),
]

EXIT_STATUS: Edit = (
    "",
    r"  return n < 0 \? 1 : 0;",
    "  if (n < 0) return 1; /* the read failed */\n  return 0;",
    1,
)
BRANCHES: list[Edit] = [
    *[
        (f, *EXIT_STATUS[1:])
        for f in (*[t + ".c" for t in TEES], "fileio/cat/cat.c", "fileio/cp/cp.c")
    ],
    *[
        edit
        for f in TEES
        for edit in (
            (f + ".c", r"\n  int i;\n", "\n  int i;\n  int j;\n", 1),
            (
                f + ".c",
                r"for \(i = 0; i < nfds; i\+\+\) os_write\(fds\[i\], buf, n\);",
                "for (j = 0; j < nfds; j++) os_write(fds[j], buf, n);",
                1,
            ),
            (
                f + ".c",
                r"for \(i = 0; i < nfds; i\+\+\) os_close\(fds\[i\]\);",
                "for (j = 0; j < nfds; j++) os_close(fds[j]);",
                1,
            ),
        )
    ],
    *[
        (
            f + ".c",
            r"  count = \(total < n\) \? total : n;\n  start = \(total <= n\) \? 0 : slot;\n",
            "  if (total <= n) {\n    count = total;\n    start = 0;\n  } else {\n"
            "    count = n;\n    start = slot;\n  }\n",
            1,
        )
        for f in TAILS
    ],
    *[
        (
            "transforms/base64/base64.c",
            rf"    b{at} = \(filled > {at}\) \? trio\[{at}\] : 0;\n",
            f"    if (filled > {at}) {{\n      b{at} = trio[{at}];\n    }} else {{\n"
            f"      b{at} = 0;\n    }}\n",
            1,
        )
        for at in (1, 2)
    ],
    (
        "lib/libstr-demo/str-demo.c",
        r"  print_string\(ok \? s_pass : s_fail\);\n",
        "  if (ok) {\n    print_string(s_pass);\n  } else {\n"
        "    print_string(s_fail);\n  }\n",
        1,
    ),
    *[
        (
            f + ".c",
            r"enum eval_status \{\n  EVAL_OK,\n  EVAL_OVERFLOW,\n  EVAL_UNDERFLOW,\n"
            r"  EVAL_BAD_INPUT,\n  EVAL_EMPTY,\n\};\n",
            "#define EVAL_OK 0\n#define EVAL_OVERFLOW 1\n#define EVAL_UNDERFLOW 2\n"
            "#define EVAL_BAD_INPUT 3\n#define EVAL_EMPTY 4\n",
            1,
        )
        for f in EVALS
    ],
    (
        "lang/calc/calc-tree.c",
        r"enum \{ NODE_NUM, NODE_BINOP, NODE_NEG \};\n",
        "#define NODE_NUM 0\n#define NODE_BINOP 1\n#define NODE_NEG 2\n",
        1,
    ),
    (
        "lang/calc/calc-tree.c",
        r"  switch \(node->op\) \{\n    case '\+':\n(      return left \+ right;\n)"
        r"    case '-':\n(      return left - right;\n)"
        r"    case '\*':\n(      return left \* right;\n)"
        r"    case '/':\n      return left / right;\n    default:\n[^\n]*\n  \}\n",
        "  if (node->op == '+') {\n\\1  } else if (node->op == '-') {\n\\2"
        "  } else if (node->op == '*') {\n\\3  } else {\n"
        "      return left / right; /* the grammar admits only + - * / */\n  }\n",
        1,
    ),
]

# The same constructs as the assembly's comments quote them, for every .asm file:
# (stage, regular expression, replacement).
COMMENTS: list[tuple[str, str, str]] = [
    ("statics", r"os_read\((\w+), buf, sizeof\(buf\)\)", r"os_read(\1, buf, BUFSIZE)"),
    ("statics", r"int pos = \(int\)sizeof\(buf\);", "int pos = DIGITS_MAX;"),
    ("statics", r"case_count = \(int\)\(sizeof\((?:lens|cases)\)(?: /)?$", "case_count = N;"),
    ("statics", r"( / |   +)sizeof\((?:lens|cases)\[0\]\)\);  \(?(\d+)\)?", r"  N is \2"),
    ("statics", r"sizeof\(cases\) / sizeof\(cases\[0\]\) = (\d+)", r"the number of cases, \1"),
    ("steps", r"(\w+)\[(\w+)\+\+\] = ([^;]+?)(;|$)", r"\1[\2] = \3; \2++\4"),
    ("steps", r"(\w+) = stack\[--depth\];", r"depth--; \1 = stack[depth];"),
    ("steps", r"\(\*text\+\+ - '0'\);", "(*text - '0'); text++;"),
    ("branches", r"return n < 0 \? 1 : 0;", "if (n < 0) return 1;"),
    ("branches", r"count = min\(total, n\);  start = \(total <= n\) \? 0 : slot", "count = min(total, n), and the oldest line's slot"),
    ("branches", r"mirror enum eval_status in", "mirror the EVAL_* constants in"),
    ("branches", r"enum eval_status", "EVAL_*"),
    ("branches", r"switch \(node->op\)", "if (node->op == '+') ..."),
    ("branches", r"working copy for the switch", "working copy"),
    ("branches", r"#  \|  case '([-+])'", r"#  |  == '\1'"),
    ("branches", r"# -'  case '\*'", "# -'  == '*'"),
    ("branches", r"# -\.  case '/': return", "# -.  else return"),
    ("branches", r"\(C's default is unreachable\)", "(only '/' is left)"),
    ("branches", r" \(C's i, reused\)", ""),
]

STAGES: dict[str, list[Edit]] = {
    "statics": STATICS,
    "steps": STEPS,
    "branches": BRANCHES,
}


def main() -> int:
    """Apply the edits of the stage named on the command line."""
    texts: dict[str, str] = {}
    good: bool = True
    for file, pattern, replacement, expected in STAGES[sys.argv[1]]:
        text: str = texts.get(file) or (SOURCES / file).read_text()
        count: int
        texts[file], count = re.subn(pattern, replacement, text)
        if count != expected:
            print(f"{file}: {count} matches, not {expected}, for {pattern}")
            good = False
    if good:
        for file, text in texts.items():
            (SOURCES / file).write_text(text)
        for path in sorted(SOURCES.rglob("*.asm")):
            before: str = path.read_text()
            after: str = before
            for stage, pattern, replacement in COMMENTS:
                if stage == sys.argv[1]:
                    after = re.sub(pattern, replacement, after, flags=re.MULTILINE)
            if after != before:
                path.write_text(after)
        print(f"{len(texts)} files changed")
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
