"""Rewrite newSpim in port/haskell/src/State.hs to build Spim by field name.

The positional ``Spim <$> b ... <*> b ...`` chain becomes one do-bind per
field, named like the field and typed with the field's type from
``data Spim``, followed by ``pure Spim {..}`` (RecordWildCards).  Fields and
values are paired by position, mechanically, so no value is transcribed by
hand.  The section comments of ``data Spim`` (``-- spim.c: ...``) are kept
above their groups.

Run from anywhere (paths are relative to the repository root)::

    python3 tasks/adhoc/haskell-port-record-construction-syntax/convert_newspim.py

Idempotent: a second run finds no positional chain and changes nothing.
"""

import pathlib
import re
import sys

REPOSITORY_ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
STATE_HS: pathlib.Path = REPOSITORY_ROOT / "port/haskell/src/State.hs"

# A temporary array a field's IORef starts out holding, by the name newSpim
# gave it, as the expression that builds it.
EMPTY_ARRAYS: dict[str, str] = {
    "emptyText": "newArray (0, 0) Nothing",
    "emptyText2": "newArray (0, 0) Nothing",
    "emptyData": "newArray (0, 0) 0",
    "emptyData2": "newArray (0, 0) 0",
    "emptyData3": "newArray (0, 0) 0",
}


def record_fields(source: str) -> list[tuple[str, str] | str]:
    """Return data Spim's fields in order, with its section comments.

    Args:
        source: the text of State.hs.

    Returns:
        A list whose items are ``(name, type)`` for a field, or a string for a
        section comment (``-- spim.c: command-line options``).
    """
    body: str = source.split("data Spim = Spim\n  {", 1)[1].split("\n  }\n", 1)[0]
    items: list[tuple[str, str] | str] = []
    for line in body.splitlines():
        stripped: str = line.strip().lstrip("{").strip()
        field: re.Match[str] | None = re.fullmatch(r"(\w+) :: (.+?),?", stripped)
        match stripped:
            case "":
                pass
            case _ if stripped.startswith("-- |"):
                pass
            case _ if stripped.startswith("--"):
                items.append(stripped)
            case _ if field is not None:
                items.append((field.group(1), field.group(2)))
            case _:
                sys.exit(f"unrecognized line in data Spim: {line!r}")
    return items


def initial_values(chain: str) -> list[str]:
    """Return the expression for each field, from the applicative chain.

    Args:
        chain: the text from ``Spim`` to the end of newSpim.

    Returns:
        One IO expression per field, in order, with the ``b`` helper spelled
        out as ``newIORef`` and the temporary arrays built in place.
    """
    values: list[str] = []
    for line in chain.splitlines()[1:]:
        expression: str = re.sub(r"^\s*(<\$>|<\*>) ", "", line)
        argument: str = expression.removeprefix("b ")
        match expression:
            case _ if argument in EMPTY_ARRAYS:
                values.append(f"newIORef =<< {EMPTY_ARRAYS[argument]}")
            case _ if expression.startswith("b "):
                values.append(f"newIORef {argument}")
            case _:
                values.append(expression)
    return values


def main() -> None:
    """Rewrite newSpim in place, or report that it is already converted."""
    source: str = STATE_HS.read_text()
    head: str
    definition: str
    head, definition = source.split("newSpim = do\n", 1)
    if "\n  Spim\n    <$>" not in definition:
        print("newSpim is already converted; nothing to do")
        return
    chain: str = "  Spim\n" + definition.split("\n  Spim\n", 1)[1]
    fields: list[tuple[str, str] | str] = record_fields(source)
    names: list[tuple[str, str]] = [f for f in fields if isinstance(f, tuple)]
    values: list[str] = initial_values(chain.rstrip("\n"))
    if len(names) != len(values):
        sys.exit(f"{len(names)} fields but {len(values)} values")
    value_of: dict[str, str] = {
        name: value for (name, _), value in zip(names, values, strict=True)
    }
    lines: list[str] = [
        f"  {item}"
        if isinstance(item, str)
        else f"  {item[0]} :: {item[1]} <- {value_of[item[0]]}"
        for item in fields
    ]
    STATE_HS.write_text(
        head + "newSpim = do\n" + "\n".join(lines) + "\n  pure Spim {..}\n"
    )
    print(f"newSpim: {len(names)} fields converted")


if __name__ == "__main__":
    main()
