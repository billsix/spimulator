.DEFAULT_GOAL := help

# Optional features a lean image drops: `make image MINIMAL_IMAGE=1` (CI, a small
# export) turns these off; otherwise they default on. Convention: runClaudeInContainer
# tasks/reference/minimal-nested-images.md.
USE_EMACS ?= $(if $(filter 1,$(MINIMAL_IMAGE)),0,1)
BUILD_DOCS ?= $(if $(filter 1,$(MINIMAL_IMAGE)),0,1)
# Gate flags stay on even in a lean image. BUILD_TREE_SITTER builds and tests the
# editor grammar, whose keyword lists are generated from include/opcodes.tsv, so an
# image without it never checks the grammar.
BUILD_TREE_SITTER ?= 1
# Gate the image on a UBSan(trap)+ASan build+test of spim. Set RUN_SANITIZERS=0
# to skip (faster rebuilds). See tasks/archive/2026/06/16/ubsan-sweep.md.
RUN_SANITIZERS ?= 1

CONTAINER_CMD ?= $(shell command -v podman >/dev/null 2>&1 && echo podman || echo docker)
CONTAINER_NAME = spimulator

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
# Absolute host paths ($(CURDIR)), which both podman and docker accept; docker reads
# a bare relative `.` as a volume name.
FILES_TO_MOUNT = -v $(CURDIR):/spimulator/:Z \
                 -v $(CURDIR)/entrypoint/shell.sh:/usr/local/bin/shell.sh:Z \
                 -v $(CURDIR)/entrypoint/format.sh:/usr/local/bin/format.sh:Z \
                 -v $(CURDIR)/entrypoint/lint.sh:/usr/local/bin/lint.sh:Z \
                 -v $(CURDIR)/entrypoint/dotfiles/.tmux.conf:/root/.tmux.conf:Z

# USE_EMACS=1 (the default) bind-mounts just the vendored elpa/ tree into the
# container so an interactive `make shell` can *use* the vendored packages (:U
# chowns it to the container user, :z relabels for SELinux). Mounting ONLY elpa/
# (not the whole .emacs.d/) keeps the build-time tree-sitter grammar dropped into
# /root/.emacs.d/tree-sitter/ intact. The image holds only the Emacs binary; init.el
# byte-compiles the vendored elpa/ into this mount on Emacs's first start (the .elc
# files are gitignored). Set USE_EMACS=0 to skip the mount. To
# *refresh* the vendored packages, use `make update-emacs-packages` below.
ifeq ($(USE_EMACS), 1)
  ELPA_MOUNT= -v $(CURDIR)/entrypoint/dotfiles/.emacs.d/elpa:/root/.emacs.d/elpa:U,z
else
  ELPA_MOUNT=
endif



.PHONY: all
all: shell ## Build the image and get a shell in it

.PHONY: image
image: ## Build podman image to run the examples
	# build the container
	$(CONTAINER_CMD) build \
                         -t $(CONTAINER_NAME) \
                         --build-arg USE_EMACS=$(USE_EMACS) \
                         --build-arg BUILD_TREE_SITTER=$(BUILD_TREE_SITTER) \
                         --build-arg BUILD_DOCS=$(BUILD_DOCS) \
                         --build-arg RUN_SANITIZERS=$(RUN_SANITIZERS) \
                         $(ELPA_MOUNT) \
                         .


# --- shell / shell-exec share ONE container invocation, defined here so the two
# targets can never drift. Scoped to this pair ONLY. See runClaudeInContainer
# tasks/add-shell-exec-target.md for the design.
SHELL_RUN_FLAGS = \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(ELPA_MOUNT)

# In-container repo mount path (matches FILES_TO_MOUNT: -v .:/spimulator/).
REPO_MOUNT = /spimulator

# shell-exec payload: cd to the repo root (independent of shell.sh's own cd), then
# run the inline CMD, else the repo-relative SCRIPT. Prefers CMD when both are set.
SHELL_EXEC_ARGS = -c 'cd $(REPO_MOUNT) && $(if $(CMD),$(CMD),exec bash $(SCRIPT))'

.PHONY: shell
shell: format ## Get Shell into a ephermeral container made from the image
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) -it --rm $(SHELL_RUN_FLAGS) $(CONTAINER_NAME) /usr/local/bin/shell.sh

.PHONY: shell-exec
# First line of a target that runs in the image and must not build it: say what to run
# when the image is absent.
REQUIRE_IMAGE = @$(CONTAINER_CMD) image exists $(CONTAINER_NAME) || \
	{ echo "no '$(CONTAINER_NAME)' image: run 'make image' first"; exit 2; }

