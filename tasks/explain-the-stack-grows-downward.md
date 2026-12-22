# Teaching mode: explain that the stack grows downward, with a picture

**Status:** proposed — needs go-ahead

**Priority:** 3

**Difficulty:** 4

**Created:** 2026-12-22 (William Emerison Six <billsix@gmail.com>)

## BLUF

When the narration mentions the bottom of the stack or a change to `$sp`, say that the
stack grows toward lower addresses, and draw it in ASCII. Done means a reader who meets
the stack for the first time sees which way it grows and where `$sp`, `$fp` and the
slots are, in C and all three ports.

## Context

- Today, on the first change to `$sp`, `new here` says: "the stack pointer: the address
  of the lowest word of the stack. A function makes room for its variables by
  subtracting from it." It never says "grows downward" and has no picture. The text is
  `TERM_STACK_POINTER` in `src/explain-views.c`; the frame pointer's entry follows it.
- "Bottom" and "top" are ambiguous here: the newest word is at the lowest address, yet
  it is usually called the top of the stack. Pick one wording, say what it means, and
  use it everywhere.
- `tasks/reference/memory-layout-stack-heap-break.md`: the memory map this must agree
  with.
- `tasks/reference/teaching-mode-learner-model.md`: stack frames are knowledge state K3,
  introduced at levels 2 and 3; prose is at most 80 columns; a thing is said once, then
  shortened.

A sketch, using the values of `print1through10.asm`'s first instruction:

```
  higher addresses
      0x7ffff1d0   <- $sp was here
      0x7ffff1cc   |  room for 2 words
      0x7ffff1c8   <- $sp is here now
  lower addresses     (the stack grows this way)
```

## Plan

- [ ] Find every message that mentions the stack, `$sp`, `$fp` or a frame slot.
- [ ] Settle the wording for top and bottom, and add "grows downward" to the `$sp`
  entry.
- [ ] Draw the picture from the step's real values: in full the first time a frame is
  built, and when it is released; afterwards only through `more`.
- [ ] Consider marking the slot a load or store uses, with the C variable's name.
- [ ] Regenerate and read the goldens; make the same change in the three ports; update
  the learner-model doc.

## Verification

The `explain_*` tests and each port's suite pass, and nothing printed is wider than 80
columns.

## Open questions

None. The plan has the picture start at level 2, where `$sp` is first explained; level 1
hides addresses by design.
