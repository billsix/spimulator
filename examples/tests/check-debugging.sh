#!/bin/bash
# Can a student step an example in a debugger?
#
# Builds one demo of each kind with the command in its own header comment (one
# that defines _start, one that defines my_main), then has the debugger break on
# that function, step a line and print the frame. Fails unless the debugger
# stopped at the breakpoint and then on a later line of the demo's C.
#
# Usage: check-debugging.sh gdb|lldb
# Exit status: 0 pass, 1 fail, 77 skipped (the debugger or gcc is not installed).

debugger="$1"
src="$(cd "$(dirname "$0")/../src" && pwd)"
for tool in "$debugger" gcc; do
    command -v "$tool" > /dev/null || { echo "skipped: no $tool"; exit 77; }
done
work="$(mktemp -d "${TMPDIR:-/tmp}/check-debugging.XXXXXX")"
trap 'rm -rf "$work"' EXIT
cp -r "$src" "$work/src"

status=0
# check <demo directory> <demo> <function to break on>
check() {
    local directory="$1" demo="$2" function="$3" build log lines
    cd "$work/src/$directory" || exit 1
    build="$(sed -n 's/^ \*     \$ \(gcc .*\)$/\1/p' "$demo.c")"
    bash -c "$build" || { echo "FAIL $demo: does not build"; status=1; return; }
    log="$work/$demo.log"
    case "$debugger" in
        gdb)
            timeout 40 gdb -batch -ex "break $function" -ex run -ex next -ex next \
                -ex 'info locals' "./$demo" < /dev/null > "$log" 2>&1
            # gdb prints the number and text of each line it stops on.
            lines="$(grep -E '^[0-9]+[[:space:]]' "$log" | cut -f1 | sort -u | wc -l)"
            grep -q "^Breakpoint 1, " "$log" || lines=0
            ;;
        lldb)
            timeout 40 lldb --batch -o "breakpoint set --name $function" -o run -o next \
                -o next -o 'frame variable' "./$demo" < /dev/null > "$log" 2>&1
            # lldb prints "at <file>:<line>:<column>" for each stop.
            lines="$(grep -oE "frame #0: .* at $demo\.c:[0-9]+" "$log" | grep -oE '[0-9]+$' | sort -u | wc -l)"
            grep -q "stop reason = breakpoint" "$log" || lines=0
            ;;
        *)
            echo "usage: check-debugging.sh gdb|lldb" >&2
            exit 2
            ;;
    esac
    if [ "$lines" -ge 2 ]; then
        echo "PASS $debugger $demo: stopped in $function and stepped"
    else
        echo "FAIL $debugger $demo: did not stop in $function and step"
        sed 's/^/    /' "$log"
        status=1
    fi
}

check intro/helloworld helloworld _start
check "$(cd "$src" && dirname "$(find . -name fibonacci.c | head -1)")" fibonacci my_main
exit $status
