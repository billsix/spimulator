# Teaching mode as a GUI: imgui in the Python port, Tauri in the Rust port

**Completed:** 2026-12-23, on branch `explain-gui`

**Created:** 2026-12-22 (William Emerison Six <billsix@gmail.com>)

The Python and Rust ports each have a graphical teaching mode, `make gui-python` and
`make gui-rust`. The C version stays as it was, meant to be read from top to bottom. A
window shows little at once: the instruction as C, what changed, and one sentence. What
explains more is behind links. How to run them is in `README.md`, "The graphical
teaching mode"; how they work is in `tasks/reference/explain-gui-design.md`.

## What was asked for, and what there is

| Request | Result |
| -- | -- |
| the text mode's content, not all at once | the step panel, with links |
| static pages, such as the opcode table | 426 generated pages, also readable in a browser (`port/gui/pages.html`) |
| memory addresses and values, in hex, binary or decimal | the memory and register windows, which also show characters |
| load a file and run it | File > Demos, File > Open, or `PROGRAM=` on the command line |
| every command-line feature | the machine options are in Settings; two are missing (below) |
| step through the assembler's phases | partly: the finished syntax tree and listing are shown |
| type in instructions | left out of the first version, as decided on 2026-12-22 |

The last three are `tasks/explain-gui-assembler-phases-and-typed-instructions.md`,
proposed.

This task also took over an earlier proposal,
`tasks/archive/2026/12/22/gui-and-cli-parity-investigation.md`.

## Decisions

By the maintainer (William Emerison Six <billsix@gmail.com>): Python first, then Rust;
typed instructions later (2026-12-22); and, for the design's open questions, go on with
what the agent had proposed and change it later if need be (2026-12-23). So:

1. The step panel holds the amount of text that was sketched.
2. A link reuses one explanation window, with Back; Ctrl-click opens another.
3. The pages and the text mode take their glossary from one place. **This was done
   differently from the proposal**, which was to move the glossary into a data file that
   all the engines are generated from. The pages read the Python port's copy instead,
   which the port suites already hold equal to the C engine's.

Made while building, with the reasons in the reference doc: a session layer that is the
same in both ports; an image of its own; only the Wayland socket mounted; a limit on how
far "run to here" goes.

## Checks

- `make ci-local`: both jobs passed on the finished branch. The image's test run
  includes `gui-sessions`, which steps every example program and ten special cases
  through both ports and finds no difference, and `generated_gui_pages`.
- `make gui-check` passed: both windows opened on a virtual display and stepped a demo.
  Screenshots of both were looked at, with explanations, menus, a demo with arguments,
  and a program that does not assemble.

**Not checked:** either window on a real desktop, under WSL or on a Mac, and how the
text reads to a student. The Makefile's handling of WSL's display link follows
github.com/billsix/towersofhanoi `tasks/egui-does-not-open-on-wsl.md`, and is untested
there.
