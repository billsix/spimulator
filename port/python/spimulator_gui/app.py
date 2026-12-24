"""The graphical teaching mode: step a MIPS program and look inside the machine.

The window shows little text at a time.  What a word or a number means is behind its
link: a click explains it in the explanation window, and Ctrl-click opens another one.
A register or an address leads to where it is in the Registers or the Memory window.

The work is done by :class:`spimulator_gui.session.Session`; this module draws it with
Dear ImGui.  The Tauri program in ``port/rust/tauri`` is the same thing on the Rust port.

    spimulator-python-gui [PROGRAM.asm ... [-- ARGUMENT ...]]
"""

import argparse
import dataclasses
import os
import pathlib
import re
import sys
import time
from collections.abc import Callable
from typing import Any

import glfw
import OpenGL.GL as GL
from imgui_bundle import imgui
from imgui_bundle.python_backends.glfw_backend import GlfwRenderer

from spimulator_gui import pages
from spimulator_gui.pages import FORMATS, Demo, Page, Piece
from spimulator_gui.session import Json, Session
from spimulator_py.registers import INTEGER_REGISTER_NAMES

# The program loaded when none is named.
FIRST_DEMO: str = "print1through10"

# While a program runs, the seconds of each frame spent running it, and the
# instructions between looks at the clock.
RUN_SECONDS: float = 0.012
RUN_STEPS: int = 100

SIZE: tuple[int, int] = (1440, 900)
FONT_SIZE: float = 17.0
FONTS: tuple[str, ...] = (
    "/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
)

# The registers of a state, in order.  Programs write $zero for the engine's $r0.
REGISTERS: tuple[str, ...] = ("zero", *INTEGER_REGISTER_NAMES[1:], "pc", "hi", "lo")
REGISTER_PAGES: dict[str, str] = {
    "zero": "reg:r0",
    "pc": "term:program-counter",
    "hi": "term:hi-lo",
    "lo": "term:hi-lo",
}
STACK_POINTER: int = 29
FRAME_POINTER: int = 30

PLAIN: imgui.ImVec4 = imgui.ImVec4(1.0, 1.0, 1.0, 1.0)
LINK: imgui.ImVec4 = imgui.ImVec4(0.45, 0.70, 1.0, 1.0)
STRONG: imgui.ImVec4 = imgui.ImVec4(1.0, 0.85, 0.55, 1.0)
CHANGED: imgui.ImVec4 = imgui.ImVec4(1.0, 0.75, 0.30, 1.0)
QUIET: imgui.ImVec4 = imgui.ImVec4(0.62, 0.62, 0.66, 1.0)
PROBLEM: imgui.ImVec4 = imgui.ImVec4(1.0, 0.50, 0.45, 1.0)
NEXT_ROW: imgui.ImVec4 = imgui.ImVec4(0.20, 0.36, 0.22, 1.0)
SHOWN_ROW: imgui.ImVec4 = imgui.ImVec4(0.36, 0.30, 0.14, 1.0)
MARKED: imgui.ImVec4 = imgui.ImVec4(0.42, 0.16, 0.46, 1.0)

# How long what a link led to is lit up.
MARKED_SECONDS: float = 1.2

REGIONS: tuple[str, ...] = ("stack", "data", "program", "an address")

# A word and the blanks after it, or the blanks before the first word.
WORDS: re.Pattern[str] = re.compile(r"[^ ]+ *| +")

SETTING_LABELS: dict[str, str] = {
    "delayed_branches": "Delayed branches",
    "delayed_loads": "Delayed loads",
    "pseudo": "Accept pseudo-instructions",
    "bare": "Bare machine (as the hardware is)",
    "mapped_io": "Memory-mapped input and output",
    "handler": "Load the exception handler",
    "startup": "Show the startup code",
}


@dataclasses.dataclass
class Explanation:
    """One explanation window: the pages looked at, and which one is shown."""

    trail: list[str]
    at: int = 0

    def go(self, page: str) -> None:
        """Show page, forgetting any that Back had left behind."""
        self.trail = [*self.trail[: self.at + 1], page]
        self.at += 1


@dataclasses.dataclass
class MemoryView:
    """What the Memory window shows.

    Attributes:
        region: one of REGIONS.
        address: the one typed, in hex.
        margins: whether half a window is free over and under the words, so that
            the first and the last can be in the middle.
        scrolled: how far it is scrolled.
    """

    region: str = "stack"
    address: str = "10010000"
    margins: bool = False
    scrolled: float = 0.0


def register_written(number: int) -> str:
    """The name of a register, by its place in a state's, as assembly has it.

    Example:
        >>> register_written(8), register_written(32)
        ('$t0', 'pc')
    """
    return f"{'$' if number < 32 else ''}{REGISTERS[number]}"


def window_scale(window: Any) -> float:
    """How many of the window's units one of the program's is.

    Under Wayland it is 1: a unit there is already as large as the desktop's settings
    ask for. Under X11 a unit is a pixel, and the settings are only reported.

    Args:
        window: the GLFW window.

    Returns:
        float: the scale, from 1 to 4.
    """
    if glfw.get_platform() != glfw.PLATFORM_X11:
        return 1.0
    return min(max(glfw.get_window_content_scale(window)[0], 1.0), 4.0)


def scaled(length: float) -> float:
    """A length, made larger if the desktop's settings ask for it."""
    return length * imgui.get_style().font_scale_dpi


