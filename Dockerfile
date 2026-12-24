FROM registry.fedoraproject.org/fedora:45

# Build + install locations.  Override at build time with
# `--build-arg SPIM_BUILD_DIR=...` or `--build-arg SPIM_PREFIX=...`.
# `ENV` (not `ARG`) so subsequent RUN layers see them via $VAR
# expansion without re-declaring.
ENV SPIM_SRC_DIR=/spimulator
ENV SPIM_BUILD_DIR=/spimulator/builddir
ENV SPIM_PREFIX=/usr/local


COPY entrypoint/dotfiles/ /root/
COPY entrypoint/buildDebug.sh /usr/local/bin
COPY entrypoint/format.sh /usr/local/bin
COPY entrypoint/lint.sh /usr/local/bin
COPY entrypoint/shell.sh /usr/local/bin

# System-package installation lives in per-group scripts (entrypoint/0N-install-*.sh),
# host-runnable with no container runtime; the scripts take no options -- WHICH optional
# groups run is decided by the ARG `if` blocks below. base is always installed;
# emacs/docs/tree-sitter are flag-gated. The dnf cache mount, tsflags `sed`, and keepcache
# stay in the Dockerfile (build plumbing); config (the tree-sitter grammar build) stays
# too. 01-install-base.sh does `dnf upgrade` + the base install. Emacs packages are never
# installed here: `make shell` mounts the vendored elpa/ and init.el byte-compiles it on
# Emacs's first start.




# Each ARG is declared just before the first layer that reads it: a build-arg's
# value is part of every later layer's cache key, so declaring it earlier would
# re-run every slow layer below when it changes.
ARG USE_EMACS=0
# Base packages, then (USE_EMACS) Emacs; see entrypoint/01-install-base.sh and
# 02-install-emacs.sh.  Chained with && so a failed install fails this layer.
RUN --mount=type=bind,source=entrypoint/01-install-base.sh,target=/usr/local/bin/01-install-base.sh \
    --mount=type=bind,source=entrypoint/02-install-emacs.sh,target=/usr/local/bin/02-install-emacs.sh \
    --mount=type=cache,target=/var/cache/libdnf5 \
    --mount=type=cache,target=/var/lib/dnf \
    echo "keepcache=True" >> /etc/dnf/dnf.conf && \
    sed -i -e "s@tsflags=nodocs@#tsflags=nodocs@g" /etc/dnf/dnf.conf && \
    /usr/local/bin/01-install-base.sh && \
    if [ "$USE_EMACS" = "1" ]; then \
      /usr/local/bin/02-install-emacs.sh ; \
    fi

# Install the toolchain to build the PGU book (the MIPS-on-spim port
# under pgu/) into HTML/PDF/EPUB?  Adds Sphinx + furo + a full TeX
# Live (~hundreds of MB).  Off for a bare `podman build`; the Makefile
# passes BUILD_DOCS=1 unless MINIMAL_IMAGE=1.  The book itself is built
# at runtime by the `docs`/`html`/`pdf`/`epub` Makefile targets, which
# mount the repo and run sphinx-build inside this image — nothing is
# built during `docker build`.
ARG BUILD_DOCS=0

# PGU book toolchain (gated by BUILD_DOCS).  Mirrors the deps in
# pgu/Dockerfile: Sphinx + the furo theme for HTML/EPUB, latexmk +
# TeX Live for PDF, inkscape to rasterize the book's SVG figures,
# aspell for the docs spellcheck target, pandoc as a doc converter.
RUN --mount=type=bind,source=entrypoint/03-install-docs.sh,target=/usr/local/bin/03-install-docs.sh \
    --mount=type=cache,target=/var/cache/libdnf5 \
    --mount=type=cache,target=/var/lib/dnf \
    if [ "$BUILD_DOCS" = "1" ]; then \
      /usr/local/bin/03-install-docs.sh ; \
    fi ;

# The engine ports' toolchains (Python, GHC, Rust): always installed, because
# the ports are part of the test gate; see entrypoint/05-install-ports.sh.
RUN --mount=type=bind,source=entrypoint/05-install-ports.sh,target=/usr/local/bin/05-install-ports.sh \
    --mount=type=cache,target=/var/cache/libdnf5 \
    --mount=type=cache,target=/var/lib/dnf \
    /usr/local/bin/05-install-ports.sh

# mdformat, the Markdown formatter `make format` runs (entrypoint/format-markdown.sh), in its own
# pinned venv: github.com/billsix/runClaudeInContainer tasks/reference/soft-line-length.md.
RUN --mount=type=bind,source=entrypoint/install-mdformat.sh,target=/usr/local/bin/install-mdformat.sh \
    --mount=type=bind,source=entrypoint/mdformat-requirements.txt,target=/usr/local/bin/mdformat-requirements.txt \
    /usr/local/bin/install-mdformat.sh

