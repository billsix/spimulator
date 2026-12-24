"""Run the Python graphical teaching mode and report widgets that share an ID.

Dear ImGui tells widgets apart by ID, and a click on the second of two with the same ID
is lost. It warns only about the one under the pointer. This looks at every widget of a
frame, reports each pair once on stderr, and draws collapsed parts open. The C program
does the same by itself when ``SPIMULATOR_GUI_CHECK_IDS`` is set.

    PYTHONPATH=port/python python3 port/gui/check_ids.py [PROGRAM.asm ...]
"""

import functools
import sys
from collections.abc import Callable
from typing import Any

from imgui_bundle import imgui

from spimulator_gui import app

# The functions of the module that draw one widget each, with its label first.
WIDGETS: tuple[str, ...] = (
    "button",
    "checkbox",
    "collapsing_header",
    "input_text",
    "input_text_with_hint",
    "selectable",
    "text_link",
)

# The label of each widget ID in the frame being drawn, and the IDs already reported.
labels: dict[int, str] = {}
reported: set[int] = set()


def see_item(label: str) -> None:
    """Look at the widget drawn last."""
    identifier: int = imgui.get_item_id()
    if identifier not in labels:
        labels[identifier] = label
    elif identifier not in reported:
        reported.add(identifier)
        print(
            f'Two widgets have the same ID: "{labels[identifier]}" and "{label}"',
            file=sys.stderr,
        )
    else:
        pass  # reported in an earlier frame


def main() -> int:
    """Put a check behind each function that draws a widget, and run the program."""

    def watched(draw: Callable[..., Any]) -> Callable[..., Any]:
        @functools.wraps(draw)
        def drawn(label: str, *arguments: Any, **named: Any) -> Any:
            if draw.__name__ == "collapsing_header":
                imgui.set_next_item_open(True)
            result: Any = draw(label, *arguments, **named)
            see_item(label)
            return result

        return drawn

    for name in WIDGETS:
        setattr(imgui, name, watched(getattr(imgui, name)))
    new_frame: Callable[[], None] = imgui.new_frame

    def start_frame() -> None:
        labels.clear()
        new_frame()

    imgui.new_frame = start_frame
    return app.main()


if __name__ == "__main__":
    sys.exit(main())