class App:
    """The windows, and what is chosen in them."""

    def __init__(self, session: Session) -> None:
        """Show session, which may have a program loaded or not."""
        self.session: Session = session
        self.pages: dict[str, Page] = pages.load_pages()
        self.demos: list[Demo] = pages.load_demos()
        self.state: Json = session.state()
        self.files: list[Json] = session.program()["files"]
        self.running: bool = False
        self.want_quit: bool = False
        self.notice: str = ""
        # The first is reused by every plain click.
        self.explanations: list[Explanation] = []
        self.focus: Explanation | None = None
        self.open_path: str = ""
        self.open_arguments: str = ""
        self.typed: str = ""
        self.register_format: str = "decimal"
        self.memory_format: str = "decimal"
        self.memory_view: MemoryView = MemoryView()
        # What it was before each link to it, for its Back button.
        self.views_behind: list[MemoryView] = []
        self.scroll_memory_back: bool = False
        # Where a link led: the window it brings to the front, and what lights up
        # there for a moment.
        self.window_to_raise: str = ""
        self.raises_program: bool = False  # and Program before it
        self.marked_until: float = 0.0
        self.marked_register: int = -1
        self.scroll_to_register: bool = False
        self.marked_address: int = 0
        self.scroll_to_address: bool = False
        self.marked_line: tuple[int, int] = (0, 0)
        # The pieces of the texts drawn lately, which are drawn many times.
        self.pieces: dict[tuple[str, str], list[Json]] = {}
        self.scroll_to: tuple[int, int] = (0, 0)
        self.scroll_stack: bool = True
        self.practice: bool = False
        self.revealed: int = 0
        self.show_addresses: bool = False
        self.show_assembler: bool = False
        self.show_open: bool = False

    # --- what the controls do -----------------------------------------------

    def load(self, files: list[str], arguments: list[str]) -> None:
        """Load a program; the files it names are found beside its last source."""
        os.chdir(pathlib.Path(files[-1]).resolve().parent)
        self.loaded(self.session.open(files, arguments))

    def loaded(self, state: Json) -> None:
        """Take the state after a load or a restart, and the program's text."""
        self.files = self.session.program()["files"]
        self.running = False
        self.revealed = 0
        self.views_behind = []
        self.take(state)

    def load_demo(self, demo: Demo) -> None:
        """Load a demo with the arguments its header gives."""
        self.load([str(pages.EXAMPLES / name) for name in demo.files], demo.arguments)

    def take(self, state: Json) -> None:
        """Show state, scrolling the program to its place."""
        self.state = state
        step: Json | None = state["step"]
        reviewing: bool = step is not None and state["viewing"] < state["steps"]
        place: Json = step if step is not None and reviewing else state["next"]
        self.scroll_to = (place["file"], place["line"])
        self.scroll_stack = True
        self.pieces = {}
        match state["stopped_at"]:
            case "breakpoint":
                self.notice = "Stopped at a breakpoint."
            case "limit":
                self.notice = "Still going; ask again to go on."
            case _:
                self.notice = ""

    def explain(self, page: str) -> None:
        """Show page in the explanation window, or with Ctrl held in another."""
        if page not in self.pages:
            return
        elif not self.explanations or imgui.get_io().key_ctrl:
            self.explanations.append(Explanation([page]))
            self.focus = self.explanations[-1]
        else:
            self.explanations[0].go(page)
            self.focus = self.explanations[0]

    def run_a_while(self) -> None:
        """Run the program for this frame's share of the time."""
        end: float = time.monotonic() + RUN_SECONDS
        while self.running and time.monotonic() < end:
            state: Json = self.session.run(RUN_STEPS)
            self.running = state["status"] == "ready" and state["stopped_at"] == ""
            self.take(state)

    # --- links to the other windows -----------------------------------------

    def mark(
        self,
        register: int = -1,
        address: int = 0,
        line: tuple[int, int] = (0, 0),
    ) -> None:
        """Light up one thing for a moment, and nothing else."""
        self.marked_register = register
        self.marked_address = address
        self.marked_line = line
        self.marked_until = time.monotonic() + MARKED_SECONDS

    def is_marked(self) -> bool:
        """Whether what the last link led to is still lit up."""
        return time.monotonic() < self.marked_until

    def show_register(self, number: int) -> None:
        """Bring the Registers window to the front, with one of them in sight."""
        self.mark(register=number)
        self.scroll_to_register = True
        self.window_to_raise = "Registers"

    def show_address(self, address: int) -> None:
        """Bring the Memory window to the front, with address in the middle."""
        found: Json = self.session.locate(f"{address:x}")
        self.views_behind.append(self.memory_view)
        self.memory_view = dataclasses.replace(
            self.memory_view,
            region=found["region"],
        )
        if found["region"] == "an address":
            self.memory_view.address = f"{found['address']:08x}"
        self.center_address(found["address"])
        self.window_to_raise = "Memory"
        if any(file["file"] == found["file"] for file in self.files):
            self.marked_line = self.scroll_to = (found["file"], found["line"])
            self.raises_program = True

    def center_address(self, address: int) -> None:
        """Mark address in the Memory window and put it in the middle."""
        self.mark(address=address & ~3)
        self.scroll_to_address = True
        self.scroll_stack = False
        self.memory_view.margins = True

    def show_memory_behind(self) -> None:
        """Show what the Memory window did before the last link to it."""
        self.memory_view = self.views_behind.pop()
        self.scroll_memory_back = True
        self.scroll_to_address = False
        self.scroll_stack = False

    def show_line(self, place: tuple[int, int]) -> None:
        """Bring the Program window to the front, with a line in the middle."""
        self.mark(line=place)
        self.scroll_to = place
        self.window_to_raise = "Program"

    def register_link(self, text: str, number: int) -> None:
        """Text that leads to a register; pointing at it shows the value."""
        if self.text_link(LINK, text):
            self.show_register(number)
        if imgui.is_item_hovered():
            value: int = self.shown_registers()[number]
            imgui.set_tooltip(
                f"{register_written(number)} = {pages.written(value, 'decimal')} "
                f"({pages.written(value, 'hex')})",
            )

    def address_link(self, color: imgui.ImVec4, text: str, address: int) -> None:
        """Text that leads to an address; pointing at it shows what is there."""
        if self.text_link(color, text):
            self.show_address(address)
        if imgui.is_item_hovered():
            found: Json = self.session.locate(f"{address:x}")
            name: str = f"{found['name']}: " if found["name"] else ""
            value: int = found["value"]
            imgui.set_tooltip(
                f"{name}{found['text'].strip()}"
                if found["text"]
                else f"{found['address']:08x}  {name}"
                f"{pages.written(value, 'decimal')} ({pages.written(value, 'hex')})",
            )

    @staticmethod
    def text_link(color: imgui.ImVec4, text: str) -> bool:
        """A link in a color; true when it is clicked."""
        imgui.push_style_color(imgui.Col_.text_link, color)
        clicked: bool = imgui.text_link(text)
        imgui.pop_style_color()
        return clicked

    def value(self, value: int, form: str, color: imgui.ImVec4 | None = None) -> None:
        """A value, a link if it is an address in the program's memory."""
        text: str = pages.written(value, form)
        if self.session.is_address(value):
            self.address_link(color or LINK, text, value)
        elif color is None:
            imgui.text_unformatted(text)
        else:
            imgui.text_colored(color, text)

    def linked_line(
        self,
        identifier: str,
        text: str,
        kind: str,
        color: imgui.ImVec4,
        *,
        wraps: bool = False,
    ) -> None:
        """One line, its registers and addresses linked.

        Args:
            identifier: tells its links apart from the caller's others.
            text: the line.
            kind: what it is, as :meth:`Session.links` has it.
            color: the color of what is no link.
            wraps: whether it goes on under itself at the window's edge.
        """
        imgui.push_id(identifier)
        right: float = (
            imgui.get_cursor_screen_pos().x + imgui.get_content_region_avail().x
        )
        if (kind, text) not in self.pieces:
            self.pieces[kind, text] = self.session.links(kind, text)["pieces"]
        number: int = 0
        if text == "":
            imgui.text_unformatted("")
        for piece in self.pieces[kind, text]:
            is_link: bool = piece["register"] >= 0 or piece["address"] != 0
            # A part stays together: a link, or a word and the blanks after it.
            parts: list[str] = (
                WORDS.findall(piece["text"])
                if wraps and not is_link
                else [piece["text"]]
            )
            for part in parts:
                end: float = imgui.get_item_rect_max().x
                width: float = imgui.calc_text_size(part.rstrip(" ")).x
                if number > 0 and (not wraps or end + width <= right):
                    imgui.same_line(0.0, 0.0)
                imgui.push_id(number)
                if piece["register"] >= 0:
                    self.register_link(part, piece["register"])
                elif piece["address"] != 0:
                    self.address_link(LINK, part, piece["address"])
                else:
                    imgui.text_colored(color, part)
                imgui.pop_id()
                number += 1
        imgui.pop_id()

    def linked_text(
        self,
        identifier: str,
        text: str,
        kind: str,
        color: imgui.ImVec4,
        *,
        wraps: bool = False,
    ) -> None:
        """The same for every line of a text.

        One out of sight is not looked at: the listing has thousands.
        """
        size: imgui.ImVec2 = imgui.ImVec2(1.0, imgui.get_text_line_height())
        imgui.push_id(identifier)
        for number, line in enumerate(text.removesuffix("\n").split("\n")):
            imgui.push_id(number)
            if wraps or imgui.is_rect_visible(size):
                self.linked_line("line", line, kind, color, wraps=wraps)
            else:
                imgui.text_unformatted(line)
            imgui.pop_id()
        imgui.pop_id()

    # --- drawing text -------------------------------------------------------

    def link(self, text: str, page: str, identifier: str) -> None:
        """Text that explains itself when it is clicked."""
        imgui.push_id(identifier)
        imgui.push_style_color(imgui.Col_.text_link, LINK)
        if imgui.text_link(text):
            self.explain(page)
        imgui.pop_style_color()
        if imgui.is_item_hovered() and page in self.pages:
            imgui.set_tooltip(self.pages[page].title)
        imgui.pop_id()

    def paragraph(self, text: str, identifier: str) -> None:
        """A paragraph of a page, wrapped, with its links."""
        if text.startswith("```"):
            imgui.text_unformatted(text.strip("`\n"))
            return
        right: float = (
            imgui.get_cursor_screen_pos().x + imgui.get_content_region_avail().x
        )
        space: float = imgui.calc_text_size(" ").x
        first: bool = True
        gap: bool = False
        for index, piece in enumerate(pages.pieces(text)):
            # A link keeps its words together; the rest wraps between words.
            words: list[str] = [piece.text] if piece.page else piece.text.split(" ")
            for position, word in enumerate(words):
                gap = gap or position > 0
                if word == "":
                    continue
                before: float = space if gap else 0.0
                end: float = imgui.get_item_rect_max().x + before
                if not first and end + imgui.calc_text_size(word).x <= right:
                    imgui.same_line(0.0, before)
                self.word(
                    dataclasses.replace(piece, text=word), f"{identifier}/{index}"
                )
                first = False
                gap = False

    def word(self, piece: Piece, identifier: str) -> None:
        """One piece of a paragraph."""
        if piece.page:
            self.link(piece.text, piece.page, identifier)
        elif piece.strong:
            imgui.text_colored(STRONG, piece.text)
        else:
            imgui.text_unformatted(piece.text)

    # --- the windows --------------------------------------------------------

    def frame(self) -> None:
        """Run the program if it is running, and draw everything."""
        self.run_a_while()
        self.keys()
        self.menu()
        # The menu bar is one frame high; the viewport allows for it only later.
        top: float = imgui.get_frame_height()
        area: imgui.ImVec2 = imgui.ImVec2(
            imgui.get_main_viewport().size.x,
            imgui.get_main_viewport().size.y - top,
        )
        left: float = area.x * 0.46
        middle: float = area.x * 0.27
        self.window("Program", (0, top), (left, area.y * 0.72), self.program)
        self.window(
            "Output",
            (0, top + area.y * 0.72),
            (left, area.y * 0.28),
            self.output,
        )
        self.window(
            "This step",
            (left, top),
            (area.x - left, area.y * 0.40),
            self.step,
        )
        lower: float = top + area.y * 0.40
        self.window("Registers", (left, lower), (middle, area.y * 0.60), self.registers)
        self.window(
            "Memory",
            (left + middle, lower),
            (area.x - left - middle, area.y * 0.60),
            self.memory,
        )
        if self.show_assembler:
            self.show_assembler = self.window(
                "What the assembler did",
                (area.x * 0.15, top + scaled(60)),
                (area.x * 0.6, area.y * 0.7),
                self.assembler,
                closable=True,
            )
        if self.show_open:
            self.show_open = self.window(
                "Open a program",
                (area.x * 0.25, top + scaled(120)),
                (area.x * 0.5, scaled(190)),
                self.open_window,
                closable=True,
            )
        for number, explanation in enumerate(list(self.explanations)):
            self.explanation(number, explanation, area)

    def window(
        self,
        title: str,
        position: tuple[float, float],
        size: tuple[float, float],
        draw: Callable[[], None],
        *,
        closable: bool = False,
    ) -> bool:
        """Draw one window.

        Args:
            title: its name.
            position: where it is until it is moved.
            size: its size until it is changed.
            draw: draws what is in it.
            closable: whether it has a close button.

        Returns:
            bool: false once its close button is pressed.
        """
        imgui.set_next_window_pos(imgui.ImVec2(*position), imgui.Cond_.first_use_ever)
        imgui.set_next_window_size(imgui.ImVec2(*size), imgui.Cond_.first_use_ever)
        if self.window_to_raise == title:
            imgui.set_next_window_focus()
            imgui.set_next_window_collapsed(False)
            self.window_to_raise = ""
        shown: bool
        still_open: bool | None
        shown, still_open = imgui.begin(title, True if closable else None)
        if shown:
            draw()
        imgui.end()
        return still_open is not False

    def keys(self) -> None:
        """The keyboard shortcuts, except while something is being typed."""
        if imgui.get_io().want_text_input:
            return
        shortcuts: list[tuple[imgui.Key, Callable[[], None]]] = [
            (imgui.Key.f10, self.do_step),
            (imgui.Key.f11, self.do_statement),
            (imgui.Key.f5, self.do_run),
            (imgui.Key.f9, self.do_back),
            (imgui.Key.f2, self.do_restart),
        ]
        for key, action in shortcuts:
            if imgui.is_key_pressed(key):
                action()

    def do_step(self) -> None:
        """Run one instruction, or show the next step when looking back."""
        if self.state["viewing"] < self.state["steps"]:
            self.take(self.session.forward())
        else:
            self.take(self.session.step())

    def do_statement(self) -> None:
        """Run to the next statement of the C program."""
        self.take(self.session.statement())

    def do_run(self) -> None:
        """Start running, or stop."""
        self.running = not self.running and self.state["status"] == "ready"

    def do_back(self) -> None:
        """Show the step before."""
        self.take(self.session.back())

    def do_restart(self) -> None:
        """Load the same program again."""
        if self.state["status"] != "empty":
            self.loaded(self.session.restart())

    def menu(self) -> None:
        """The menu bar."""
        if not imgui.begin_main_menu_bar():
            return
        if imgui.begin_menu("File"):
            if imgui.begin_menu("Demos"):
                self.demo_menu()
                imgui.end_menu()
            if imgui.menu_item_simple("Open..."):
                self.show_open = True
            if imgui.menu_item_simple("Quit"):
                self.want_quit = True
            imgui.end_menu()
        if imgui.begin_menu("Settings"):
            settings: Json = self.session.settings()
            imgui.text_colored(QUIET, "A change restarts the program.")
            for name, label in SETTING_LABELS.items():
                if imgui.menu_item_simple(label, selected=bool(settings[name])):
                    self.session.set(name, "0" if settings[name] else "1")
                    self.do_restart()
            imgui.end_menu()
        if imgui.begin_menu("View"):
            _, self.practice = imgui.menu_item(
                "Practice: hide what each step did",
                "",
                self.practice,
            )
            _, self.show_addresses = imgui.menu_item(
                "Addresses in the program",
                "",
                self.show_addresses,
            )
            _, self.show_assembler = imgui.menu_item(
                "What the assembler did",
                "",
                self.show_assembler,
            )
            imgui.end_menu()
        if imgui.begin_menu("Help"):
            if imgui.menu_item_simple("All explanations"):
                self.explain("table:start")
            for page in ("term:stack", "term:segments", "table:instructions"):
                if imgui.menu_item_simple(self.pages[page].title):
                    self.explain(page)
            imgui.end_menu()
        imgui.end_main_menu_bar()

    def demo_menu(self) -> None:
        """A menu for each topic of the examples."""
        for topic in dict.fromkeys(demo.topic for demo in self.demos):
            if imgui.begin_menu(topic):
                for index, demo in enumerate(self.demos):
                    if demo.topic != topic:
                        continue
                    label: str = " ".join([demo.name, *demo.arguments])
                    if imgui.menu_item_simple(f"{label}##{index}"):
                        self.load_demo(demo)
                imgui.end_menu()

    def open_window(self) -> None:
        """Name a program and its arguments."""
        _, self.open_path = imgui.input_text("Program", self.open_path)
        _, self.open_arguments = imgui.input_text("Arguments", self.open_arguments)
        names: list[str] = self.open_path.split()
        absent: list[str] = [name for name in names if not pathlib.Path(name).is_file()]
        imgui.text_colored(QUIET, "Several files are loaded in the order given.")
        if absent:
            imgui.text_colored(PROBLEM, f"No such file: {absent[0]}")
        elif names and imgui.button("Load"):
            self.show_open = False
            self.load(
                [str(pathlib.Path(name).resolve()) for name in names],
                self.open_arguments.split(),
            )
        else:
            pass  # nothing named yet

    def controls(self) -> None:
        """The buttons over the program."""
        ready: bool = self.state["status"] == "ready"
        viewing: int = self.state["viewing"]
        steps: int = self.state["steps"]
        buttons: list[tuple[str, str, bool, Callable[[], None]]] = [
            ("Step", "F10", ready or viewing < steps, self.do_step),
            ("Statement", "F11: to the next line of C", ready, self.do_statement),
            ("Stop" if self.running else "Run", "F5", ready, self.do_run),
            ("Back", "F9: look at the step before", viewing > 1, self.do_back),
            (
                "Latest",
                "Stop looking back",
                viewing < steps,
                lambda: self.take(self.session.latest()),
            ),
            ("Restart", "F2", self.state["status"] != "empty", self.do_restart),
        ]
        for label, tip, enabled, action in buttons:
            imgui.begin_disabled(not enabled)
            if imgui.button(label):
                action()
            imgui.end_disabled()
            imgui.set_item_tooltip(tip)
            imgui.same_line()
        imgui.text_colored(QUIET, self.where())

    def where(self) -> str:
        """One line on what the program is doing."""
        if self.state["viewing"] < self.state["steps"]:
            return (
                f"Looking back: step {self.state['viewing']} of {self.state['steps']}"
            )
        elif self.notice:
            return self.notice
        match self.state["status"]:
            case "empty":
                return "Choose a demo in the File menu."
            case "needs_input":
                return "The program is waiting for you to type."
            case "exited":
                return f"Finished, with exit status {self.state['exit_status']}."
            case "error":
                return "The program could not go on; see Output."
            case _:
                return ""

    def program(self) -> None:
        """The source, with the next line and the shown step's line marked."""
        self.controls()
        imgui.separator()
        if not imgui.begin_child("source"):
            imgui.end_child()
            return
        columns: int = 3 if self.show_addresses else 2
        flags: int = (
            imgui.TableFlags_.sizing_fixed_fit | imgui.TableFlags_.no_pad_inner_x
        )
        for file in self.files:
            if len(self.files) > 1:
                imgui.separator_text(pathlib.Path(file["name"]).name)
            if not imgui.begin_table(f"lines{file['file']}", columns, flags):
                continue
            for line in file["lines"]:
                self.source_line(file["file"], line)
            imgui.end_table()
        imgui.end_child()

    def source_line(self, file: int, line: Json) -> None:
        """One line of the source; a click on its number sets a breakpoint."""
        number: int = line["line"]
        place: tuple[int, int] = (file, number)
        step: Json | None = self.state["step"]
        following: Json = self.state["next"]
        imgui.table_next_row()
        if (following["file"], following["line"]) == place:
            imgui.table_set_bg_color(
                imgui.TableBgTarget_.row_bg0,
                imgui.get_color_u32(NEXT_ROW),
            )
        elif step is not None and (step["file"], step["line"]) == place:
            imgui.table_set_bg_color(
                imgui.TableBgTarget_.row_bg0,
                imgui.get_color_u32(SHOWN_ROW),
            )
        else:
            pass  # an ordinary line
        if self.marked_line == place and self.is_marked():
            imgui.table_set_bg_color(
                imgui.TableBgTarget_.row_bg0,
                imgui.get_color_u32(MARKED),
            )
        if self.scroll_to == place:
            imgui.set_scroll_here_y(0.5)
            self.scroll_to = (0, 0)
        imgui.table_next_column()
        imgui.push_id(file * 1_000_000 + number)
        stops: bool = list(place) in self.state["breakpoints"]
        if line["address"]:
            imgui.push_style_color(imgui.Col_.text, PROBLEM if stops else QUIET)
            if imgui.selectable(f"{'*' if stops else ' '}{number:4d} ", False)[0]:
                self.state["breakpoints"] = self.session.toggle_breakpoint(
                    file,
                    number,
                )["breakpoints"]
            imgui.pop_style_color()
            imgui.set_item_tooltip("Click: breakpoint.  Right-click: run to here.")
            if imgui.is_item_clicked(imgui.MouseButton_.right):
                self.take(self.session.run_to(file, number))
        else:
            imgui.text_colored(QUIET, f" {number:4d} ")
        if self.show_addresses:
            imgui.table_next_column()
            if line["address"]:
                self.address_link(QUIET, f"{line['address']:08x}", line["address"])
        imgui.table_next_column()
        text: str = line["text"].expandtabs(8)
        if text.lstrip().startswith("#"):
            imgui.text_colored(QUIET, text)
        else:
            imgui.text_unformatted(text)
        imgui.pop_id()

    def step(self) -> None:
        """What the shown step did: the C, the change, and one sentence."""
        step: Json | None = self.state["step"]
        if step is None:
            imgui.text_wrapped("Press Step to run the first instruction.")
            return
        if self.practice and self.revealed != step["number"]:
            imgui.text_unformatted(step["text"])
            imgui.text_wrapped("What did it change? Look at the registers and memory.")
            if imgui.button("Show me"):
                self.revealed = step["number"]
            return
        if step["statement"]:
            imgui.text_colored(QUIET, "C statement")
            imgui.same_line()
            imgui.text_wrapped(step["statement"])
        self.instruction_line(step)
        if step["c"]:
            self.linked_line("c", step["c"], "step", STRONG, wraps=True)
        if step["changed"]:
            imgui.text_colored(CHANGED, "=> ")
            imgui.same_line(0.0, 0.0)
            self.linked_text("changed", step["changed"], "step", CHANGED)
        call: str = f"syscall:{step['syscall']}"
        page: Page | None = self.pages.get(
            call,
            self.pages.get(f"instr:{step['mnemonic']}"),
        )
        if page is not None:
            self.paragraph(page.summary, "summary")
        if call in self.pages:
            self.link(f"system call {step['syscall']}", call, "syscall")
        if step["exception"] >= 0:
            imgui.text_colored(PROBLEM, "It raised an exception; see Output.")
        if step["delay_slot"]:
            self.link("It ran in a delay slot.", "term:delay-slot", "slot")
        if imgui.collapsing_header("In detail"):
            imgui.push_id("detail")
            self.detail(step)
            imgui.pop_id()

    def instruction_line(self, step: Json) -> None:
        """The instruction as written, its name and operands linked."""
        # The operation as the source has it, which may be a pseudo-instruction.
        name: str = step["mnemonic"]
        self.link(name, f"instr:{name}", "mnemonic")
        for index, operand in enumerate(step["operands"]):
            imgui.push_id(index)
            for text in (operand["text"], f"({operand['name']})"):
                if text == "()":
                    continue
                imgui.same_line()
                if operand["page"].startswith("reg:"):
                    self.register_link(text, operand["register"])
                elif operand["address"] != 0:
                    self.address_link(LINK, text, operand["address"])
                elif text == operand["text"]:
                    self.link(text, operand["page"], "operand")
                else:
                    imgui.text_colored(QUIET, text)
            imgui.pop_id()
        if step["parts"] > 1:
            imgui.same_line()
            imgui.text_colored(QUIET, f"  part {step['part']} of {step['parts']}:")
            imgui.same_line()
            self.linked_line("real", step["real"], "program", PLAIN)
            imgui.same_line()
            self.link("why?", "term:pseudo-instruction", "pseudo")
        if any(file["file"] == step["file"] for file in self.files):
            imgui.same_line()
            if self.text_link(QUIET, f"line {step['line']}"):
                self.show_line((step["file"], step["line"]))
            imgui.set_item_tooltip("Show it in the program")

    def detail(self, step: Json) -> None:
        """The machine's side of the step."""
        self.address_link(LINK, f"{step['address']:08x}", step["address"])
        imgui.same_line()
        self.linked_line("real", step["real"], "program", PLAIN)
        for index, read in enumerate(step["reads"]):
            imgui.push_id(f"read{index}")
            self.detail_register("read   ", read["register"], " = ")
            self.value(read["value"], self.register_format)
            imgui.pop_id()
        for index, write in enumerate(step["writes"]):
            imgui.push_id(f"write{index}")
            self.detail_register("wrote  ", write["register"], ": ")
            imgui.push_id("before")
            self.value(write["before"], self.register_format)
            imgui.pop_id()
            imgui.same_line(0.0, 0.0)
            imgui.text_unformatted(" -> ")
            imgui.same_line(0.0, 0.0)
            self.value(write["after"], self.register_format)
            imgui.pop_id()
        access: Json | None = step["memory"]
        if access is not None:
            what: str = "wrote" if access["wrote"] else "read "
            imgui.text_unformatted(f"{what}  {access['width']} bytes at ")
            imgui.same_line(0.0, 0.0)
            imgui.push_id("memory")
            self.address_link(
                LINK,
                f"{access['address']:08x}"
                + (f" ({access['name']})" if access["name"] else ""),
                access["address"],
            )
            imgui.pop_id()
        self.bits(step["bits"])
        imgui.push_text_wrap_pos(0.0)
        imgui.text_unformatted(step["detail"].strip())
        imgui.pop_text_wrap_pos()

    def detail_register(self, before: str, number: int, after: str) -> None:
        """A register's name with text around it; its value goes beside that."""
        imgui.text_unformatted(before)
        imgui.same_line(0.0, 0.0)
        self.register_link(register_written(number), number)
        imgui.same_line(0.0, 0.0)
        imgui.text_unformatted(after)
        imgui.same_line(0.0, 0.0)

    def bits(self, bits: Json) -> None:
        """The instruction's 32 bits, a column for each field."""
        fields: list[Json] = bits["fields"]
        if not fields:
            imgui.text_unformatted(f"bits  {bits['encoding']:032b}")
            return
        flags: int = imgui.TableFlags_.borders | imgui.TableFlags_.sizing_fixed_fit
        if imgui.begin_table("bits", len(fields), flags):
            for field in fields:
                imgui.table_next_column()
                self.link(field["name"], f"field:{field['name']}", field["name"])
            for field in fields:
                imgui.table_next_column()
                width: int = field["high"] - field["low"] + 1
                imgui.text_unformatted(f"{field['value']:0{width}b}")
            for field in fields:
                imgui.table_next_column()
                imgui.text_unformatted(str(field["value"]))
            imgui.end_table()
        self.link(f"{bits['format']}-type", f"format:{bits['format']}", "format")

    def output(self) -> None:
        """What the program printed, what the simulator said, and the input line."""
        waiting: bool = self.state["status"] == "needs_input"
        room: float = imgui.get_frame_height_with_spacing()
        if imgui.begin_child("printed", imgui.ImVec2(0, -room)):
            imgui.push_text_wrap_pos(0.0)
            imgui.text_unformatted(self.state["output"])
            imgui.pop_text_wrap_pos()
            if self.state["messages"]:
                self.linked_text(
                    "messages",
                    self.state["messages"].strip(),
                    "message",
                    PROBLEM,
                    wraps=True,
                )
            if imgui.get_scroll_y() >= imgui.get_scroll_max_y():
                imgui.set_scroll_here_y(1.0)
        imgui.end_child()
        entered: bool
        imgui.set_next_item_width(imgui.get_content_region_avail().x * 0.6)
        entered, self.typed = imgui.input_text_with_hint(
            "##input",
            "The program is waiting: type here, then Enter" if waiting else "Input",
            self.typed,
            imgui.InputTextFlags_.enter_returns_true,
        )
        if entered:
            self.take(self.session.input(self.typed + "\n"))
            self.typed = ""
            imgui.set_keyboard_focus_here(-1)
        imgui.same_line()
        if imgui.button("End of input"):
            self.take(self.session.end_input())
        imgui.set_item_tooltip("Ctrl-D in a terminal: there is nothing more to read.")

    @staticmethod
    def choice(label: str, chosen: str, choices: tuple[str, ...]) -> str:
        """A list to choose from; the one chosen."""
        imgui.set_next_item_width(scaled(130))
        if imgui.begin_combo(label, chosen):
            for one in choices:
                if imgui.selectable(one, one == chosen)[0]:
                    chosen = one
            imgui.end_combo()
        return chosen

    def shown_registers(self) -> list[int]:
        """The registers after the shown step."""
        step: Json | None = self.state["step"]
        looking_back: bool = self.state["viewing"] < self.state["steps"]
        return step["registers"] if step and looking_back else self.state["registers"]

    def registers(self) -> None:
        """Every register; the ones the shown step wrote stand out."""
        self.register_format = self.choice("##form", self.register_format, FORMATS)
        step: Json | None = self.state["step"]
        written: set[int] = (
            {write["register"] for write in step["writes"]} if step else set()
        )
        values: list[int] = self.shown_registers()
        # In binary a value needs the whole width.
        across: int = 1 if self.register_format == "binary" else 2
        if not imgui.begin_child("all") or not imgui.begin_table("registers", across):
            imgui.end_child()
            return
        rows: int = -(-len(REGISTERS) // across)
        for index in range(rows * across):
            imgui.table_next_column()
            number: int = index // across + index % across * rows
            if number >= len(REGISTERS):
                continue
            name: str = REGISTERS[number]
            if number == self.marked_register and self.is_marked():
                imgui.table_set_bg_color(
                    imgui.TableBgTarget_.cell_bg,
                    imgui.get_color_u32(MARKED),
                )
            self.link(
                register_written(number),
                REGISTER_PAGES.get(name, f"reg:{name}"),
                name,
            )
            if number == self.marked_register and self.scroll_to_register:
                imgui.set_scroll_here_y(0.5)
                self.scroll_to_register = False
            imgui.same_line(scaled(60))
            # An address is no use in decimal.
            form: str = (
                "hex"
                if self.register_format == "decimal"
                and name in ("gp", "sp", "fp", "ra", "pc")
                else self.register_format
            )
            imgui.push_id(number)
            self.value(values[number], form, CHANGED if number in written else None)
            imgui.pop_id()
        imgui.end_table()
        imgui.end_child()

    def memory(self) -> None:
        """One region of memory; the stack with its highest address on top."""
        imgui.begin_disabled(not self.views_behind)
        if imgui.button("Back"):
            self.show_memory_behind()
        imgui.end_disabled()
        imgui.set_item_tooltip("What was here before the last link")
        imgui.same_line()
        view: MemoryView = self.memory_view
        region: str = self.choice("##region", view.region, REGIONS)
        is_other: bool = region != view.region
        if is_other:
            view.region = region
            view.margins = False
            self.scroll_stack = True
        imgui.same_line()
        self.memory_format = self.choice("##form", self.memory_format, FORMATS)
        if region == "an address":
            imgui.set_next_item_width(scaled(130))
            is_typed: bool
            is_typed, view.address = imgui.input_text(
                "hex",
                view.address,
                imgui.InputTextFlags_.chars_hexadecimal,
            )
            region = view.address[-8:] or "0"
            if is_typed or is_other:
                self.center_address(int(region, 16))
        rows: list[Json] = self.session.memory(region)["rows"]
        if view.region == "stack":
            self.link("It grows downward", "term:stack", "stack")
            rows = rows[::-1]
        if self.state["viewing"] < self.state["steps"]:
            imgui.text_colored(QUIET, "Memory as it is now, not at the step shown.")
        if imgui.begin_child("words"):
            margin: imgui.ImVec2 = imgui.ImVec2(0.0, imgui.get_window_height() / 2)
            if self.scroll_memory_back:
                imgui.set_scroll_y(view.scrolled)
            else:
                view.scrolled = imgui.get_scroll_y()
            self.scroll_memory_back = False
            if view.margins:
                imgui.dummy(margin)
            self.words(rows)
            if view.margins:
                imgui.dummy(margin)
        imgui.end_child()

    def words(self, rows: list[Json]) -> None:
        """A table of the words of memory."""
        registers: list[int] = self.state["registers"]
        step: Json | None = self.state["step"]
        access: Json | None = step["memory"] if step else None
        touched: int = access["address"] & ~3 if access else -1
        flags: int = imgui.TableFlags_.sizing_fixed_fit | imgui.TableFlags_.row_bg
        if not rows:
            imgui.text_colored(QUIET, "Nothing there.")
        elif imgui.begin_table("words", 3, flags):
            for row in rows:
                imgui.push_id(str(row["address"]))
                imgui.table_next_column()
                imgui.text_colored(QUIET, f"{row['address']:08x}")
                if row["address"] == self.marked_address:
                    self.marked_word()
                imgui.table_next_column()
                if row["text"]:
                    if self.text_link(LINK, row["text"].strip()):
                        found: Json = self.session.locate(f"{row['address']:x}")
                        self.show_line((found["file"], found["line"]))
                    imgui.set_item_tooltip("Show its line in the program")
                else:
                    self.value(
                        row["value"],
                        self.memory_format,
                        CHANGED if row["address"] == touched else None,
                    )
                imgui.table_next_column()
                if self.scroll_stack and registers[STACK_POINTER] == row["address"]:
                    imgui.set_scroll_here_y(0.7)
                    self.scroll_stack = False
                imgui.text_unformatted(row["name"])
                for number in (STACK_POINTER, FRAME_POINTER):
                    if (
                        registers[number] == row["address"]
                        and self.memory_view.region == "stack"
                    ):
                        imgui.same_line()
                        self.register_link(f"<- ${REGISTERS[number]}", number)
                imgui.pop_id()
            imgui.end_table()
        else:
            pass  # scrolled out of sight

    def marked_word(self) -> None:
        """Light up the row being drawn, which a link led to, and center it."""
        if self.is_marked():
            imgui.table_set_bg_color(
                imgui.TableBgTarget_.row_bg0,
                imgui.get_color_u32(MARKED),
            )
        if self.scroll_to_address:
            imgui.set_scroll_here_y(0.5)
            self.scroll_to_address = False

    def assembler(self) -> None:
        """The syntax tree the assembler built, and what it put where."""
        made: Json = self.session.assembly()
        if imgui.begin_tab_bar("views"):
            for title, text in (
                ("Syntax tree", made["tree"]),
                ("Listing", made["listing"]),
            ):
                if imgui.begin_tab_item_simple(title):
                    if imgui.begin_child(title):
                        self.linked_text("text", text, "program", PLAIN)
                    imgui.end_child()
                    imgui.end_tab_item()
            imgui.end_tab_bar()

    def explanation(self, number: int, shown: Explanation, area: imgui.ImVec2) -> None:
        """One explanation window; closing it forgets its trail."""
        imgui.set_next_window_pos(
            imgui.ImVec2(
                area.x * 0.30 + scaled(30 * number),
                scaled(90 + 30 * number),
            ),
            imgui.Cond_.first_use_ever,
        )
        imgui.set_next_window_size(
            imgui.ImVec2(area.x * 0.42, area.y * 0.5),
            imgui.Cond_.first_use_ever,
        )
        if self.focus is shown:
            imgui.set_next_window_focus()
            self.focus = None
        name: str = shown.trail[shown.at]
        page: Page = self.pages[name]
        visible: bool
        still_open: bool | None
        # What follows ### is the window's identity, so it stays put as pages change.
        visible, still_open = imgui.begin(f"{page.title}###explain{id(shown)}", True)
        if visible:
            self.page(name, page, shown)
        imgui.end()
        if still_open is False:
            self.explanations.remove(shown)

    def page(self, name: str, page: Page, shown: Explanation) -> None:
        """What is in an explanation window."""
        imgui.begin_disabled(shown.at == 0)
        if imgui.button("Back"):
            shown.at -= 1
        imgui.end_disabled()
        imgui.same_line()
        self.link("All explanations", "table:start", "start")
        imgui.same_line()
        imgui.text_colored(QUIET, "Ctrl-click opens a link in a new window")
        imgui.separator()
        if not imgui.begin_child(f"text{name}"):
            imgui.end_child()
            return
        self.paragraph(page.summary, "summary")
        for index, text in enumerate(page.text):
            imgui.spacing()
            self.paragraph(text, str(index))
        if page.table and imgui.begin_table("table", len(page.table[0])):
            for cell in page.table[0]:
                imgui.table_setup_column(cell)
            imgui.table_headers_row()
            for index, row in enumerate(page.table[1:]):
                for column, cell in enumerate(row):
                    imgui.table_next_column()
                    self.paragraph(cell, f"{index},{column}")
            imgui.end_table()
        if page.see:
            imgui.spacing()
            links: str = ", ".join(
                f"[[{other}|{self.pages[other].title.split(':')[0]}]]"
                for other in page.see
            )
            self.paragraph(f"See also: {links}", "see")
        imgui.end_child()


def split_arguments(words: list[str]) -> tuple[list[str], list[str]]:
    """The command line as the program's files and its own arguments.

    Example:
        >>> split_arguments(["a.asm", "b.asm", "--", "12", "-x"])
        (['a.asm', 'b.asm'], ['12', '-x'])
    """
    if "--" not in words:
        return words, []
    middle: int = words.index("--")
    return words[:middle], words[middle + 1 :]


def main() -> int:
    """Open the window and serve it until it is closed.

    Returns:
        int: the exit status.
    """
    parser: argparse.ArgumentParser = argparse.ArgumentParser(
        prog="spimulator-python-gui",
        description="Step a MIPS program in a window.",
        usage="%(prog)s [PROGRAM.asm ... [-- ARGUMENT ...]]",
    )
    parser.add_argument("programs", nargs="*")
    names: list[str]
    arguments: list[str]
    names, arguments = split_arguments(sys.argv[1:])
    programs: list[str] = parser.parse_args(names).programs
    for name in programs:
        if not pathlib.Path(name).is_file():
            parser.error(f"no such file: {name}")
    if not glfw.init():
        sys.exit("spimulator-python-gui: could not open a display")
    glfw.window_hint(glfw.CONTEXT_VERSION_MAJOR, 3)
    glfw.window_hint(glfw.CONTEXT_VERSION_MINOR, 3)
    glfw.window_hint(glfw.OPENGL_PROFILE, glfw.OPENGL_CORE_PROFILE)
    glfw.window_hint(glfw.OPENGL_FORWARD_COMPAT, glfw.TRUE)
    window: Any = glfw.create_window(  # a ctypes pointer, null on failure
        *SIZE,
        "spimulator (Python)",
        None,
        None,
    )
    if not window:
        glfw.terminate()
        sys.exit("spimulator-python-gui: could not open an OpenGL 3.3 window")
    scale: float = window_scale(window)
    if scale > 1.0:
        glfw.set_window_size(window, *(round(length * scale) for length in SIZE))
    glfw.make_context_current(window)
    glfw.swap_interval(1)
    GL.glBindVertexArray(GL.glGenVertexArrays(1))
    imgui.create_context()
    imgui.get_style().scale_all_sizes(scale)
    imgui.get_style().font_scale_dpi = scale
    imgui.get_io().set_ini_filename(
        ""
    )  # keep the window layout out of the user's files
    for font in FONTS:
        if pathlib.Path(font).is_file():
            imgui.get_io().fonts.add_font_from_file_ttf(font, FONT_SIZE)
            break
    renderer: GlfwRenderer = GlfwRenderer(window)
    session: Session = Session()
    app: App = App(session)
    if programs:
        app.load([str(pathlib.Path(name).resolve()) for name in programs], arguments)
    else:
        app.load_demo(next(demo for demo in app.demos if demo.name == FIRST_DEMO))
    while not glfw.window_should_close(window) and not app.want_quit:
        glfw.poll_events()
        renderer.process_inputs()
        imgui.new_frame()
        app.frame()
        imgui.render()
        GL.glClearColor(0.08, 0.08, 0.09, 1.0)
        GL.glClear(GL.GL_COLOR_BUFFER_BIT)
        renderer.render(imgui.get_draw_data())
        glfw.swap_buffers(window)
    session.close()
    renderer.shutdown()
    glfw.terminate()
    return 0


if __name__ == "__main__":
    sys.exit(main())
