# Make gdb and lldb work on the examples in the container

**Done:** 2026-12-23. Requested by William Emerison Six <billsix@gmail.com>, 2026-12-22,
as "Something about aslr".

**Spans:** this repo; github.com/billsix/runClaudeInContainer (the lesson,
`tasks/reference/debuggers-in-containers.md`), github.com/billsix/runCrushInContainer
(its mirror) and github.com/billsix/dotfiles (the template rule).

Address space layout randomization (ASLR) was not what stopped a student. Three faults
were, all measured in the project's image, and each is fixed:

1. **`make shell` had no debug binaries.** The image builds `examples/src/bin-debug`,
   and the mounted checkout hides it. `entrypoint/shell.sh` now builds it there when an
   interactive shell starts.
2. **The build command in each demo's header had no `-g`,** so a debugger stopped at
   `_start` and the next step ran to the end. All 78 headers have it now.
3. **The documented breakpoint, `my_main`, does not exist in the demos that define their
   own `_start`,** `helloworld` among them. `examples/READING-ORDER.md`, "Stepping the C
   in a debugger", says which to use.

`examples/tests/check-debugging.sh` builds one demo of each kind from its own header
line and has the debugger stop, step and read the variables. It runs for gdb and for
lldb in the `examples` suite, and it fails on the header line without `-g`.

**ASLR:** both debuggers try to turn it off with the `personality` system call, which
the container may refuse. gdb then warns and carries on; lldb refuses to start. Both are
told not to try (`entrypoint/dotfiles/.gdbinit` and `.lldbinit`; the pgu image writes
the same two settings). The demos are not position-independent, so their code does not
move. The maintainer could not reproduce the failure on the host, and thinks the demos
had not been built in debug mode, so the run flags stay as they are.

After `make -C examples/src debug`, gdb stops in all 79 demos, and lldb stops and steps
in 77. In `exit` and `yes` lldb did not complete a step; one ends and the other loops at
once, and the cause was not looked into.

github.com/billsix/programmingFromTheGroundUp's `Dockerfile` already has the right lldb
setting and was not changed.

`tasks/examples-c-debug-build-via-meson.md` would put the debug builds on the `PATH` and
replace the first fix. It waits on its own open questions.
