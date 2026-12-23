# Mount only the display and sound sockets, not all of `$XDG_RUNTIME_DIR`

**Status:** in progress

**Priority:** 1

**Difficulty:** 2

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

## BLUF

`pgu/Makefile` mounts the host's whole `$XDG_RUNTIME_DIR`, which also holds the ssh and
gpg agents' sockets. Those must never enter a container. Done means that only the
Wayland socket are mounted, one by one, in a runtime directory of the container's own.

## Context (read first)

In github.com/billsix/runClaudeInContainer:

- `tasks/reference/shell-exec-and-container-template.md`, "Display and sound sockets":
  the block to use, tested there.
- `tasks/reference/git-workflow-conventions.md`, "Pushing is mine": why no agent socket
  may enter a container.
