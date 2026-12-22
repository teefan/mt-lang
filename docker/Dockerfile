# Milk Tea (mtc) newcomer development image.
#
# Build (context is docker/, no repository checkout is sent):
#   docker build -t milk-tea:0.45.0 docker/
#
# Run with a host project directory mounted at /work:
#   docker run --rm -it -v "$PWD:/work" milk-tea:0.45.0
#
# The image follows the documented release install: fetch the published
# linux-x86_64 archive from GitHub, verify its checksum, and run its
# install.sh.  It targets linux/amd64, the only published archive.
FROM ubuntu:24.04

ARG MTC_VERSION=0.45.0
ARG DEBIAN_FRONTEND=noninteractive

# Runtime contract (docs/build-guide.md section 10): glibc >= 2.38 (Ubuntu
# 24.04 ships 2.39), OpenSSL 3, zlib, and a C compiler with libc headers.
# git lets `mtc build` fetch a missing vendored tree on demand; the X11 and
# OpenGL development headers let the vendored raylib build compile its bundled
# GLFW (no system GLFW package is needed).
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        gcc \
        git \
        libc6-dev \
        libgl-dev \
        libssl3t64 \
        libx11-dev \
        libxcursor-dev \
        libxext-dev \
        libxi-dev \
        libxinerama-dev \
        libxrandr-dev \
        tar \
        zlib1g \
    && rm -rf /var/lib/apt/lists/*

# Ubuntu 24.04 already provides uid/gid 1000 as `ubuntu`, matching the usual
# first host user so a bind-mounted /work stays writable.
RUN mkdir -p /work && chown ubuntu:ubuntu /work
USER ubuntu
ENV PATH="/home/ubuntu/.local/bin:${PATH}"
WORKDIR /work

RUN set -eu; \
    name="mtc-${MTC_VERSION}-linux-x86_64"; \
    url="https://github.com/teefan/mt-lang/releases/download/v${MTC_VERSION}/${name}.tar.gz"; \
    curl -fsSL --retry 3 --max-time 180 -o "/tmp/${name}.tar.gz" "$url"; \
    curl -fsSL --retry 3 --max-time 60 -o "/tmp/${name}.tar.gz.sha256" "${url}.sha256"; \
    (cd /tmp && sha256sum -c "${name}.tar.gz.sha256"); \
    tar xzf "/tmp/${name}.tar.gz" -C /tmp; \
    "/tmp/${name}/install.sh"; \
    rm -rf "/tmp/${name}" "/tmp/${name}.tar.gz" "/tmp/${name}.tar.gz.sha256"

CMD ["bash"]
