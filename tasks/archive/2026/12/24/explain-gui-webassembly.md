# The C teaching mode's window in a browser, as WebAssembly

**Status:** done 2026-12-24 (go-ahead: William Emerison Six <billsix@gmail.com>,
2026-12-23)

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

`make gui-webassembly` compiles the C graphical teaching mode into a page, and
`make gui-serve` serves it to this machine. How it works:
`tasks/reference/explain-gui-design.md`, "In a browser".

The request: "Once the C++ explanation mode is done, make another version that can run
in WebAssembly, and make a make target for that, with a serve command."

## What was done

- A proof first: the engine and the session, compiled with Emscripten, ran a program
  under Node with no change to either. The CP0 timer's `setitimer`, `open_memstream` and
  `longjmp` all work there. `include/compat/stdbit.h`, written for musl, was needed too.
- `gui/web/`: an image with the pinned Emscripten SDK and a headless browser, the build,
  the page, and the checks (`make gui-web-check`). `tools/check-no-network.sh` fails if
  the page's source names another machine.
- Serving is for the maintainer's own machine (decided 2026-12-23); GitHub Pages is
  `tasks/explain-gui-github-pages.md`.

## Checks

- The WebAssembly session gave the same answers as the others in all 105 cases.
- The page loaded and stepped a demo in headless Chromium with no error and no request
  to another machine.
- Not checked here: a browser on a real display.