# The static musl build's toolchain and libraries (tasks/reference/static-musl-binary.md):
# musl (entrypoint/06-install-musl.sh), then the vendored ncurses and libedit under deps/
# built as static libraries against it into MUSL_DEPS_PREFIX, offline, from the vendored
# tree (bind-mounted, so only the built libraries stay in the image). Before the engine
# sources are copied, so an engine edit does not rebuild them.
RUN --mount=type=bind,source=entrypoint/06-install-musl.sh,target=/usr/local/bin/06-install-musl.sh \
    --mount=type=cache,target=/var/cache/libdnf5 \
    --mount=type=cache,target=/var/lib/dnf \
    /usr/local/bin/06-install-musl.sh
ENV MUSL_DEPS_PREFIX=/opt/musl-deps
RUN --mount=type=bind,source=entrypoint/build-musl-deps.sh,target=/usr/local/bin/build-musl-deps.sh \
    --mount=type=bind,source=deps,target=/tmp/musl-deps-src \
    /usr/local/bin/build-musl-deps.sh /tmp/musl-deps-src ${MUSL_DEPS_PREFIX}

COPY helloworld.s meson.build meson_options.txt ${SPIM_SRC_DIR}/
COPY src/             ${SPIM_SRC_DIR}/src
COPY include/         ${SPIM_SRC_DIR}/include
COPY gui/             ${SPIM_SRC_DIR}/gui
COPY tests/           ${SPIM_SRC_DIR}/tests
COPY Documentation/   ${SPIM_SRC_DIR}/Documentation
# Examples curriculum — paired C + MIPS-asm teaching demos.
# Built and tested as part of the unified meson setup below
# (the `meson test` step runs the 'examples' suite alongside
# spim's 'regression' suite).
COPY examples/        ${SPIM_SRC_DIR}/examples
# The pgu programs the port comparison (port/harness/compare_all_programs.py)
# runs: the MIPS port's .asm and the upstream x86 .s (which exercise the
# assemblers' error paths).  Only the sources; the book is built at run time.
COPY pgu/src/         ${SPIM_SRC_DIR}/pgu/src/
COPY pgu/upstreamSource/*.s ${SPIM_SRC_DIR}/pgu/upstreamSource/
# The book's pages, for the test that their listings name regions of the code
# (tools/check_sphinx_regions.py).
COPY pgu/docs/source/*.rst ${SPIM_SRC_DIR}/pgu/docs/source/
COPY pgu/upstreamSource/translations/zh/*.s ${SPIM_SRC_DIR}/pgu/upstreamSource/translations/zh/
# Repo tools the test suite runs: the examples suite's documented-commands
# test is tools/check_example_commands.py.
COPY tools/           ${SPIM_SRC_DIR}/tools
# The engine ports and their comparison harness (port/meson.build registers
# their tests in the same meson test run).
COPY port/            ${SPIM_SRC_DIR}/port

# Preprocessing stage: every opcode table is generated from include/opcodes.tsv
# and include/opcode-types.tsv by tools/gen_opcodes.py, and the generated files
# are committed.  Regenerate them here and compare with what was copied in: a
# committed file that is out of date fails the build, with a diff.  Developers
# regenerate with `make generate` and commit the result.  The C output is
# formatted with the repo's .clang-format, so it is copied first.
COPY .clang-format ${SPIM_SRC_DIR}/
# The grammar's keyword lists are generated too; the rest of tree-sitter/ is
# copied later, so a grammar edit does not rebuild the engine layers.
COPY tree-sitter/scripts/keyword-lists.js ${SPIM_SRC_DIR}/tree-sitter/scripts/keyword-lists.js
RUN cd ${SPIM_SRC_DIR} && python3 tools/gen_opcodes.py --check

# Build from source.  --prefix sets the install root explicitly; meson's
# default on Unix is also /usr/local, but spelling it out keeps the
# Dockerfile self-documenting.
RUN cd ${SPIM_SRC_DIR} && \
    CC=clang meson setup ${SPIM_BUILD_DIR} \
        --buildtype=debug \
        --prefix=${SPIM_PREFIX} \
        -Dwarning_level=3 \
        -Dline_editing=enabled && \
    meson compile -C ${SPIM_BUILD_DIR} && \
    meson install -C ${SPIM_BUILD_DIR} && \
    ln -s ${SPIM_BUILD_DIR}/compile_commands.json ${SPIM_SRC_DIR}/compile_commands.json

# Build the compiled engine ports (Haskell with ghc, Rust with cargo, offline),
# and the SpimC compiler in Haskell,
# here, before the tests.  Their launchers build on first use, but a test must
# not pay for that: the regression cases that run under `timeout 10` would then
# time the compiler and fail on a slow or loaded machine.  The launchers keep
# their lazy build for `make shell` edits.  The `meson test` layer below checks
# that these binaries are present and current (port/check-binaries-fresh.sh).
RUN cd ${SPIM_SRC_DIR} && \
    port/haskell/build.sh && \
    port/spimcc-haskell/build.sh && \
    cargo build --release --offline --quiet --manifest-path port/rust/Cargo.toml

# Put the ports on the PATH beside the C engine (spimulator-python,
# spimulator-rust, spimulator-haskell, the commands the examples' headers
# show), and fail unless each runs helloworld.s as the C engine does.
RUN ${SPIM_SRC_DIR}/port/install.sh ${SPIM_PREFIX}

# Execute the full test suite via `meson test`.  Fails the image
# build if any test fails.  Two suites run here:
#   - 'regression' (spim itself): inventory in meson.build under
#     `regression_tests`; driven by tests/run-test.sh.
#   - 'examples' (curriculum demos): inventory in
#     examples/src/meson.build under `lib_demo_tests`; driven by
#     examples/tests/run-demo.sh.  Each demo runs BOTH the C
#     binary AND the spim-asm version, diffs both stdouts against
#     the pinned `<demo>.expected` golden, and (for exit-demo and
#     atexit-demo) verifies the host shell exit status matches
#     `<demo>.expected-status`.  Any drift on either side fails
#     the build.
# First, port/check-binaries-fresh.sh fails the build if the port-build layer
# above did not leave current port binaries, so no test triggers a compile.
RUN ${SPIM_SRC_DIR}/port/check-binaries-fresh.sh && \
    meson test -C ${SPIM_BUILD_DIR} --print-errorlogs

# Software-ALU gate, always on: build spim a second time with every integer
# instruction running on the bit-level ALU (src/alu.c; meson
# -Dsoftware_alu=true, off in the build above) and run the regression suite
# and the ALU's unit test (suite 'alu', tests/alu-check.c: the hand-written
# edge cases and the comparison with C arithmetic) against it, so that build
# cannot rot while the default one is green, and a wrong ALU result fails the
# image.  Only the `spimulator` and `alu-check` targets.
RUN CC=clang meson setup /tmp/software-alu ${SPIM_SRC_DIR} --buildtype=debug \
        -Dwarning_level=3 -Dsoftware_alu=true && \
    meson compile -C /tmp/software-alu spimulator alu-check && \
    meson test -C /tmp/software-alu --no-rebuild --suite regression --suite alu --print-errorlogs && \
    rm -rf /tmp/software-alu

# Static musl build, always on: build spimulator a second time with musl-gcc, linked
# statically against musl and the libedit and ncurses built above, so the one file runs
# on any x86-64 Linux with line editing (tasks/reference/static-musl-binary.md). The
# regression suite runs against it, and the build fails unless the result is a static
# executable (no INTERP program header, which names the dynamic loader). Installed stripped as spimulator-static; `make static` copies it out.
# -Dcore_werror=false: the clang build above is the warning gate, and gcc warns where
# clang does not (-Wshadow on a parameter named after its typedef, and -Wsign-conversion
# inside musl's FD_SET macro). include/compat supplies <stdbit.h>, which musl lacks.
RUN PKG_CONFIG_PATH=${MUSL_DEPS_PREFIX}/lib/pkgconfig CC=musl-gcc \
        meson setup /tmp/static ${SPIM_SRC_DIR} --buildtype=release \
        -Dwarning_level=3 -Dline_editing=enabled -Dcore_werror=false \
        -Dprefer_static=true -Dc_link_args=-static && \
    meson compile -C /tmp/static spimulator && \
    ! readelf --program-headers /tmp/static/spimulator | grep -q INTERP && \
    meson test -C /tmp/static --no-rebuild --suite regression --print-errorlogs && \
    install -s -m 0755 /tmp/static/spimulator ${SPIM_PREFIX}/bin/spimulator-static && \
    rm -rf /tmp/static

# Run the sanitizer gate at image-build time?  Builds spim a second/third
# time under UndefinedBehaviorSanitizer (trap mode) and AddressSanitizer and
# runs the regression suite under each, FAILING the image if any UB or memory
# error fires (the same way the plain `meson test` step gates the build).
# Catches integer-UB / memory-safety regressions before they ship.  Off by
# default for a bare `podman build` (a second/third instrumented compile of
# src/ costs build time); `make image` turns it on.  See
# tasks/archive/2026/06/16/ubsan-sweep.md for the primer + rationale.
ARG RUN_SANITIZERS=0

# Sanitizer gate (opt-in via RUN_SANITIZERS=1; `make image` sets it).  Build
# spim — and ONLY spim (the `spimulator` target; the -nostdlib example demos
# must not be sanitized) — under UBSan-trap and ASan, and run the regression
# suite under each with --no-rebuild.  A surviving UB traps (SIGILL); a memory
# error aborts; either fails the image.  Scoped to src/; see the UBSan-sweep
# task doc for why diagnostic UBSan under-reports and trap mode is the gate.
# ASan leak detection is defaulted off in spim.c (__asan_default_options) — the
# gate is for corruption, not spim's intentional exit-time leaks.
RUN if [ "$RUN_SANITIZERS" = "1" ]; then \
      set -e; \
      echo '== UBSan (trap) gate =='; \
      CC=clang meson setup /tmp/san-ubsan ${SPIM_SRC_DIR} --buildtype=debug \
          -Dwarning_level=3 \
          -Dc_args='-fsanitize=undefined -fsanitize-trap=undefined' \
          -Dc_link_args='-fsanitize=undefined -fsanitize-trap=undefined'; \
      meson compile -C /tmp/san-ubsan spimulator; \
      meson test -C /tmp/san-ubsan --no-rebuild --suite regression --print-errorlogs; \
      echo '== ASan gate =='; \
      CC=clang meson setup /tmp/san-asan ${SPIM_SRC_DIR} --buildtype=debug \
          -Dwarning_level=3 -Db_sanitize=address; \
      meson compile -C /tmp/san-asan spimulator; \
      meson test -C /tmp/san-asan --no-rebuild --suite regression --print-errorlogs; \
      rm -rf /tmp/san-ubsan /tmp/san-asan; \
    fi

# Materialize the native teaching artifacts beside each C demo:
# <demo>.s (the compiler's translation of the C to this host's
# native arch, next to the hand-written MIPS <demo>.asm) and a
# linked, runnable native executable in examples/src/bin/.  Lets a
# student read all three vocabularies and run the result, the same
# /pgu-style flow.  This is the *native* path; the MIPS binaries
# that run under spim + their golden tests are owned by the meson
# build above.  CC=clang to match the rest of the image.
# See tasks/archive/2026/05/24/PLAN-asm-listings-makefile.md.
#
# `debug` additionally builds bin-debug/<demo> with -g (frame pointer
# kept, DWARF emitted) so a student can `gdb bin-debug/<demo>`, break
# on my_main (_start in a demo that defines its own) and step the C.  A
# `make shell` mounts the checkout over these, so shell.sh builds them
# there again.  See examples/READING-ORDER.md, "Stepping the C in a
# debugger".
RUN make -C ${SPIM_SRC_DIR}/examples/src CC=clang all debug

# Build the editor-integration tree-sitter grammar?  Adds Node.js +
# tree-sitter-cli (~90 MB) to the image but doesn't change spim itself.
# Off by default since most spim users don't need it.
ARG BUILD_TREE_SITTER=0

# Optional: build and test the editor-integration tree-sitter grammar.
# Gated by --build-arg BUILD_TREE_SITTER=1 because Node + tree-sitter-cli
# add ~90 MB and aren't needed to build spim itself.
#
# When BUILD_TREE_SITTER=1 AND USE_EMACS=1, the grammar is additionally
# compiled to a shared library and dropped into Emacs's tree-sitter
# load path, so M-x mips-spim-ts-mode (auto-bound to .s/.asm/.mips)
# just works inside the container.
COPY tree-sitter/ ${SPIM_SRC_DIR}/tree-sitter
RUN --mount=type=bind,source=entrypoint/04-install-tree-sitter.sh,target=/usr/local/bin/04-install-tree-sitter.sh \
    --mount=type=cache,target=/var/cache/libdnf5 \
    --mount=type=cache,target=/var/lib/dnf \
    --mount=type=cache,target=/root/.npm \
    if [ "$BUILD_TREE_SITTER" = "1" ]; then \
      /usr/local/bin/04-install-tree-sitter.sh && \
      cd ${SPIM_SRC_DIR}/tree-sitter && \
      npm install && \
      make && \
      if [ "$USE_EMACS" = "1" ]; then \
        mkdir -p /root/.emacs.d/tree-sitter && \
        cc -O2 -fPIC -shared -I src src/parser.c \
           -o /root/.emacs.d/tree-sitter/libtree-sitter-mips_spim.so ; \
      fi ; \
    fi


COPY .clang-tidy   ${SPIM_SRC_DIR}/

RUN echo 'exit() {' >> ~/.bashrc && \
    echo '    echo "Formatting on shell exit"' >> ~/.bashrc && \
    echo '    format.sh' >> ~/.bashrc && \
    echo '    lint.sh' >> ~/.bashrc && \
    echo '    builtin exit "$@"' >> ~/.bashrc && \
    echo '}' >> ~/.bashrc && \
    echo "PS1='\[\e[36m\]┌─(\t) \[\e[32m\]\u@\h:\w\n\[\e[36m\]└─λ \[\e[0m\]'" >> ~/.bashrc
