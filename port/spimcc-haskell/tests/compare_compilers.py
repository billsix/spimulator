#!/usr/bin/env python3
"""Compare the two spimcc compilers at the edges of the language.

The demos (examples/src/lang/spimcc/test_spimcc.py) use the ordinary parts of SpimC.
Each case here is a small program at an edge of it: one that both compilers must refuse
with an error naming the same line, or one that both must compile to a program that
prints the same text.  And the C compiler, compiled by the Haskell one and run on the
simulator, must write the same assembly for a demo as its native build.  The Haskell compiler defines the language, so its answer must be
the one written here; KNOWN lists the cases where the C compiler's is not, and a case
that starts to agree must leave that list.

Usage:
    compare_compilers.py SPIMULATOR SPIMCC SPIMCC_HASKELL

Exit status: 0 if every case is as described, 1 otherwise.
"""

import concurrent.futures
import os
import pathlib
import re
import subprocess
import sys
import tempfile

EXAMPLES: pathlib.Path = pathlib.Path(__file__).resolve().parents[3] / "examples/src"
# The C compiler translated to MIPS by hand.
BY_HAND: pathlib.Path = EXAMPLES / "lang/spimcc/spimcc.asm"

# An error's line number: "spimcc: line 12: ...".
ERROR_LINE: re.Pattern[str] = re.compile(r"^spimcc: line (\d+): ")


def main_with(body: str, before: str = "") -> str:
    """Build a program around the statements to test.

    Args:
        body: What `_start` does, declarations first; it starts on line 2 after `before`.
        before: File-scope declarations, one line of them.

    Returns:
        The program's source.
    """
    return f"{before}void _start(void) {{\n{body}\n  os_exit(0);\n}}\n"


