# Make gdb and lldb work on the examples in the container

**Status:** proposed — needs go-ahead (and an answer to the Open question)

**Priority:** 2

**Difficulty:** 4

**Created:** 2026-12-22 (William Emerison Six <billsix@gmail.com>)

**Spans:** this repo; then github.com/billsix/runClaudeInContainer and
github.com/billsix/runCrushInContainer, for the lesson.

## BLUF

Find out why debugging an example does not work in this project's container, fix it, and
write the cause into both sandbox repos so that a new project does not repeat it. Done
means a student in `make shell` can build an example, set a breakpoint, step, and print
a variable, in gdb and in lldb, with no error about address randomization.

## Context (read first)

**Address space layout randomization (ASLR).** Both debuggers try to turn it off with
the `personality` system call, and the container's seccomp filter refuses that. Web
reports describe the same refusal under the default container profile, and the same two
remedies: `--security-opt seccomp=unconfined`, or telling the debugger not to try
(<https://discourse.llvm.org/t/running-lldb-in-a-container/76801>,
<https://github.com/moby/moby/issues/43011>).

|  | spimulator | github.com/billsix/apue |
| -- | -- | -- |
| `entrypoint/dotfiles/.lldbinit` | `target.disable-aslr false` | `target.disable-aslr true` |
| run flags for debugging | none | `ALLOW_LLDB` in its `Makefile`: `--cap-add=SYS_ADMIN --security-opt seccomp=unconfined` |

spimulator's setting came from `tasks/archive/2026/07/07/container-aslr-lldb.md`. Each
file is right only with its own flags: apue's `.lldbinit` without apue's flags fails.

**What was measured on 2026-12-22**, nested in the sandbox, in the image
`localhost/spimulator`, using its `examples/src/bin-debug/`:

- **lldb works** as configured: on `echo` it stops at `my_main`, steps, and prints a
  backtrace. With `disable-aslr true` it fails:
  `personality set failed: Function not implemented`.
- **gdb works, with a warning:**
  `Error disabling address space randomization: Function not implemented`, then it stops
  at `my_main` and steps.
- Adding apue's two flags changed nothing nested, because the outer sandbox's filter
  still applies. **They must be tested on the host.**
- The demos are not position-independent, so ASLR moves their stack and not their code.
  A breakpoint does not depend on it.

**Two other faults found, which may be what is being noticed:**

1. **In `make shell` the debug binaries are missing.** The image builds
   `/spimulator/examples/src/bin-debug`, but `make shell` mounts the checkout over
   `/spimulator`, and the checkout has no `bin-debug/`.
2. **`break my_main` is wrong for many demos.** The `Dockerfile` comment recommends it,
   but the stdin demos define only `_start` (`helloworld` does), so the breakpoint is
   never hit and the program runs to its end. In a demo that has `my_main`, `_start` has
   no line information, so breaking there and using `next` also runs to the end.

Related: `tasks/examples-c-debug-build-via-meson.md` would put the debug builds on the
`PATH`, which would remove the first fault.

## Plan

- [ ] `[HOST]` `make shell`, `make -C examples/src debug`, then debug `helloworld` and
  `echo` in both debuggers. Record the exact messages.
- [ ] Try apue's flags there. Prefer a narrower set if it is enough:
  `seccomp=unconfined` without `SYS_ADMIN`, or a seccomp profile that only adds
  `personality`.
- [ ] Choose: keep ASLR on and quiet gdb (`set disable-randomization off` in
  `.gdbinit`), or allow it to be turned off, which gives the same stack addresses on
  every run.
- [ ] Fix the two faults above, and say in `README.md` how to debug a demo.
- [ ] Add a check that runs both debuggers in batch mode on one demo of each kind, and
  fails if the breakpoint is not hit.
- [ ] Check `pgu/Dockerfile` (it writes its own `.lldbinit`) and
  github.com/billsix/programmingFromTheGroundUp's `Dockerfile` (the same line).
- [ ] **Record it in runClaudeInContainer and mirror it to runCrushInContainer:** a
  reference doc on debuggers in containers, a line in the shared conventions pointing to
  it, and a rule in the personal template (github.com/billsix/dotfiles) for projects
  that ship a debugger. The debugger setting and the run flags must be chosen together.

## Open question

1. What do you see when it goes wrong: which command, which demo, and what message?
   Recommendation: paste it if you have it; otherwise the first step looks for it.
