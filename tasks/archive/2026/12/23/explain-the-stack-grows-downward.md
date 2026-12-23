# Teaching mode: explain that the stack grows downward, with a picture

**Done:** 2026-12-23. Requested by William Emerison Six <billsix@gmail.com>, 2026-12-22:
"when mentioning something at the bottom of the stack, make sure to explain that the
stack grows downward and maybe draw some ASCII art".

The `$sp` entry of `new here` now says that the lowest word is the newest one and that
the stack grows downward, toward lower addresses. From level 2 on, in the C engine and
all three ports, the narration also draws the stack from the step's real values:

```
     stack     total's part of the stack, called its frame. $fp stays at one end
               of it while the function runs.
               higher addresses
                 0x7fffffd4  <- $fp
                 0x7fffffd0  -4($fp)   sum
                 0x7fffffcc  -8($fp)   (saved $fp)  <- $sp
               lower addresses
```

There are three pictures: `$sp` moving down, `$sp` moving up, and the frame when `$fp`
is set up. Each is drawn the first time it happens and afterwards only by `more`. The
slot names come from the routine's SYMBOL TABLE. A change of `$sp` of more than 64 KiB,
or one that is not a whole number of words, is not drawn; long pictures leave words out
and say how many.

"Top" and "bottom" are not used: the newest word is the lowest one, yet it is usually
called the top. The wording is recorded in
`tasks/reference/teaching-mode-learner-model.md`. The code is `say_stack_picture` in
`src/explain-views.c`. Verified by the full meson run (434 tests).
