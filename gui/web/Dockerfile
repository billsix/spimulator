# The image that builds the graphical teaching mode for a browser (README.md, "The
# graphical teaching mode").  It holds the Emscripten SDK and a browser to check the page
# with; the code is mounted by the Makefile.  It is apart from the other two images, which
# need none of this.
FROM registry.fedoraproject.org/fedora:45

RUN --mount=type=cache,target=/var/cache/libdnf5 \
    --mount=type=bind,source=gui/web/entrypoint/01-install-web-packages.sh,target=/usr/local/bin/01-install-web-packages.sh \
    echo "keepcache=True" >> /etc/dnf/dnf.conf && \
    /usr/local/bin/01-install-web-packages.sh

# The pinned Emscripten SDK (about 1.5 GB).
ARG EMSDK_VERSION=3.1.74
RUN --mount=type=bind,source=gui/web/entrypoint/02-install-emsdk.sh,target=/usr/local/bin/02-install-emsdk.sh \
    EMSDK_VERSION=${EMSDK_VERSION} /usr/local/bin/02-install-emsdk.sh

# Emscripten builds its SDL2 and its C library the first time they are used.  Do that
# here, so that a run does not download or build them again.
RUN . /opt/emsdk/emsdk_env.sh && \
    printf '#include <SDL.h>\n#include <stdio.h>\nint main(void) { return SDL_Init(0) + printf("x"); }\n' > /tmp/warm.c && \
    emcc -sUSE_SDL=2 -sMIN_WEBGL_VERSION=2 -sMAX_WEBGL_VERSION=2 -sALLOW_MEMORY_GROWTH=1 -lidbfs.js \
         -sSUPPORT_LONGJMP=emscripten -Os /tmp/warm.c -o /tmp/warm.html && \
    rm -f /tmp/warm.*
