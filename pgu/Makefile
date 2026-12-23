.DEFAULT_GOAL := help

BUILD_DOCS ?= 1
USE_GRAPHICS ?= 1

TMUX_FILE := $(HOME)/.tmux.conf
TMUX_REAL_PATH := $(shell readlink -f $(TMUX_FILE))
TMUX_MOUNT := $(shell if [ -f $(TMUX_REAL_PATH) ]; then echo "-v $(TMUX_REAL_PATH):/root/.tmux.conf:Z" ; fi)


CONTAINER_CMD ?= $(shell command -v podman >/dev/null 2>&1 && echo podman || echo docker)
# Not plain programmingfromthegroundup: github.com/billsix/programmingFromTheGroundUp
# (the x86 book) builds an image of that name.
CONTAINER_NAME = programmingfromthegroundup-mips

# Extra flags for every container `run`. Auto-set when running nested inside a
# runClaudeInContainer/runCrushInContainer sandbox (which exports NESTED_PODMAN=1,
# making --cgroups=disabled apply so podman-in-podman works); empty — and
# byte-identical behavior — on a normal host. Overridable:
#   make shell PODMAN_RUN_FLAGS='--cgroups=disabled --network=host'
# On `run` lines only, never `build` (podman build rejects --cgroups). Convention:
# runClaudeInContainer tasks/reference/nested-podman-design.md.
# Only where the cgroup tree is read-only (an older host stack); elsewhere a nested run keeps
# its cgroup, so --memory, --cpus, --pids-limit and podman stats work.
PODMAN_RUN_FLAGS ?= $(if $(filter 1,$(NESTED_PODMAN)),$(if $(shell test -w /sys/fs/cgroup/cgroup.subtree_control || echo ro),--cgroups=disabled))
# In-container mount path of this folder (pgu/ of the spimulator repository).
REPO_MOUNT = /pgu
# The worked-examples appendix includes ../../../examples/... from docs/source, which
# is /examples in the container: the spimulator repository's examples/, read-only.
FILES_TO_MOUNT = -v $(shell pwd):$(REPO_MOUNT)/:Z \
                 -v $(abspath ../examples):/examples/:ro,z \
                 -v ./entrypoint/shell.sh:/usr/local/bin/shell.sh:Z \
                 -v ./entrypoint/format.sh:/usr/local/bin/format.sh:Z \
                 -v ./entrypoint/pdf.sh:/usr/local/bin/pdf.sh:Z \
                 -v ./entrypoint/epub.sh:/usr/local/bin/epub.sh:Z \
                 -v ./entrypoint/html.sh:/usr/local/bin/html.sh:Z \
                 -v ./entrypoint/build-book.sh:/usr/local/bin/build-book.sh:Z \
                 -v ./entrypoint/dotfiles/.extrabashrc:/root/.extrabashrc:Z \
                 $(TMUX_MOUNT)


OUTPUT_DIR_TO_MOUNT = -v ./output/:/output/:Z

USE_X = -e DISPLAY=$(DISPLAY) \
	-v /tmp/.X11-unix:/tmp/.X11-unix \
	--security-opt label=type:container_runtime_t
# The host's Wayland socket, by itself, in a runtime directory of the container's own.  Never
# the host's whole XDG_RUNTIME_DIR: it also holds the ssh and gpg agents' sockets.  realpath
# follows WSL's link into /mnt/wslg, and is empty when there is no socket; programs then use X11.
CONTAINER_RUNTIME_DIR := /run/user/0
host_socket = $(if $(and $(XDG_RUNTIME_DIR),$(1)),$(realpath $(XDG_RUNTIME_DIR)/$(1)))
WAYLAND_SOCKET := $(call host_socket,$(WAYLAND_DISPLAY))
WAYLAND_FLAGS_FOR_CONTAINER = -e XDG_RUNTIME_DIR=$(CONTAINER_RUNTIME_DIR) \
	--tmpfs $(CONTAINER_RUNTIME_DIR):rw,mode=0700 \
	$(if $(WAYLAND_SOCKET),-e WAYLAND_DISPLAY=wayland-0 -v $(WAYLAND_SOCKET):$(CONTAINER_RUNTIME_DIR)/wayland-0)

# One set of run flags for `shell` and `shell-exec`, so the two cannot drift.
SHELL_RUN_FLAGS = \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(OUTPUT_DIR_TO_MOUNT) \
		$(USE_X) \
		$(WAYLAND_FLAGS_FOR_CONTAINER)

# shell-exec payload: cd to the folder's mount (independent of shell.sh's own cd), then
# run the inline CMD, else the folder-relative SCRIPT. Prefers CMD when both are set.
SHELL_EXEC_ARGS = -c 'cd $(REPO_MOUNT) && $(if $(CMD),$(CMD),exec bash $(SCRIPT))'
REQUIRE_IMAGE = @$(CONTAINER_CMD) image exists $(CONTAINER_NAME) || \
	{ echo "no '$(CONTAINER_NAME)' image: run 'make image' first"; exit 2; }



.PHONY: all
all: shell ## Build the image and get a shell in it

.PHONY: image
image: ## Build podman image to run the examples
	# build the container
	$(CONTAINER_CMD) build \
                         --build-arg BUILD_DOCS=$(BUILD_DOCS) \
                         --build-arg USE_GRAPHICS=$(USE_GRAPHICS) \
                         -t $(CONTAINER_NAME) \
                         .


.PHONY: shell
shell: format  ## Get Shell into a ephermeral container made from the image
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) -it --rm $(SHELL_RUN_FLAGS) $(CONTAINER_NAME) /usr/local/bin/shell.sh

.PHONY: shell-exec
shell-exec: ## Run a script/command in the container env (no TTY): make shell-exec SCRIPT=path | CMD='...'
	$(if $(strip $(SCRIPT)$(CMD)),,$(error usage: make shell-exec SCRIPT=<folder-relative path> | CMD="..."))
	$(REQUIRE_IMAGE)
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm $(SHELL_RUN_FLAGS) $(CONTAINER_NAME) /usr/local/bin/shell.sh $(SHELL_EXEC_ARGS)


.PHONY: format
format: image ## Format the C code
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(OUTPUT_DIR_TO_MOUNT) \
		$(USE_X) \
		$(CONTAINER_NAME) \
		/usr/local/bin/format.sh

.PHONY: docs
docs: html pdf epub ## Build the book in HTML, PDF, and EPUB form

.PHONY: html
html: image ## Build the book in HTML form
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(OUTPUT_DIR_TO_MOUNT) \
		$(CONTAINER_NAME) \
		/usr/local/bin/html.sh

.PHONY: pdf
pdf: image  ## Build the book in PDF form
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(OUTPUT_DIR_TO_MOUNT) \
		$(CONTAINER_NAME) \
		/usr/local/bin/pdf.sh

.PHONY: epub
epub: image  ## Build the book in EPUB form
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(OUTPUT_DIR_TO_MOUNT) \
		$(CONTAINER_NAME) \
		/usr/local/bin/epub.sh



# Lists each target whose line carries a "## description" comment, such as
# "image: ## Build the image". The pattern matches a target name (letters, digits,
# "_", "-") and a colon, then "## " and the text; awk splits each match at
# ":...## " into the name and the description.
.PHONY: help
help:
	@grep --extended-regexp '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-30s\033[0m %s\n", $$1, $$2}'
