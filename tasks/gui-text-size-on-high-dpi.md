# The C window's text is too small on a high-resolution laptop

**Status:** in progress (go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-24)

**Priority:** 2

**Difficulty:** 3

**Created:** 2026-12-24 (William Emerison Six <billsix@gmail.com>)

## BLUF

`make gui-c` ignores the desktop's scale setting, so on a display set to 167% its text is
drawn at 60% of the intended size. Done means the text has the size the desktop asks for,
under Wayland and X11, in the C and Python windows, and `make gui-check` tests it.

## Context

- **The report (William Emerison Six <billsix@gmail.com>, 2026-12-24):** "it looks like
  the code doesn't take hidpi into account, or at least, the text looks really small on my
  laptop."
- `gui/imgui-wrapper.cpp` opens the window with `SDL_WINDOW_ALLOW_HIGHDPI` and draws with
  ImGui's `DisplayFramebufferScale`. That is right if SDL gives a window more pixels than
  its size in units.
- **It does not.** Fedora's SDL2 is `sdl2-compat`, a layer over SDL3. Asked on the
  maintainer's display (2560x1600, 160 DPI, Wayland, a hidden window of 1280x800):

  | `SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY` | Window | Pixels |
  | --- | --- | --- |
  | not set | 1280x800 | 1280x800, with or without `ALLOW_HIGHDPI` |
  | `0` | 1280x800 | 2133x1333 with `ALLOW_HIGHDPI` |

  By default the layer counts a Wayland window in the display's own pixels, so the 17-unit
  font is 17 pixels, about 10 units.
- ImGui's helper `ImGui_ImplSDL2_GetContentScaleForDisplay` does not help: it returns 1
  under Wayland.

## Plan

1. Set the hint to `0` before `SDL_Init`. Sizes are then in units, the compositor
   decides the ratio, and a window moved to another monitor follows it.
2. X11 has no such ratio: a unit is a pixel, and SDL reports the desktop's scale as a DPI.
   Scale the font, the style, the window and the program's fixed lengths by
   DPI / 96 / (pixels per unit), which is 1 in the Wayland case.
3. The same for the Python window (GLFW's content scale), if it has the fault.
4. Test on virtual displays, Wayland at 1.67 and X11 at 192 DPI.

## Questions, answered by the agent

The maintainer: "answer your own questions" (William Emerison Six <billsix@gmail.com>,
2026-12-24).

1. A setting for the text size too? No: the desktop's setting is the one to follow. It
   can be added if the right size is still not a comfortable one.
2. Python as well as C? Yes, the two are meant to look the same. Rust's window is a web
   page, which the toolkit scales.