shell-exec: ## Run a script/command in the container env (no TTY): make shell-exec SCRIPT=path | CMD='...'
	$(if $(strip $(SCRIPT)$(CMD)),,$(error usage: make shell-exec SCRIPT=<repo-relative path> | CMD="..."))
	$(REQUIRE_IMAGE)
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm $(SHELL_RUN_FLAGS) $(CONTAINER_NAME) /usr/local/bin/shell.sh $(SHELL_EXEC_ARGS)


# Refresh the vendored Emacs packages. Forces USE_EMACS=1 and rebuilds the image
# first. Then, in the container, wipes the elpa tree and reinstalls from MELPA
# into the host's bind-mounted entrypoint/dotfiles/.emacs.d/elpa (the
# install-melpa-packages.el is mounted read-only, so edits to it take effect
# without a rebuild). Mounting ONLY elpa/ leaves the build-time tree-sitter
# grammar (/root/.emacs.d/tree-sitter/) untouched. Finally strips compiled
# *.elc/*.eln (machine-specific; init.el recompiles them on the next Emacs
# start) and force-stages the elpa tree (git add -A -f overrides .gitignore's
# *.elc/*.eln/...) so it is ready to commit. Needs network access.
.PHONY: update-emacs-packages
update-emacs-packages: ## USE_EMACS=1: rebuild image, wipe+reinstall elpa, strip *.elc/*.eln, git add -f
	$(MAKE) image USE_EMACS=1
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm \
		-v $(CURDIR)/entrypoint/dotfiles/.emacs.d/elpa:/root/.emacs.d/elpa:U,z \
		-v $(CURDIR)/entrypoint/dotfiles/.emacs.d/install-melpa-packages.el:/root/.emacs.d/install-melpa-packages.el:ro,z \
		--entrypoint /bin/bash \
		$(CONTAINER_NAME) \
		-c 'set -e; find /root/.emacs.d/elpa -mindepth 1 -delete; \
		    emacs --batch --load /root/.emacs.d/install-melpa-packages.el'
	cd $(CURDIR)/entrypoint/dotfiles/.emacs.d/elpa && \
		find . \( -iname '*.elc' -o -iname '*.eln' \) -delete && \
		git add -A -f .
	@echo "Done: reinstalled packages, stripped *.elc/*.eln, staged elpa -- review and commit."


# The C library and the line editor that spimulator is linked with, vendored by source
# under deps/ (tasks/reference/static-musl-binary.md). Each target re-vendors one from its upstream
# release tarball on the host; commit the result as '<dep> <version>', the pin. Pattern:
# github.com/billsix/runClaudeInContainer tasks/reference/vendoring-third-party-source-deps.md.
.PHONY: update-musl
update-musl: ## Re-vendor musl into deps/musl: make update-musl MUSL_REF=1.2.6
	@[ -n "$(MUSL_REF)" ] || { echo 'usage: make update-musl MUSL_REF=<version, e.g. 1.2.6>'; exit 2; }
	bash tools/update-musl.sh "$(MUSL_REF)"

.PHONY: update-ncurses
update-ncurses: ## Re-vendor ncurses into deps/ncurses: make update-ncurses NCURSES_REF=6.6
	@[ -n "$(NCURSES_REF)" ] || { echo 'usage: make update-ncurses NCURSES_REF=<version, e.g. 6.6>'; exit 2; }
	bash tools/update-ncurses.sh "$(NCURSES_REF)"

.PHONY: update-libedit
update-libedit: ## Re-vendor libedit into deps/libedit: make update-libedit LIBEDIT_REF=20260512-3.1
	@[ -n "$(LIBEDIT_REF)" ] || { echo 'usage: make update-libedit LIBEDIT_REF=<version, e.g. 20260512-3.1>'; exit 2; }
	bash tools/update-libedit.sh "$(LIBEDIT_REF)"

.PHONY: update-imgui
update-imgui: ## Re-vendor Dear ImGui into deps/imgui: make update-imgui IMGUI_REF=v1.92.5
	@[ -n "$(IMGUI_REF)" ] || { echo 'usage: make update-imgui IMGUI_REF=<tag, branch or commit, e.g. v1.92.5>'; exit 2; }
	bash tools/update-imgui.sh "$(IMGUI_REF)"

# The image also builds spimulator optimized and stripped, as one static file, and gates
# on the regression suite passing against it (Dockerfile, "The one-file release"). This
# copies that binary out to output/spimulator-static (gitignored). Like shell-exec, it runs on the
# existing image and does not build it.
.PHONY: static
static: ## Copy the image's static musl spimulator to output/spimulator-static (run make image first)
	$(REQUIRE_IMAGE)
	mkdir -p output
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(CONTAINER_NAME) \
		-c 'cp $(STATIC_BINARY) $(REPO_MOUNT)/output/spimulator-static'
	@echo "Wrote output/spimulator-static"

