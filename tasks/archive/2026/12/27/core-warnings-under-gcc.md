# The core compiles without warnings under gcc

**Completed:** 2026-12-27, on branch `ten-task-batch-2026-12-27`.

**Asked for by:** William Emerison Six <billsix@gmail.com> (created 2026-12-22, go-ahead
2026-12-27).

**Source:** the static musl build (`tasks/archive/2026/12/22/static-musl-binary.md`).

## What was wrong

The core builds `-Werror` clean under clang, the image's compiler, but did not under
gcc: the README's Linux build (`dnf install … gcc`, `meson setup builddir`) stopped at
`-Wshadow` errors. On 2026-12-27, with gcc 16.2 and glibc in the project's image:

- 26 places where a parameter or local had the name of a typedef of the core
  (`const statement* statement`, `const operand* const operand = …`, `char operand[32]`,
  `const defined_label* const label`), in `src/explain-c.c`, `src/explain-views.c`,
  `gui/session.c` and `gui/session-json.c`. clang does not report these; gcc does.
- 2 `-Wformat-truncation=` in `header_text` (`src/explain-views.c`), in the release
  build only (`-O3`): the header buffers held 320 characters and the longest header is
  366\.

## What was done

- **The names.** Each such variable is renamed from its declaration to the end of its
  function; the types keep their names. A pointer to the type of the same name is
  `the_statement` or `the_operand`, a string holding the text is `statement_text` or
  `label_text`, the character buffer is `operand_text`, and the pointer to a label's
  definition is `the_label`. The codemod was
  `tasks/adhoc/core-warnings-under-gcc/rename_shadowing_names.py` (removed with this
  task's archive commit; it is in the work commit). It skips strings, comments, struct
  members and uses of the type, and a second run changes nothing. One more site of the
  same form in `gui/window.c`, which meson does not build, was renamed with it, and the
  prototype of `session_operand_page` in `gui/session.h` matches its definition.
- **The header buffers.** `HEADER_TEXT_SIZE` (`2 * NARRATION_TEXT_SIZE + 64`) holds the
  longest header, with the sum in its comment; both callers of `header_text` use it.
- `meson.build`'s comment on `-Wshadow` says why no variable has those three names.

No behavior changed, so the ports needed nothing.

## Checks

- gcc and clang, debug and release (`meson setup --buildtype=…`, the project's flags,
  `-Werror`): all four build with no error. Before the change gcc's release build had 42
  shadow diagnostics (26 places, some files compiled for two targets) and 4 truncation
  ones.
- `meson test` under gcc: 444 passed. Under clang: 444 passed. (A first gcc run, made
  while another build was running, had three tests time out; alone, all pass.)
- `make gui-check` (compiles `gui/window.c`, starts each window on a virtual display,
  checks widget IDs): passed.

## Not done, and why

- **The two `-Wsign-conversion` warnings inside musl's `FD_SET`** (`src/spim.c`): they
  need `musl-gcc`, which the image no longer has (its static build is clang's since
  2026-12-24), so they were not reproduced and nothing was changed for them.
- **`-Dcore_werror=false` in the Dockerfile:** already gone; nothing to remove.
- **Two warnings in `examples/`** under gcc (`-Wimplicit-fallthrough` in `libstdlib.c`,
  `-Wstringop-truncation` in `str-demo.c`): the teaching examples are outside the core's
  `-Werror` on purpose and were left as they are.

## Seen on the way

`make gui-check` failed once with "c: it stopped: could not open a display" on its first
window and passed when run again: the first program can start before the virtual display
is up.
