#!/usr/bin/env bash
#
# build-musl-deps.sh -- build the vendored musl, and the vendored ncurses and libedit
# against it, as static libraries, for `spimulator` (tasks/reference/static-musl-binary.md).
#
# Usage: build-musl-deps.sh <deps directory> <install prefix>
#
# Needs clang, gcc, and the build host's tic, infocmp and terminfo entries (ncurses,
# ncurses-base) for ncurses's built-in fallbacks. Each source tree is copied to a
# scratch directory and built there, so the vendored tree is never written to; no
# network. The prefix gets lib/libc.a, lib/libncurses.a, lib/libedit.a, their headers,
# and musl's musl-gcc and musl-clang compiler wrappers.
#
# All three are built with -g -O0, so that a debugger can step through them, and their
# debug information names the sources by the path they have in the development
# container, SOURCES_IN_CONTAINER, not by the scratch directory.
set -euo pipefail
shopt -s inherit_errexit

# Terminal descriptions compiled into ncurses, used when the machine running the
# static binary has no terminfo entry for $TERM (a minimal container or rescue
# system). Each one must be in the build host's terminfo database.
readonly FALLBACK_TERMINALS=linux,vt100,vt220,xterm,xterm-256color,screen,screen-256color,tmux,tmux-256color

# Where ncurses looks for the terminfo database at run time: the usual places on
# Linux distributions, since the build prefix does not exist on the target.
readonly TERMINFO_DIRS=/etc/terminfo:/lib/terminfo:/usr/share/terminfo:/usr/lib/terminfo

# Where `make shell` has deps/.
readonly SOURCES_IN_CONTAINER=/spimulator/deps

main() {
    if (($# != 2)); then
        echo "usage: $0 <deps directory> <install prefix>" >&2
        exit 2
    fi
    local -r deps_dir="$(cd "$1" && pwd)"
    local -r prefix="$2"
    local -r jobs="$(nproc)"
    local scratch
    scratch="$(mktemp -d)"
    readonly scratch
    # Expanded now: the local is gone by the time the EXIT trap runs.
    # shellcheck disable=SC2064
    trap "rm -rf -- '$scratch'" EXIT

    local -r debug_flags="-g -O0 -ffile-prefix-map=$scratch=$SOURCES_IN_CONTAINER"

    cp -a "$deps_dir/musl" "$scratch/musl"
    cp -a "$deps_dir/ncurses" "$scratch/ncurses"
    cp -a "$deps_dir/libedit" "$scratch/libedit"

    # musl: the static library only. spimulator itself is compiled by clang with
    # --sysroot (meson.build); the two libraries below, by the musl-gcc wrapper.
    (
        cd "$scratch/musl"
        ./configure CC=clang CFLAGS="$debug_flags" --prefix="$prefix" \
            --disable-shared --enable-wrapper=all
        make -j"$jobs"
        make install
    )

    # ncurses: the narrow-character static library only (libedit needs the
    # termcap functions, nothing wide), no programs, tests, C++, Ada or manual
    # pages, and no terminfo database installed into the prefix. The headers go
    # straight into include/ (--enable-overwrite), where libedit's configure
    # looks for curses.h and termcap.h.
    local -a ncurses_configure=(
        ./configure
        CC="$prefix/bin/musl-gcc"
        CFLAGS="$debug_flags"
        --prefix="$prefix"
        --without-shared
        --with-normal
        --without-debug
        --without-cxx
        --without-cxx-binding
        --without-ada
        --without-progs
        --without-tests
        --without-manpages
        --disable-widec
        --enable-overwrite
        --disable-db-install
        --with-default-terminfo-dir=/usr/share/terminfo
        --with-terminfo-dirs="$TERMINFO_DIRS"
        --with-fallbacks="$FALLBACK_TERMINALS"
        --with-tic-path="$(command -v tic)"
        --with-infocmp-path="$(command -v infocmp)"
    )
    (
        cd "$scratch/ncurses"
        "${ncurses_configure[@]}"
        make -j"$jobs"
        make install
    )

    # libedit's release tarball is an automake tree: give the generated files
    # newer times than their sources, in generation order, so make does not try
    # to run aclocal/automake/autoconf (a git checkout or a COPY leaves the
    # times in no particular order). libedit refuses to build unless
    # __STDC_ISO_10646__ says wchar_t holds Unicode code points; musl's
    # stdc-predef.h defines it, but gcc includes that header on its own only
    # for glibc, so it is included by hand.
    local -a libedit_configure=(
        ./configure
        CC="$prefix/bin/musl-gcc"
        CFLAGS="$debug_flags"
        CPPFLAGS="-include stdc-predef.h -I$prefix/include"
        LDFLAGS="-L$prefix/lib"
        --prefix="$prefix"
        --disable-shared
        --enable-static
        --disable-examples
    )
    (
        cd "$scratch/libedit"
        touch aclocal.m4
        sleep 1
        touch configure config.h.in
        sleep 1
        find . -name Makefile.in -exec touch {} +
        "${libedit_configure[@]}"
        make -j"$jobs"
        make install
    )
}

main "$@"