# Where the image installs the static binary (Dockerfile, SPIM_PREFIX/bin).
STATIC_BINARY = /usr/local/bin/spimulator-static


.PHONY: generate
# Runs on the EXISTING image, deliberately not `generate: image`: the image build checks
# that the committed tables match include/opcodes.tsv, so after a .tsv edit `make image`
# fails until the tables are regenerated. The image's Python and clang-format don't
# depend on the table.
generate: ## Regenerate every opcode table from include/opcodes.tsv (tools/gen_opcodes.py), and the GUI's explanation pages (tools/gen_gui_pages.py), on the existing image; commit the result
	@$(CONTAINER_CMD) image inspect $(CONTAINER_NAME) >/dev/null 2>&1 || { \
		echo "make generate: no $(CONTAINER_NAME) image yet. Run 'make image' first (before editing"; \
		echo "include/opcodes.tsv), or run 'python3 tools/gen_opcodes.py' on the host (needs clang-format, ruff and rustfmt)."; \
		exit 2; }
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(CONTAINER_NAME) \
		-c 'cd $(REPO_MOUNT) && python3 tools/gen_opcodes.py && python3 tools/gen_gui_pages.py'


.PHONY: format
format: image ## Format the C engine, the Python/Rust/Haskell ports and the Markdown (entrypoint/format.sh)
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(CONTAINER_NAME) \
		/usr/local/bin/format.sh

# The CI format gate (.github/workflows/checks.yml): format, then fail if that
# changed any tracked file. Nothing is committed; the diff is the report.
.PHONY: check-format
check-format: format ## (CI) run format, then fail if it changed any tracked file
	git diff --exit-code


# ---------------------------------------------------------------------------
# PGU book (pgu/) — build the MIPS-on-spim port into HTML/PDF/EPUB.
#
# The repo is mounted at /spimulator inside the container, so the book
# source lives at $(DOCS_SRC) and output is copied to ./output/pgu/ on
# the host (via the /spimulator mount).  We invoke sphinx-build
# directly rather than `make -C pgu/docs`, because the copied
# pgu/docs/Makefile routes every target through an INTERACTIVE
# `aspell check` (would hang a build).  Requires the image built with
# BUILD_DOCS=1.
# ---------------------------------------------------------------------------
DOCS_SRC   = /spimulator/pgu/docs/source
DOCS_BUILD = /spimulator/pgu/docs/build

define run_in_container
	$(CONTAINER_CMD) run $(PODMAN_RUN_FLAGS) --rm \
		--entrypoint /bin/bash \
		$(FILES_TO_MOUNT) \
		$(ELPA_MOUNT) \
		$(CONTAINER_NAME) \
		-c '$(1)'
endef

