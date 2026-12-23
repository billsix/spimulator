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
`localhost/spimulator`, on a fresh clone. The maintainer reports being unable to debug
any example, and asked for it to be tried on any of them.

1. **`make shell` has no debug binaries.** `examples/src/bin-debug` does not exist
   there. The image builds it, but `make shell` mounts the checkout over `/spimulator`
   and hides it. So `gdb bin-debug/helloworld`, the use the `Dockerfile` describes,
   fails at once.
2. **The build command written in each demo has no `-g`.** Following `helloworld.c`'s
   own comment gives a program with no line information: gdb stops at `_start`, then
   `next` runs to the end; lldb printed no stop at all, and the program ran to its end.
   Adding `-g` to that same command fixes both.
3. **`break my_main` is wrong for the demos that only define `_start`**, `helloworld`
   among them; and where `my_main` exists, `_start` has no line information.
4. **After `make -C examples/src debug`, debugging works.** gdb stopped at the
   breakpoint (`my_main`, else `_start`) in all 79 demos, and lldb stopped and stepped
   in 77. In the other two, `exit` and `yes`, lldb did not complete a step; both leave
   or loop at once, and the cause was not looked into.
5. **ASLR is a warning here, not a failure.** gdb prints
   `Error disabling address space randomization: Function not implemented` and carries
   on; lldb is silent, because its setting tells it not to try. With `disable-aslr true`
   lldb does refuse to start: `personality set failed: Function not implemented`. The
   demos are not position-independent, so their code does not move. A demo built as PIE
   stops first inside the dynamic loader's own `_start`, which is confusing.
6. `spimulator` itself stops at `main` and steps in gdb.
7. Adding apue's two flags changed nothing nested, because the outer sandbox's filter
   still applies.

So faults 1 to 3 stop a student who follows the project's own instructions, whatever
ASLR does. Whether the maintainer's host adds a failure of its own (its seccomp filter
and SELinux are not the sandbox's) can only be seen there.

Related: `tasks/examples-c-debug-build-via-meson.md` would put the debug builds on the
`PATH`, which would remove the first fault.

## Plan

- [ ] Make debug builds exist in `make shell`: build them on first use, or do
  `tasks/examples-c-debug-build-via-meson.md` first, which puts them on the `PATH`.
- [ ] Add `-g` to the documented build command in every demo.
  `tools/check_example_commands.py` runs those lines, so it proves they still work.
  Update `tasks/reference/example-c-teaching-style.md`, which specifies the line.
- [ ] Correct the `Dockerfile` comment about `my_main`, and say in `README.md` how to
  debug a demo of each kind.
- [ ] `[HOST]` Repeat with the command in the Open question. If it fails there, try
  apue's flags, narrowest first: `seccomp=unconfined` without `SYS_ADMIN`, or a seccomp
  profile that only adds `personality`.
- [ ] Choose: keep ASLR on and quiet gdb (`set disable-randomization off` in
  `.gdbinit`), or allow it to be turned off, which gives the same stack addresses on
  every run.
- [ ] Add a check that runs both debuggers in batch mode on one demo of each kind, and
  fails if the breakpoint is not hit.
- [ ] Check `pgu/Dockerfile` (it writes its own `.lldbinit`) and
  github.com/billsix/programmingFromTheGroundUp's `Dockerfile` (the same line).
- [ ] **Record it in runClaudeInContainer and mirror it to runCrushInContainer:** a
  reference doc on debuggers in containers, a line in the shared conventions pointing to
  it, and a rule in the personal template (github.com/billsix/dotfiles) for projects
  that ship a debugger. The debugger setting and the run flags must be chosen together.

## Open question

1. Does it also fail on the host once the debug build exists? In `make shell`, run
   `make -C examples/src debug && gdb -ex 'break _start' -ex run examples/src/bin-debug/helloworld`
   and paste what it prints. The faults above can be fixed without the answer; it
   decides only whether the run flags change too.
