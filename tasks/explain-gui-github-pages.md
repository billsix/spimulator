# Publish the browser version of the teaching mode on GitHub Pages

**Status:** parked — the maintainer deferred it: "I want github actions by default, not
github pages, until I say otherwise" (William Emerison Six <billsix@gmail.com>,
2026-12-24)

**Priority:** 8

**Difficulty:** 3

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

**Depends on:** `tasks/archive/2026/12/24/explain-gui-webassembly.md` and
`tasks/archive/2026/12/24/explain-gui-web-file-system.md`

## BLUF

Let students open the browser version of the teaching mode from the project's GitHub
Pages address, with nothing to install or build. Done means the page loads there and
steps a demo, and one command prepares a new version of it.

## Context

- **The request (William Emerison Six <billsix@gmail.com>, 2026-12-23):** asked whether
  serving the page on their own machine is enough for now, the maintainer said yes, "but
  make a follow up task to run it from github pages".
- **What exists by then:** `make gui-webassembly` builds the page into a directory, and
  `make gui-serve` serves it on this machine.
- **It is static files only**, single-threaded, so it needs no special HTTP headers.
  Every path in the page must be relative, because Pages serves a project under
  `/<repository>/`.
- **Publishing ships other people's work**: Dear ImGui (`deps/imgui/LICENSE.txt`), SDL2,
  Emscripten's C library and the DejaVu font (its licence is in the page's files, under
  `/fonts`). The published page needs their notices where a reader can find them.
- **Pushing is the maintainer's.** No container gets a push credential, so publishing is
  two steps: the container prepares the files, and the maintainer pushes.

## Plan

1. A `make gui-pages` target that builds the page and commits it to a local `gh-pages`
   branch, then prints the `git push` command.
2. The maintainer pushes, and turns Pages on for that branch in the repository's
   settings.
3. Open the published page, and link it from `README.md`.

## Open questions

1. A `gh-pages` branch the maintainer pushes, or a GitHub Actions workflow that builds
   and publishes on every push to `master`? Recommended: the branch; the workflow would
   have to build the Emscripten image on each run.
