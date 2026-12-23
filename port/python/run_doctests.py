"""Run the doctests of every module in the Python port.

The modules use relative imports, so ``python -m doctest FILE`` can't load them;
this imports each one as part of the package and runs its doctests.  Run from
anywhere: ``python3 port/python/run_doctests.py``.  Exits 1 if any fails.
"""

import doctest
import importlib
import pathlib
import pkgutil
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import spimulator_gui
import spimulator_py

# This one draws the window, with packages only the spimulator-gui image has;
# `make gui-check` runs its doctests.
NEEDS_A_WINDOW: str = "spimulator_gui.app"


def main() -> int:
    """Run every module's doctests.

    Returns:
        0 when all pass, 1 otherwise.
    """
    failed: int = 0
    attempted: int = 0
    names: list[str] = [
        f"{package.__name__}.{info.name}"
        for package in (spimulator_py, spimulator_gui)
        for info in pkgutil.iter_modules(package.__path__)
    ]
    for name in names:
        if name == NEEDS_A_WINDOW:
            continue
        result: doctest.TestResults = doctest.testmod(importlib.import_module(name))
        failed += result.failed
        attempted += result.attempted
    print(f"doctests: {attempted} run, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
