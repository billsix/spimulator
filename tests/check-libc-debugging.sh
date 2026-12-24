#!/bin/bash
# Can a debugger go from spimulator into the libraries it is linked with?
#
# Breaks in musl's fopen, which spimulator calls to open a program, steps, and
# prints the backtrace; then lists a function of libedit and one of ncurses.
# Fails unless the backtrace goes from fopen.c to a file of src/ and each listing
# shows C.  The debugger finds the libraries' sources under deps/ at the path their
# debug information names (entrypoint/build-musl-deps.sh).
#
# Usage: check-libc-debugging.sh gdb|lldb SPIMULATOR PROGRAM
# Exit status: 0 pass, 1 fail, 77 skipped (the debugger is not installed).

debugger="$1"
spimulator="$2"
program="$3"
command -v "$debugger" > /dev/null || { echo "skipped: no $debugger"; exit 77; }

case "$debugger" in
    gdb)
        log="$(timeout 100 gdb -batch -ex 'break fopen' -ex run -ex next -ex next -ex list \
            -ex backtrace -ex 'list el_init' -ex 'list tgetent' \
            --args "$spimulator" -f "$program" < /dev/null 2>&1)"
        ;;
    lldb)
        log="$(timeout 100 lldb --batch -o 'breakpoint set --name fopen' -o run -o next \
            -o next -o 'source list' -o 'thread backtrace' \
            -o 'source list --name el_init' -o 'source list --name tgetent' \
            -- "$spimulator" -f "$program" < /dev/null 2>&1)"
        ;;
    *)
        echo "usage: check-libc-debugging.sh gdb|lldb SPIMULATOR PROGRAM" >&2
        exit 2
        ;;
esac

status=0
# expect <what it shows> <text the debugger must have printed>
expect() {
    if grep -qF -- "$2" <<< "$log"; then
        echo "PASS $debugger: $1"
    else
        echo "FAIL $debugger: $1 (no '$2')"
        status=1
    fi
}
expect "stops in musl" 'fopen.c:'
expect "shows musl's source" '__fmodeflags(mode)'
expect "comes from src/" 'spim-utils.c:'
expect "shows libedit's source" 'el_init(const char *prog'
expect "shows ncurses's source" 'tgetent('
[ "$status" -eq 0 ] || sed 's/^/    /' <<< "$log"
exit "$status"