# Each program that compiles, and what it prints.
ACCEPTED: dict[str, tuple[str, str]] = {
    "the longest punctuator": (
        main_with("int a; int b; a = 7; b = 2; print_int(a- -b); print_int(a<<1>>2);"),
        "93",
    ),
    "unary operators nest": (
        main_with("int a; a = 5; print_int(- -a); print_int(!!a); print_int(~-a);"),
        "514",
    ),
    "precedence of & and ==": (main_with("print_int(6 & 3 == 3);"), "0"),
    "|| and && give 0 or 1": (main_with("print_int(7 && 9); print_int(0 || 5);"), "11"),
    "the right operand is skipped": (
        main_with(
            "int a; a = 0 && f(); print_int(a); a = 1 || f(); print_int(a);",
            "int f(void) { print_char('f'); return 1; } ",
        ),
        "01",
    ),
    "unsigned division, shift and comparison": (
        main_with(
            "unsigned int u; u = 0; u = u - 1; print_int(u / 2147483647);"
            " print_int(u >> 31); print_int(u > 1); print_int(-1 > 1);",
        ),
        "2110",
    ),
    "a pointer counts in elements": (
        main_with(
            "int a[4]; int *p; int *q; p = a; q = p + 3; *q = 42;"
            " print_int(a[3]); print_int(q - p); p++; p += 1; print_int(q - p);",
        ),
        "4231",
    ),
    "2[a] is a[2]": (
        main_with("int a[3]; a[2] = 8; print_int(*(2 + a)); print_int(2[a]);"),
        "88",
    ),
    "an element's address is computed once": (
        main_with(
            "int a[2]; a[1] = 3; a[f()] += 4; print_int(a[1]);",
            "int f(void) { print_char('f'); return 1; } ",
        ),
        "f7",
    ),
    "a cast keeps the low byte": (
        main_with("print_int((char)200); print_int((unsigned char)456);"),
        "-56200",
    ),
    "sizeof": (
        main_with(
            "char a[10]; char *p; print_int(sizeof a); print_int(sizeof(p));"
            " print_int(sizeof(char)); print_int(sizeof a / sizeof a[0]);",
        ),
        "104110",
    ),
    "the sizes of the sized types": (
        main_with(
            "uint16_t a[5]; print_int(sizeof(int8_t)); print_int(sizeof(uint8_t));"
            " print_int(sizeof(int16_t)); print_int(sizeof a); print_int(sizeof(int32_t));"
            " print_int(sizeof(uint32_t)); print_int(sizeof(size_t));",
        ),
        "11210444",
    ),
    "a variable keeps only what its type holds": (
        main_with(
            "int8_t a; uint8_t b; int16_t c; uint16_t d; uint32_t e;"
            " a = 200; print_int(a); b = 456; print_int(b); c = 40000; print_int(c);"
            " d = 70000; print_int(d); d--; print_int(d); e = 0; e--; print_int(e > 1);",
        ),
        "-56200-25536446444631",
    ),
    "a cast to 16 bits": (
        main_with("print_int((int16_t)40000); print_int((uint16_t)-1);"),
        "-2553665535",
    ),
    "a pointer to 16 bits counts in halves": (
        main_with(
            "int16_t *p; p = t + 1; print_int(*p); print_int(p[1]); p++;"
            " print_int(p - t); p += 1; print_int(*p); print_int(2[t]);",
            "int16_t t[5] = {7, -8, 9, 10}; ",
        ),
        "-892109",
    ),
    "a file-scope table of each size": (
        main_with(
            "print_int(t1[1]); print_int(t2[1]); print_int(t3[1]); print_int(t4[2]);",
            "uint8_t t1[2] = {1, 255}; uint16_t t2[3] = {1, 65535}; int8_t t3[2] = {1, -1};"
            " uint32_t t4[] = {1, 2, 3}; ",
        ),
        "25565535-13",
    ),
    "16-bit operands are widened to int": (
        main_with(
            "uint16_t a; int32_t b; a = 1; b = -1; print_int(b < a);"
            " a = 65535; print_int(a + a);",
        ),
        "1131070",
    ),
    "return converts to the function's type": (
        main_with(
            "print_int(f1(456)); print_int(f2(40000)); print_int(f3(200));",
            "uint8_t f1(int n) { return n; } int16_t f2(int n) { return n; }"
            " char f3(int n) { return n; } ",
        ),
        "200-25536-56",
    ),
    "sizeof is unsigned": (
        main_with("int a; a = -1; print_int(a < sizeof(int));"),
        "0",
    ),
    "the types can still have their plain names": (
        main_with(
            "unsigned int a; long b; unsigned char c; a = 0; a--; b = -1; c = 255;"
            " print_int(a > 1); print_int(b); print_int(c);",
        ),
        "1-1255",
    ),
    "INT32_MIN and INT32_MAX": (
        main_with("print_int(INT32_MIN + INT32_MAX);"),
        "-1",
    ),
    "adjacent strings are one": (main_with('print_string("a" "b\\n");'), "ab\n"),
    "a #define's names are looked up at its use": (
        main_with("print_int(TWICE);", "\n#define TWICE (ONE + ONE)\n#define ONE 21\n"),
        "42",
    ),
    "a local hides a #define": (
        main_with("int N; N = 4; print_int(N);", "\n#define N 9\n"),
        "4",
    ),
    "a comment runs on after a #define": (
        main_with("print_int(N);", "\n#define N 9 /* nine\n   lives */\n"),
        "9",
    ),
    "continue in a for takes the step": (
        main_with(
            "int i; for (i = 0; i < 5; i++) { if (i == 2) continue; print_int(i); }",
        ),
        "0134",
    ),
    "continue in a do tests again": (
        main_with(
            "int i; i = 0; do { i++; if (i == 2) continue; print_int(i); } while (i < 3);",
        ),
        "13",
    ),
    "a for with no parts": (
        main_with("int i; i = 0; for (;;) { if (i == 3) break; i++; } print_int(i);"),
        "3",
    ),
    "else belongs to the nearest if": (
        main_with("if (1) if (0) print_int(1); else print_int(2);"),
        "2",
    ),
    "file-scope initializers": (
        main_with(
            "int **p; p = (int **)t; print_int(a[1] + a[4]); print_int(p[1][0]);"
            " print_int(c); print_string(s);",
            "int a[5] = {1, -2, 3}; void *t[] = {0, a}; int c = 'A'; char s[] = \"ok\"; ",
        ),
        "-2165ok",
    ),
    "a prototype, and mutual recursion": (
        main_with(
            "print_int(even(10));",
            "int odd(int n); int even(int n) { if (n == 0) return 1; return odd(n - 1); }"
            " int odd(int n) { if (n == 0) return 0; return even(n - 1); } ",
        ),
        "1",
    ),
    "octal numbers": (main_with("print_int(0644);"), "420"),
    "every escape sequence": (
        main_with(
            "print_int('\\b'); print_int('\\f'); print_int('\\v'); print_int('\\a');"
            " print_int('\\012');",
        ),
        "81211710",
    ),
    "a character is a signed char": (main_with("print_int('\\377');"), "-1"),
    "a string shorter than its array": (
        main_with(
            "s[4] = 'x'; print_string(after);",
            'char s[8] = "ab"; char after[8] = "cd"; ',
        ),
        "cd",
    ),
    "a hexadecimal #define as a length": (
        main_with("print_int(sizeof a);", "\n#define N 0x10\nchar a[N]; "),
        "16",
    ),
    "a #define that starts with a number": (
        main_with("print_int(N);", "\n#define N 8 / 2\n"),
        "4",
    ),
    "void * counts bytes": (
        main_with(
            "char *p; void *q; p = s; q = p; q = q + 1; p = (char *)q; print_char(*p);",
            'char s[] = "xy"; ',
        ),
        "y",
    ),
}

