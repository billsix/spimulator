# A breakpoint instruction left in memory with no breakpoint recorded for it

**Done:** 2026-12-19 (William Emerison Six <billsix@gmail.com>). Created the same day
from "Found, not fixed" in
`tasks/archive/2026/12/19/port-rust-docstrings-and-doctests.md` and
`tasks/archive/2026/12/19/port-python-docstrings-and-doctests.md`.

## What was wrong

`breakpoint ADDRESS` on a word of the text segment that holds no instruction printed "No
instruction to breakpoint at address …" and recorded no breakpoint, but had already
stored the shared breakpoint instruction in that word. Any later look at the word
(`print ADDRESS`, a disassembly that reaches it) then never returned: the formatter saw
the breakpoint instruction, asked for the breakpoint to be deleted, was told "No
breakpoint to delete", and called itself on the same word.

All four engines did this, the C engine included, so it comes from upstream SPIM and not
from the ports. Measured before the fix with the session `load "tt.le.s"`,
`breakpoint 0x00400ff0`, `print 0x00400ff0`:

| engine | result |
| -- | -- |
| C | segmentation fault (exit 139) after 58,214 lines of "No breakpoint to delete" |
| Python | `RecursionError` (exit 1) |
| Haskell | no end; stopped by a 20 s timeout with 5.3 million lines printed |
| Rust | "fatal runtime error: stack overflow" (exit 134) |

## What was done

- `set_breakpoint` returns "no instruction" without writing when the word holds no
  instruction: `src/instruction.c`, `port/python/spimulator_py/instruction.py`,
  `port/rust/src/instruction.rs` (`Machine::set_breakpoint`),
  `port/haskell/src/InstFormat.hs` (`setBreakpoint`). The message `add_breakpoint`
  prints is the one it printed before.
- Each port's `set_breakpoint` comment says so and has a runnable example of the case.
- `port/harness/repl_corpus/breakpoint_empty_slot.in` is the session: a breakpoint on an
  empty word, a `print` of it, `list`, then a real breakpoint and the same `print`
  again. The `<port>-repl` tests compare each port's transcript with the C engine's.

After the fix the four engines print the same six lines for that session,
`[0x00400ff0] <none>` for the word both times, and exit 0.

## Decisions

- **Fix all four engines instead of recording it as the C engine's behavior** (the
  agent's decision; the task had left it as an open question for the case where C did
  the same). The C engine crashed, which no program or session can want, and the fix
  changes no message.
- **The formatter was left as it is.** Its loop needs the breakpoint instruction in
  memory with no entry in the breakpoint list. After this fix nothing in an engine
  produces that: the instruction is compared by identity, so a program's own `break` is
  a different object, and `set_breakpoint` has one caller, `add_breakpoint`, which
  records every breakpoint it stores. A direct call to a port's `set_breakpoint` from
  outside (a Python or Rust caller using the port as a library) can still do it.

## Gates

In the container, through `make shell-exec`: `entrypoint/format.sh` exit 0, then a
scratch build of every target and `meson test`, 412 of 412 passing (the three
`<port>-repl` tests run the new session; `dispatch_check` first rejected two early
returns in a row in the C fix, which became one test). The sanitizer and software-ALU
builds run only in the image build; `make ci-local` covers them and its result is in the
merge request.
