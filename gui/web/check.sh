#!/usr/bin/env bash
#
# Check the browser version of the graphical teaching mode: its session gives the same
# answers as the others, and the page opens and steps a demo in a headless browser.
# `make gui-web-check` runs this in the spimulator-web image, after building.
#
# Every step runs, and the script fails if any of them failed.
cd "$(dirname "$(readlink -f "$0")")/../.." || exit 1
# shellcheck source=/dev/null
source /opt/emsdk/emsdk_env.sh >/dev/null 2>&1
status=0

bash tools/check-no-network.sh || status=1

scratch="$(mktemp -d)"
# At the same time as the page's check.
python3 port/harness/compare_sessions.py web=builddir/web/session.js >"$scratch/sessions" 2>&1 &
sessions=$!
python3 gui/test_compile.py builddir/web/session.js || status=1
pictures="${GUI_CHECK_PICTURES:-$scratch}"
python3 -m http.server -d builddir/web/page -b 127.0.0.1 8000 >/dev/null 2>&1 &
server=$!
until (exec 3<>/dev/tcp/127.0.0.1/8000) 2>/dev/null; do
    sleep 0.2
    kill -0 $server || exit 1
done
timeout 100 node gui/web/check-page.mjs http://127.0.0.1:8000/ \
    /usr/lib64/chromium-browser/headless_shell "$pictures" || status=1
kill $server
wait $server 2>/dev/null
wait $sessions || status=1
cat "$scratch/sessions"
rm -r "$scratch"
exit $status