# Each program that is refused, and the line its error names (None: any line).
REFUSED: dict[str, tuple[str, int | None]] = {
    "a declaration after a statement": (main_with("  os_exit(1);\n  int a;"), 3),
    "a declaration in a block": (main_with("  {\n    int a;\n  }"), 3),
    "a declaration in a for": (main_with("for (int i = 0; i < 3; i++) os_exit(i);"), 2),
    "two names in a declaration": (main_with("int a, b;"), 2),
    "a static local": (main_with("static int a;"), 2),
    "an array of arrays": ("int a[2][3];\n", 1),
    "five parameters": ("int f(int a, int b, int c, int d, int e) { return 1; }\n", 1),
    "five arguments": (main_with("f(1, 2, 3, 4, 5);"), 2),
    "break outside a loop": (main_with("break;"), 2),
    "an undeclared name": (main_with("print_int(nothing);"), 2),
    "assignment to a value": (main_with("f() = 1;"), 2),
    "an expression alone": (main_with("int a;\n  a;"), 3),
    "++ as a value": (main_with("int a;\n  a = a++;"), 3),
    "= as a value": (main_with("int a;\n  int b;\n  a = b = 1;"), 4),
    "the conditional operator": (main_with("int a;\n  a = 1 ? 2 : 3;"), 3),
    "the comma operator": (main_with("int a;\n  a = 1, 2;"), 3),
    "switch": (main_with("switch (1) { }"), 2),
    "struct": ("struct point { int x; };\n", 1),
    "double": ("double x;\n", 1),
    "[] with no initializer": ("int a[];\n", 1),
    "an address of a value": (main_with("int *p;\n  p = &3;"), 3),
    "an array's length that is a variable": ("int n;\nint a[n];\n", 2),
    "an initializer that is a sum": ("int a = 1 + 2;\n", 1),
    "a #define over two lines": ("#define A 1 + \\\n  2\nint a;\n", None),
    "a brace left open": (main_with("while (1) {"), 5),
    "a local array with an initializer": (main_with('char s[4] = "abc";'), 2),
    "* on a value that is no pointer": (main_with("int a;\n  a = *f(1);"), 3),
    "[] on two integers": (main_with("int a;\n  a = 1[2];"), 3),
    "an array as a parameter": ("int f(int a[4]) { return a[0]; }\n", 1),
}

# Cases where the C compiler does something else, and what it does.
KNOWN: dict[str, str] = {}


def run(command: list[str], text: str) -> tuple[int, str]:
    """Run a program with text on its standard input.

    Args:
        command: The program and its arguments.
        text: Its input.

    Returns:
        Its exit status and what it printed.
    """
    done: subprocess.CompletedProcess[str] = subprocess.run(
        command,
        input=text,
        capture_output=True,
        text=True,
        timeout=60,
        check=False,
    )
    return done.returncode, done.stdout


