# The image of the three graphical teaching modes (README.md, "The graphical teaching
# mode").  It holds their tools and libraries only; the code is mounted by the Makefile.
# It is apart from the simulator's own image, which needs none of this to build or test.
FROM registry.fedoraproject.org/fedora:45

RUN --mount=type=cache,target=/var/cache/libdnf5 \
    --mount=type=bind,source=port/gui/entrypoint/01-install-gui-packages.sh,target=/usr/local/bin/01-install-gui-packages.sh \
    echo "keepcache=True" >> /etc/dnf/dnf.conf && \
    /usr/local/bin/01-install-gui-packages.sh

ARG DENO_VERSION=v2.9.8
RUN --mount=type=cache,target=/var/cache/libdnf5 \
    --mount=type=bind,source=port/gui/entrypoint/02-install-deno.sh,target=/usr/local/bin/02-install-deno.sh \
    DENO_VERSION=${DENO_VERSION} /usr/local/bin/02-install-deno.sh

RUN --mount=type=bind,source=port/gui/requirements.txt,target=/tmp/requirements.txt \
    python3 -m venv /venv && \
    /venv/bin/pip install --no-cache-dir --no-deps -r /tmp/requirements.txt

# The pip package for GLFW: use Fedora's library, one build for X11 and Wayland.
ENV PYGLFW_LIBRARY=/usr/lib64/libglfw.so.3
# WebKitGTK shows a blank window with some drivers when it shares buffers this way.
ENV WEBKIT_DISABLE_DMABUF_RENDERER=1