# Rasterize the book's SVG figures to PNG before building.  We loop
# over whatever .svg are present rather than hardcoding a list, so it
# never drifts (and we sidestep PGU's hardcoded, partly-broken
# inkscape lines).  PNGs land in _static beside the source bitmaps;
# they are git-ignored (see pgu/.gitignore).
RENDER_FIGURES = for f in $(DOCS_SRC)/_static/*.svg; do inkscape "$$f" --export-filename="$${f%.svg}.png"; done

.PHONY: docs
docs: html pdf epub ## Build the PGU book in HTML, PDF, and EPUB form

.PHONY: html
html: image ## Build the PGU book in HTML form
	@[ "$(BUILD_DOCS)" = 1 ] || { \
	  echo 'ERROR: make html needs the Sphinx + TeX Live docs toolchain,'; \
	  echo '       gated by the build-time flag BUILD_DOCS (currently BUILD_DOCS=$(BUILD_DOCS)).'; \
	  echo ''; \
	  echo 'Enable it persistently, then rebuild and run:'; \
	  echo "  echo 'export BUILD_DOCS=1' >> ~/.bashrc && source ~/.bashrc"; \
	  echo '  make image'; \
	  echo '  make html'; \
	  echo ''; \
	  echo '(This session only: run  export BUILD_DOCS=1  instead of the echo/source line.)'; \
	  exit 2; }
	$(call run_in_container,$(RENDER_FIGURES) && sphinx-build -M html $(DOCS_SRC) $(DOCS_BUILD))

.PHONY: pdf
pdf: image ## Build the PGU book in PDF form
	@[ "$(BUILD_DOCS)" = 1 ] || { \
	  echo 'ERROR: make pdf needs the Sphinx + TeX Live docs toolchain,'; \
	  echo '       gated by the build-time flag BUILD_DOCS (currently BUILD_DOCS=$(BUILD_DOCS)).'; \
	  echo ''; \
	  echo 'Enable it persistently, then rebuild and run:'; \
	  echo "  echo 'export BUILD_DOCS=1' >> ~/.bashrc && source ~/.bashrc"; \
	  echo '  make image'; \
	  echo '  make pdf'; \
	  echo ''; \
	  echo '(This session only: run  export BUILD_DOCS=1  instead of the echo/source line.)'; \
	  exit 2; }
	$(call run_in_container,$(RENDER_FIGURES) && sphinx-build -M latexpdf $(DOCS_SRC) $(DOCS_BUILD))

.PHONY: epub
epub: image ## Build the PGU book in EPUB form
	@[ "$(BUILD_DOCS)" = 1 ] || { \
	  echo 'ERROR: make epub needs the Sphinx + TeX Live docs toolchain,'; \
	  echo '       gated by the build-time flag BUILD_DOCS (currently BUILD_DOCS=$(BUILD_DOCS)).'; \
	  echo ''; \
	  echo 'Enable it persistently, then rebuild and run:'; \
	  echo "  echo 'export BUILD_DOCS=1' >> ~/.bashrc && source ~/.bashrc"; \
	  echo '  make image'; \
	  echo '  make epub'; \
	  echo ''; \
	  echo '(This session only: run  export BUILD_DOCS=1  instead of the echo/source line.)'; \
	  exit 2; }
	$(call run_in_container,$(RENDER_FIGURES) && sphinx-build -M epub $(DOCS_SRC) $(DOCS_BUILD))



.PHONY: image-export
image-export: ## export the OCI image to a timestamped tar in the repo root
	$(CONTAINER_CMD) save $(CONTAINER_NAME) -o $(CONTAINER_NAME)-$(shell date +%m-%d-%Y_%H-%M-%S).tar

.PHONY: image-import
image-import: ## import an OCI image tar: make image-import FILE=foo.tar
	$(CONTAINER_CMD) load -i $(FILE)

# --- The graphical teaching mode (README.md).  It has an image of its own, with the
# window libraries that the simulator does not need; the code is mounted, not copied.
GUI_CONTAINER_NAME = spimulator-gui
# The display: X11, and Wayland when its socket is there.  Only the socket is mounted,
# never the whole of XDG_RUNTIME_DIR, which also holds the ssh and gpg agents' sockets.
# realpath follows WSL's link into /mnt/wslg, and is empty when there is no socket; the
# windows then open through X11.
WAYLAND_SOCKET := $(if $(WAYLAND_DISPLAY),$(realpath $(XDG_RUNTIME_DIR)/$(WAYLAND_DISPLAY)))
GUI_DISPLAY_FLAGS = --security-opt label=type:container_runtime_t \
	-e DISPLAY=$(DISPLAY) \
	$(if $(wildcard /tmp/.X11-unix),-v /tmp/.X11-unix:/tmp/.X11-unix) \
	-e XDG_RUNTIME_DIR=/tmp/runtime \
	$(if $(WAYLAND_SOCKET),-e WAYLAND_DISPLAY=wayland-0 -v $(WAYLAND_SOCKET):/tmp/runtime/wayland-0) \
	$(if $(wildcard /dev/dri),--device /dev/dri)
# Cargo's downloads and build, kept on the mount so that only the first run is slow.
GUI_RUN = $(PODMAN_RUN_FLAGS) --rm \
	--entrypoint /bin/bash \
	-v $(CURDIR):/spimulator/:Z \
	-e CARGO_HOME=/spimulator/port/rust/tauri/.container-cargo \
	-e CARGO_TARGET_DIR=/spimulator/port/rust/tauri/.container-target
REQUIRE_GUI_IMAGE = @$(CONTAINER_CMD) image exists $(GUI_CONTAINER_NAME) || \
	{ echo "no '$(GUI_CONTAINER_NAME)' image: run 'make gui-image' first"; exit 2; }

.PHONY: gui-image
gui-image: ## Build the image of the graphical teaching modes
	$(CONTAINER_CMD) build -t $(GUI_CONTAINER_NAME) -f port/gui/Dockerfile .

.PHONY: gui-c
gui-c: ## Open the graphical teaching mode in C (Dear ImGui): make gui-c [PROGRAM='FILE.asm -- ARGUMENTS']
	$(REQUIRE_GUI_IMAGE)
	$(CONTAINER_CMD) run -it $(GUI_RUN) $(GUI_DISPLAY_FLAGS) $(GUI_CONTAINER_NAME) \
		-c 'cd /spimulator && gui/build-window.sh && exec builddir/gui/spimulator-c-gui $(PROGRAM)'

.PHONY: gui-python
gui-python: ## Open the graphical teaching mode in Python (Dear ImGui): make gui-python [PROGRAM='FILE.asm -- ARGUMENTS']
	$(REQUIRE_GUI_IMAGE)
	$(CONTAINER_CMD) run -it $(GUI_RUN) $(GUI_DISPLAY_FLAGS) $(GUI_CONTAINER_NAME) \
		-c 'cd /spimulator && exec port/python/spimulator-python-gui $(PROGRAM)'

.PHONY: gui-rust
gui-rust: ## Open the graphical teaching mode in Rust (Tauri): make gui-rust [PROGRAM='FILE.asm -- ARGUMENTS']
	$(REQUIRE_GUI_IMAGE)
	$(CONTAINER_CMD) run -it $(GUI_RUN) $(GUI_DISPLAY_FLAGS) $(GUI_CONTAINER_NAME) \
		-c 'cd /spimulator && exec cargo run --quiet --release --locked --manifest-path port/rust/tauri/Cargo.toml -- $(PROGRAM)'

.PHONY: gui-check
gui-check: ## Lint the graphical teaching modes and start each on a virtual display
	$(REQUIRE_GUI_IMAGE)
	$(CONTAINER_CMD) run $(GUI_RUN) $(GUI_CONTAINER_NAME) \
		-c 'cd /spimulator && exec bash port/gui/check.sh'

# The browser version, in an image of its own that holds the Emscripten SDK (about 2 GB).
GUI_WEB_CONTAINER_NAME = spimulator-web
GUI_WEB_RUN = $(PODMAN_RUN_FLAGS) --rm --entrypoint /bin/bash -v $(CURDIR):/spimulator/:Z
REQUIRE_GUI_WEB_IMAGE = @$(CONTAINER_CMD) image exists $(GUI_WEB_CONTAINER_NAME) || \
	{ echo "no '$(GUI_WEB_CONTAINER_NAME)' image: run 'make gui-web-image' first"; exit 2; }

.PHONY: gui-web-image
gui-web-image: ## Build the image that compiles the graphical teaching mode for a browser
	$(CONTAINER_CMD) build -t $(GUI_WEB_CONTAINER_NAME) -f gui/web/Dockerfile .

.PHONY: gui-webassembly
gui-webassembly: ## Compile the C graphical teaching mode to WebAssembly, into builddir/web/page
	$(REQUIRE_GUI_WEB_IMAGE)
	$(CONTAINER_CMD) run $(GUI_WEB_RUN) $(GUI_WEB_CONTAINER_NAME) /spimulator/gui/web/build.sh

# The port is published to this machine only.
.PHONY: gui-serve
gui-serve: gui-webassembly ## Compile it, and serve it at http://localhost:8000 to this machine only
	@echo "Open http://localhost:8000 in a browser. Ctrl-C stops the server."
	$(CONTAINER_CMD) run -it $(GUI_WEB_RUN) -p 127.0.0.1:8000:8000 $(GUI_WEB_CONTAINER_NAME) \
		-c 'exec python3 -m http.server -d /spimulator/builddir/web/page 8000'

.PHONY: gui-web-check
gui-web-check: gui-webassembly ## Compile it, compare its session with the others', and step a demo in a headless browser
	$(CONTAINER_CMD) run $(GUI_WEB_RUN) $(GUI_WEB_CONTAINER_NAME) /spimulator/gui/web/check.sh

# Every `make` line in .github/workflows/, run here the way CI runs it, each
# image built without the layer cache, then a PASS/FAIL line per job. Local only:
# no workflow calls it. tools/ci_local.py reads the workflow files each run, so a
# new CI job needs no change here. Run it before asking to merge; CACHED=1 reuses
# the layer cache for a quick rerun. Rule: github.com/billsix/runClaudeInContainer
# tasks/reference/git-workflow-conventions.md.
.PHONY: ci-local
ci-local: ## (local only) Run every CI job's make commands, images built fresh (CACHED=1 reuses the cache)
	python3 tools/ci_local.py $(if $(filter 1,$(CACHED)),--cached)

# Lists each target whose line carries a "## description" comment, such as
# "image: ## Build the image". The pattern matches a target name (letters, digits,
# "_", "-") and a colon, then "## " and the text; awk splits each match at
# ":...## " into the name and the description.
.PHONY: help
help:
	@grep --extended-regexp '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-30s\033[0m %s\n", $$1, $$2}'