def problem(name: str, compiler: str, spimulator: str) -> str | None:
    """Try one case with one compiler.

    Args:
        name: The case, a key of ACCEPTED or of REFUSED.
        compiler: The compiler's path.
        spimulator: The simulator's path.

    Returns:
        None if the compiler does what the case says, else what it does.
    """
    status: int
    output: str
    if name in REFUSED:
        source: str
        line: int | None
        source, line = REFUSED[name]
        status, output = run([compiler], source)
        error: re.Match[str] | None = ERROR_LINE.match(output)
        if status == 0 or error is None:
            return "accepts it"
        return (
            None
            if line in (None, int(error[1]))
            else f"names line {error[1]}, not {line}"
        )
    source, expected = ACCEPTED[name]
    status, output = run([compiler], source)
    if status != 0:
        return f"refuses it: {output.strip()}"
    with tempfile.TemporaryDirectory() as folder:
        program: pathlib.Path = pathlib.Path(folder) / "case.asm"
        program.write_text(output)
        status, output = run([spimulator, "-quiet", "-f", str(program)], "")
    return (
        None
        if (status, output) == (0, expected)
        else f"prints {output!r}, not {expected!r}"
    )


def by_hand_problem(name: str, compiler: str, spimulator: str) -> str | None:
    """Try one case with the hand translation, spimcc.asm.

    Args:
        name: The case, a key of ACCEPTED or of REFUSED.
        compiler: The C compiler's native build.
        spimulator: The simulator's path.

    Returns:
        None if it writes what the native build writes, else what it writes.
    """
    source: str = (REFUSED if name in REFUSED else ACCEPTED)[name][0]
    want: tuple[int, str] = run([compiler], source)
    got: tuple[int, str] = run([*on_spim(spimulator), "-f", str(BY_HAND)], source)
    return None if got == want else f"writes {got!r}, not {want!r}"


def on_spim(spimulator: str) -> list[str]:
    """The command that runs a compiler on the simulator, but for its own file.

    Args:
        spimulator: The simulator's path.

    Returns:
        The command, with the library the compiler calls.
    """
    library: pathlib.Path = EXAMPLES / "lib/libstr/libstr.asm"
    # spimcc's arrays need more than spimulator's default data segment
    return [spimulator, "-quiet", "-ldata", "8000000", "-f", str(library)]


def compiled_compiler(spimulator: str, compiler_c: str, compiler_haskell: str) -> bool:
    """Compile the C compiler with the Haskell one and run it on the simulator.

    Args:
        spimulator: The simulator's path.
        compiler_c: The C compiler's native build.
        compiler_haskell: The Haskell compiler's path.

    Returns:
        Whether it compiles helloworld.c as its native build does.
    """
    demo: str = (EXAMPLES / "intro/helloworld/helloworld.c").read_text()
    with tempfile.TemporaryDirectory() as folder:
        program: pathlib.Path = pathlib.Path(folder) / "spimcc.asm"
        program.write_text(
            run([compiler_haskell], (EXAMPLES / "lang/spimcc/spimcc.c").read_text())[1],
        )
        return run([compiler_c], demo) == run(
            [*on_spim(spimulator), "-f", str(program)],
            demo,
        )


def main() -> int:
    """Run every case with both compilers and print one line for each.

    Returns:
        The exit status.
    """
    spimulator, compiler_c, compiler_haskell = sys.argv[1:]
    cases: list[str] = [*ACCEPTED, *REFUSED]
    failed: int = 0
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        by_c: list[str | None] = list(
            pool.map(lambda name: problem(name, compiler_c, spimulator), cases),
        )
        by_haskell: list[str | None] = list(
            pool.map(lambda name: problem(name, compiler_haskell, spimulator), cases),
        )
        by_hand: list[str | None] = list(
            pool.map(lambda name: by_hand_problem(name, compiler_c, spimulator), cases),
        )
    for name, c, haskell, hand in zip(cases, by_c, by_haskell, by_hand, strict=True):
        if hand is not None:
            verdict: str = f"FAIL: {name}: spimcc.asm {hand}"
        elif haskell is not None:
            verdict = f"FAIL: {name}: spimcc-haskell {haskell}"
        elif c is not None and name not in KNOWN:
            verdict = f"FAIL: {name}: spimcc {c}"
        elif c is None and name in KNOWN:
            verdict = f"FAIL: {name}: spimcc now agrees; take it out of KNOWN"
        elif c is not None:
            verdict = f"PASS: {name} (known difference: spimcc {KNOWN[name]})"
        else:
            verdict = f"PASS: {name}"
        failed += verdict.startswith("FAIL")
        print(verdict)
    if not compiled_compiler(spimulator, compiler_c, compiler_haskell):
        print(
            "FAIL: spimcc.c, compiled by spimcc-haskell, differs from its native build"
        )
        failed += 1
    print(f"{len(cases) - failed}/{len(cases)} as described")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
