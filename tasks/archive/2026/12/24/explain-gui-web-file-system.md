# C and assembly files inside the browser version, with room for the user's own

**Status:** done 2026-12-24 (go-ahead: William Emerison Six <billsix@gmail.com>,
2026-12-23)

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

The browser version of the graphical teaching mode comes with the examples' C and
assembly, and a student with only a browser can open a demo, change it, compile it with
`spimcc`, step it, and find it again after a reload. How it works:
`tasks/reference/explain-gui-design.md`, "In a browser".

The request: "Whenever we're able to make the web version, and the C compiler is ready,
I want a fake file system for the web assembly, with C source code and assembly language
preloaded, with the ability for the user to type in new programs into that fake file
system."

## What was decided and done

- `spimcc.c` is compiled for the page as a second program, with a replacement for its
  system calls. The other way, running its own compiled assembly on the simulator inside
  the page, was slower, and the engine holds one program at a time.
- The user's programs are kept in the browser's storage across reloads (William Emerison
  Six <billsix@gmail.com>, 2026-12-23), and can be downloaded and uploaded.
- The Source window and its menus are the native ones; only saving, downloading,
  uploading and starting the compiler differ.

## Checks

- Under Node, `gui/test_compile.py` passes with the page's compiler, and for the 62
  demos in SpimC that the menus list its assembly was the same, byte for byte, as native
  `spimcc`'s.
- In headless Chromium, a new program was compiled and loaded, and was still there after
  a reload (`make gui-web-check`).
- Not checked: downloading and uploading, and a browser on a real display.
