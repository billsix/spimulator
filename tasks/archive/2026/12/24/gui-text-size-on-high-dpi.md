# The C window's text was too small on a high-resolution laptop

**Status:** done 2026-12-24 (go-ahead: William Emerison Six <billsix@gmail.com>,
2026-12-24)

**Created:** 2026-12-24 (William Emerison Six <billsix@gmail.com>)

## The report (William Emerison Six <billsix@gmail.com>, 2026-12-24)

"I just tried spimulator gui-c, it looks like the code doesn't take hidpi into account,
or at least, the text looks really small on my laptop."

## The cause

Fedora's SDL2 is `sdl2-compat`, a layer over SDL3. By default it makes one unit of a
Wayland window one pixel, and `SDL_WINDOW_ALLOW_HIGHDPI` then does nothing. On the
maintainer's display (2560x1600, set to 167%) the 17-unit font was 17 pixels, 60% of the
intended size. ImGui's own helper returns 1 under Wayland, so it would not have helped.
Under X11, neither Dear ImGui window looked at the desktop's setting.

## What was done

- `gui_run` sets `SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY` to `0`, so the compositor scales.
- Under X11, both windows scale the font, the style, the window and every fixed length
  by the desktop's DPI over 96. Python's was already right under Wayland.
- `make gui-check` opens both on virtual X11 and Wayland desktops at 160 DPI and
  compares their sizes. It fails on the code from before: the C window was 864x540 units
  instead of 1440x900.
- How it works, for a new fixed length: `tasks/reference/explain-gui-design.md`.

Decided by the agent, as the maintainer asked: Python was corrected with C, because the
two are meant to look the same; there is no setting for the text size, because the
desktop has one.

## Not checked

The maintainer's own display: `make gui-c` should now show text two thirds larger. It
needs no new image; `make gui-check` does.
