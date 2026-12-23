"""Run session commands from a file and print each answer as a line of JSON.

``python3 -m spimulator_gui.trace COMMANDS``, from ``port/python``.  The Rust port's
``spimulator-session`` does the same, and ``port/harness/compare_sessions.py`` compares
the two.  The commands are in a file because the simulated program reads stdin.
"""

import pathlib
import sys

from .session import Json, Session, command, dumps


def main(arguments: list[str]) -> int:
    """Run the commands in the file arguments[0].

    Args:
        arguments: the command line after the program's name.

    Returns:
        int: the exit status.
    """
    if len(arguments) != 1:
        print("usage: python3 -m spimulator_gui.trace COMMANDS", file=sys.stderr)
        return 2
    lines: list[str] = pathlib.Path(arguments[0]).read_text().splitlines()
    session: Session = Session()
    for line in lines:
        answer: Json
        try:
            answer = command(session, line)
        except ValueError:
            answer = {"error": line}
        print(dumps(answer), flush=True)
    session.close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
