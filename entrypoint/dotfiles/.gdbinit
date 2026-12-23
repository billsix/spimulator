set debuginfod enabled off
# gdb turns address space layout randomization off with the personality system
# call, which the container's seccomp policy may refuse, with a warning. Leave
# it on: the demos are not position-independent, so their code does not move.
set disable-randomization off
