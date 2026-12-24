#!/usr/bin/env bash
#
# update-imgui.sh -- re-vendor Dear ImGui into deps/imgui: only the files that the C
# engine's graphical teaching mode compiles (gui/build-window.sh), the library itself and
# its SDL2 and OpenGL 3 backends.
#
# Usage: tools/update-imgui.sh <ref>           e.g. v1.92.5
#        make update-imgui IMGUI_REF=v1.92.5
#
# Runs on the host from any checkout; needs git. The download is anonymous, and git is
# kept from asking for credentials. Commit the result as 'Dear ImGui <ref>': the commit
# subject is the pin. Then run `make gui-check` and `make gui-web-check`.
set -euo pipefail
shopt -s inherit_errexit
# shellcheck source=tools/update_dep_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/update_dep_common.sh"

export GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=

main() {
    if (($# != 1)); then
        echo "usage: $0 <Dear ImGui tag, branch or commit, e.g. v1.92.5>" >&2
        exit 2
    fi
    local -r ref="$1"
    local scratch
    scratch="$(mktemp -d)"
    readonly scratch
    # Expanded now: the local is gone by the time the EXIT trap runs.
    # shellcheck disable=SC2064
    trap "rm -rf -- '$scratch'" EXIT

    clone_ref https://github.com/ocornut/imgui.git "$ref" "$scratch/imgui"
    mkdir -p "$DEPS/imgui"
    copy_files imgui "$scratch/imgui" \
        LICENSE.txt imconfig.h imgui.cpp imgui.h imgui_draw.cpp imgui_internal.h \
        imgui_tables.cpp imgui_widgets.cpp imstb_rectpack.h imstb_textedit.h \
        imstb_truetype.h \
        backends/imgui_impl_opengl3.cpp backends/imgui_impl_opengl3.h \
        backends/imgui_impl_opengl3_loader.h \
        backends/imgui_impl_sdl2.cpp backends/imgui_impl_sdl2.h
    echo "Dear ImGui vendored at $ref: $(show_version imgui/imgui.h '#define IMGUI_VERSION ')"
    echo "Commit as: 'Dear ImGui $ref'"
}

main "$@"
