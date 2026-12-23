# The C teaching mode's window in a browser, as WebAssembly

**Status:** in progress (go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-23)

**Priority:** 7

**Difficulty:** 6

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

**Depends on:** `tasks/explain-gui-c-imgui.md`; do not start before it is done

**Next:** `tasks/explain-gui-web-file-system.md`

## BLUF

Compile the C teaching mode's window to WebAssembly, so that it runs in a browser with
nothing installed. Done means one `make` target builds the page, another serves it on
this machine, and the example programs load and step there as they do in the native
window.

## Context

- **The request (William Emerison Six <billsix@gmail.com>, 2026-12-23):** "Once the C++
  explanation mode is done, make another version that can run in WebAssembly, and make a
  make target for that, with a serve command." The "C++ explanation mode" is the C
  program over Dear ImGui of `tasks/explain-gui-c-imgui.md`.
- **Read first:** that task and its done-record, and the project that already does this,
  github.com/billsix/towersofhanoi `cpp/`:
  `tasks/reference/imgui-cpp-native-and-wasm.md` there, then `cpp/CMakeLists.txt`,
  `cpp/Dockerfile`, `cpp/entrypoint/02-install-emsdk.sh`, `cpp/shell.html` and the
  `webassembly`, `serve` and `check-no-network` targets of `cpp/Makefile`.
- **Take from hanoi:**
  - Fedora 45 has no Emscripten package, so its SDK is cloned and pinned
    (`EMSDK_VERSION`, 3.1.74 there; about 1 to 1.5 GB).
  - The image build does one throwaway WebAssembly build, so that later runs do not
    download or rebuild Emscripten's SDL2 port.
  - WebGL needs `-DIMGUI_IMPL_OPENGL_ES3`, an ES3 context, `#version 300 es`, and
    `-sMIN_WEBGL_VERSION=2 -sMAX_WEBGL_VERSION=2`. Without them nothing is drawn. Follow
    the `CMakeLists.txt` here: parts of the reference document still say that no such
    define is needed.
  - `check-no-network.sh`, which fails if the page's source names a remote resource.
- **Do not take from hanoi:**
  - `-sNO_FILESYSTEM=1` and `-DIMGUI_DISABLE_FILE_FUNCTIONS`: this program needs the
    file system, for the demos and for `tasks/explain-gui-web-file-system.md`.
  - `-sENVIRONMENT=web` for the test build, which has to run under Node.
  - `-p 8000:8000`, which offers the page to the whole network; use
    `-p 127.0.0.1:8000:8000`.
- **Things that work differently in a browser:**
  - The page must return to the browser after every frame, so the program cannot sit in
    a loop or wait for input. The session already stops with `needs_input` before a read
    that would block, and after 20,000 instructions.
  - There are no child processes and no terminal. `src/spim.c` uses `termios`, `select`
    and signals; the window does not link it.
  - The Python and Rust sessions catch the engine's output by pointing descriptors 1 and
    2 at temporary files, and feed its input from a pipe. Check early whether
    Emscripten's file system allows that. If not, the C session should give the engine
    its own output and input functions, on both platforms.
  - `run_error` uses `longjmp`, which Emscripten supports with a build setting.
  - `src/run.c` uses the interval timer (`sys/time.h`) for the CP0 timer.

## Plan

1. A small proof first: the engine alone, compiled with Emscripten, runs
   `helloworld.asm` under Node and prints the same output. It answers the questions
   above before any window work.
2. An image of its own for the browser build (`make gui-web-image`), so that the SDK
   stays out of the other two images.
3. `make gui-webassembly`: compile the engine, the session, the wrapper and the window
   into a page in a gitignored output directory, with the demos and
   `port/gui/pages.json` inside it.
4. `make gui-serve`: build the page if needed, then serve that directory with Python's
   `http.server`, reachable from this machine only. Print the address to open. A page
   opened from the disk does not work, because browsers refuse to load WebAssembly that
   way.
5. Run the session comparison against the WebAssembly build under Node, so its answers
   are checked without a browser.
6. Document both targets in `README.md`, and the differences in
   `tasks/reference/explain-gui-design.md`.

## Verification

- Under Node, the WebAssembly session gives the native one's answers for every example.
- The page loads in a headless browser with no error in its console, and stepping
  changes the picture.
- The maintainer opens it in a real browser.

## Answers (William Emerison Six <billsix@gmail.com>, 2026-12-23)

1. Serving the page on the maintainer's own machine is enough for this task. Publishing
   it on GitHub Pages is `tasks/explain-gui-github-pages.md`.
