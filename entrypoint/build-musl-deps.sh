#!/usr/bin/env bash
#
# build-musl-deps.sh -- build the vendored ncurses and libedit (deps/) as static
# libraries against musl, for the static `spimulator` (tasks/reference/static-musl-binary.md).
#
# Usage: build-musl-deps.sh <deps directory> <install prefix>
#
# Needs musl-gcc (Fedora: musl-gcc, musl-devel, musl-libc-static) and the build
# host's terminfo entries (ncurses-base) for ncurses's built-in fallbacks. Each
# source tree is copied to a scratch directory and built there, so the vendored
# tree is never written to; no network. The prefix gets lib/libncurses.a,
# lib/libedit.a, their headers and their pkg-config files.
set -euo pipefail
shopt -s inherit_errexit

# Terminal descriptions compiled into ncurses, used when the machine running the
# static binary has no terminfo entry for $TERM (a minimal container or rescue
# system). Each one must be in the build host's terminfo database.
readonly FALLBACK_TERMINALS=linux,vt100,vt220,xterm,xterm-256color,screen,screen-256color,tmux,tmux-256color

# Where ncurses looks for the terminfo database at run time: the usual places on
# Linux distributions, since the build prefix does not exist on the target.
readonly TERMINFO_DIRS=/etc/terminfo:/lib/terminfo:/usr/share/terminfo:/usr/lib/terminfo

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

    cp -a "$deps_dir/ncurses" "$scratch/ncurses"
    cp -a "$deps_dir/libedit" "$scratch/libedit"

    # ncurses: the narrow-character static library only (libedit needs the
    # termcap functions, nothing wide), no programs, tests, C++, Ada or manual
    # pages, and no terminfo database installed into the prefix. The headers go
    # straight into include/ (--enable-overwrite), where libedit's configure
    # looks for curses.h and termcap.h.
    local -a ncurses_configure=(
        ./configure
        CC=musl-gcc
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
        --enable-pc-files
        --with-pkg-config-libdir="$prefix/lib/pkgconfig"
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
        CC=musl-gcc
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
