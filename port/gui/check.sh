#!/usr/bin/env bash
#
# Check the three graphical teaching modes: their linters, and that each one opens,
# loads a demo, steps it and follows a link to memory, and that the Dear ImGui ones follow
# the desktop's scale.
# `make gui-check` runs this in the spimulator-gui image.
# The parts with no window are checked with the engine ports (port/meson.build).
#
# Every step runs, and the script fails if any of them failed.
cd "$(dirname "$(readlink -f "$0")")/../.." || exit 1
status=0
gui=port/rust/tauri

gui/build-window.sh || status=1

cargo fmt --check --manifest-path $gui/Cargo.toml || status=1
cargo clippy --quiet --release --locked --all-targets --manifest-path $gui/Cargo.toml -- \
    -D warnings || status=1
cargo test --quiet --release --locked --manifest-path $gui/Cargo.toml || status=1
cargo build --quiet --release --locked --manifest-path $gui/Cargo.toml || status=1
(cd $gui/frontend && deno check --no-lock text.js main.js explain.js && deno lint && deno fmt --check) ||
    status=1

PYTHONPATH=port/python /venv/bin/python -c '
import doctest, sys
from spimulator_gui import app
sys.exit(doctest.testmod(app).failed)' || status=1

# A display of our own, so that no window opens on a real one.  GLFW and GTK would find
# a Wayland socket in the runtime directory by themselves.
runtime="$(mktemp -d)"
export XDG_RUNTIME_DIR="$runtime" DISPLAY=:97 GDK_BACKEND=x11
unset WAYLAND_DISPLAY
Xvfb :97 -screen 0 1440x900x24 >/dev/null 2>&1 &
display=$!
pictures="${GUI_CHECK_PICTURES:-$runtime}"

# slow_click X Y: ImGui sees a click only if the button is down for a whole frame.
slow_click() {
    xdotool mousemove "$1" "$2" sleep 0.3 mousedown 1 sleep 0.2 mouseup 1 sleep 0.3
}

# is_marked PICTURE AREA: the color that lights up what a link led to is in that area.
is_marked() {
    magick "$1" -crop "$2" -format %c histogram:info: | grep -qi '#6b2975'
}

# opens NAME X Y COMMAND...: the window appears, pressing its Step button changes what it
# shows, the value of pc, which is at X Y, leads to its instruction in the middle of the
# memory and its line in the middle of the program, and it is still running after that.
opens() {
    local name=$1 pc_x=$2 pc_y=$3 changed process waited=0
    shift 3
    "$@" 2>"$runtime/$name.log" &
    process=$!
    until xdotool search --name '^spimulator' >/dev/null 2>&1 || [ $waited -ge 60 ]; do
        sleep 1
        waited=$((waited + 1))
    done
    sleep 4
    import -window root "$pictures/$name-1.png"
    # The Step button is in the same place in all three.
    for _ in 1 2 3; do slow_click 30 68; done
    sleep 2
    import -window root "$pictures/$name-2.png"
    slow_click "$pc_x" "$pc_y"
    import -window root "$pictures/$name-3.png"
    changed="$(compare -metric AE "$pictures/$name-1.png" "$pictures/$name-2.png" null: 2>&1)"
    if ! kill -0 $process 2>/dev/null; then
        echo "$name: it stopped:"
        tail -5 "$runtime/$name.log"
        status=1
    elif [ "${changed%% *}" = 0 ]; then
        echo "$name: stepping changed nothing on the screen"
        status=1
    elif ! is_marked "$pictures/$name-3.png" 330x50+1060+645; then
        echo "$name: the link to memory did not put its address in the middle"
        status=1
    elif ! is_marked "$pictures/$name-3.png" 600x70+20+350; then
        echo "$name: the link to memory did not put its line in the middle of the program"
        status=1
    else
        echo "$name: opened, stepped and followed a link"
    fi
    kill $process 2>/dev/null
    wait $process 2>/dev/null
}

opens c 960 737 builddir/gui/spimulator-c-gui
opens python 960 737 port/python/spimulator-python-gui
opens rust 978 745 "$CARGO_TARGET_DIR/release/spimulator-rust-gui"

kill $display
wait $display 2>/dev/null

