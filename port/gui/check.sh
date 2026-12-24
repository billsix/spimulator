#!/usr/bin/env bash
#
# Check the three graphical teaching modes: their linters, and that each one opens,
# loads a demo and steps it.  `make gui-check` runs this in the spimulator-gui image.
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
rm -r "$runtime"
exit $status
