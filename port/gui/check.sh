#!/usr/bin/env bash
#
# Check the three graphical teaching modes: their linters, and that each one opens,
# loads a demo and steps it, and that the Dear ImGui ones follow the desktop's scale.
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

# opens NAME COMMAND...: the window appears, pressing its Step button changes what it
# shows, and it is still running after that.
opens() {
    local name=$1 changed process waited=0
    shift
    "$@" 2>"$runtime/$name.log" &
    process=$!
    until xdotool search --name '^spimulator' >/dev/null 2>&1 || [ $waited -ge 60 ]; do
        sleep 1
        waited=$((waited + 1))
    done
    sleep 4
    import -window root "$pictures/$name-1.png"
    # The Step button is in the same place in all three.  Slowly: ImGui sees a click only if
    # the button is down for a whole frame.
    for _ in 1 2 3; do
        xdotool mousemove 30 68 sleep 0.3 mousedown 1 sleep 0.2 mouseup 1 sleep 0.3
    done
    sleep 2
    import -window root "$pictures/$name-2.png"
    changed="$(compare -metric AE "$pictures/$name-1.png" "$pictures/$name-2.png" null: 2>&1)"
    if ! kill -0 $process 2>/dev/null; then
        echo "$name: it stopped:"
        tail -5 "$runtime/$name.log"
        status=1
    elif [ "${changed%% *}" = 0 ]; then
        echo "$name: stepping changed nothing on the screen"
        status=1
    else
        echo "$name: opened and stepped"
    fi
    kill $process 2>/dev/null
    wait $process 2>/dev/null
}

opens c builddir/gui/spimulator-c-gui
opens python port/python/spimulator-python-gui
opens rust "$CARGO_TARGET_DIR/release/spimulator-rust-gui"

kill $display
wait $display 2>/dev/null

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