# distinct DISPLAY NAME PROGRAM COMMAND...: no two widgets of a frame have the same ID, in
# any of the first steps of the demo PROGRAM, with every part open and the assembler's
# listing shown.  Fails otherwise.  Each has a display, so that they can run side by side.
distinct() {
    local name=$2 program=$3 log="$runtime/ids$1.log" screen process result=0
    export DISPLAY="$1"
    shift 3
    Xvfb "$DISPLAY" -screen 0 1440x900x24 >/dev/null 2>&1 &
    screen=$!
    sleep 1
    # What converts the argument is loaded first; a program without one ignores both.
    env SPIMULATOR_GUI_CHECK_IDS=1 "$@" examples/src/string-to-int.asm \
        "examples/src/$program.asm" -- 5 2>"$log" &
    process=$!
    sleep 6
    # View, What the assembler did, Listing.
    slow_click 168 12
    slow_click 240 80
    slow_click 354 118
    xdotool key --repeat 80 --delay 60 F10
    if ! kill -0 $process 2>/dev/null; then
        echo "$name: it stopped in $program:"
        tail -5 "$log"
        result=1
    elif grep '^Two widgets' "$log"; then
        echo "$name: widgets share an ID in $program"
        result=1
    else
        echo "$name: every widget has its own ID in $program"
    fi
    kill $process $screen 2>/dev/null
    wait $process $screen 2>/dev/null
    return $result
}

watched=()
number=90
for program in intro/print1through10/print1through10 recursion/fibonacci/fibonacci; do
    distinct ":$number" c "$program" builddir/gui/spimulator-c-gui &
    watched+=($!)
    PYTHONPATH=port/python distinct ":$((number + 1))" python "$program" \
        /venv/bin/python port/gui/check_ids.py &
    watched+=($!)
    number=$((number + 2))
done
for process in "${watched[@]}"; do
    wait "$process" || status=1
done

# Follow the desktop's scale: on a desktop set to 160 DPI the window asks for 1440x900 of
# a Wayland desktop's units, and for 5/3 of that in an X11 desktop's pixels.
# sized NAME DESKTOP EXPECTED FOUND
sized() {
    if [ "$4" = "$3" ]; then
        echo "$1: the right size on a fine $2 display"
    else
        echo "$1: $4 on a fine $2 display, not $3"
        status=1
    fi
}

# -noreset: otherwise the setting is lost when xrdb disconnects.
Xvfb :96 -screen 0 2560x1600x24 -noreset >/dev/null 2>&1 &
display=$!
sleep 1
echo "Xft.dpi: 160" | DISPLAY=:96 xrdb -nocpp -merge -
# A container refuses the file capability on Fedora's sway; a copy has none.
cp /usr/bin/sway "$runtime/sway"
printf 'output HEADLESS-1 mode 2560x1600 scale 1.6666\nfor_window [title=".*"] floating enable\n' \
    >"$runtime/sway.conf"
env -u DISPLAY WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
    SWAYSOCK="$runtime/sway.sock" "$runtime/sway" -c "$runtime/sway.conf" >"$runtime/sway.log" 2>&1 &
desktop=$!
sleep 3
wayland="$(basename "$(find "$runtime" -name 'wayland-?' | head -1)")"

# fits NAME COMMAND...: the window has the right size on both desktops.
fits() {
    local name=$1 process found
    shift
    DISPLAY=:96 "$@" 2>"$runtime/$name-x11.log" &
    process=$!
    sleep 5
    # xdotool prints "  Geometry: 2400x1500".
    found="$(DISPLAY=:96 xdotool search --name '^spimulator' getwindowgeometry | sed -n 's/.*Geometry: //p' | tail -1)"
    sized "$name" X11 2400x1500 "$found"
    kill $process 2>/dev/null
    wait $process 2>/dev/null
    env -u DISPLAY WAYLAND_DISPLAY="$wayland" PYOPENGL_PLATFORM=egl "$@" 2>"$runtime/$name-wayland.log" &
    process=$!
    sleep 5
    found="$(SWAYSOCK="$runtime/sway.sock" swaymsg -t get_tree | /venv/bin/python -c '
import json, sys
def windows(node):
    if (node.get("name") or "").startswith("spimulator") and node.get("pid"):
        yield node["geometry"]
    for child in node["nodes"] + node["floating_nodes"]:
        yield from windows(child)
for size in windows(json.load(sys.stdin)):
    print(size["width"], size["height"], sep="x")')"
    sized "$name" Wayland 1440x900 "$found"
    kill $process 2>/dev/null
    wait $process 2>/dev/null
}

fits c builddir/gui/spimulator-c-gui
fits python port/python/spimulator-python-gui

kill $display $desktop
wait $display $desktop 2>/dev/null
rm -r "$runtime"
exit $status
