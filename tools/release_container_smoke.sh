#!/usr/bin/env bash
# release_container_smoke.sh — run a release archive in clean containers.
#
# Usage: tools/release_container_smoke.sh PACKAGE.tar.gz [VERSION]
#
# The compiler is built on the host, so the archive is only portable if its
# documented runtime libraries are present on the target.  This smoke verifies
# the release outside the checkout in two images:
#
#   * Ubuntu 24.04 (glibc 2.39; the binary requires glibc >= 2.38), where
#     OpenSSL 3 is the default;
#   * Arch Linux, where OpenSSL 4 is the default, with the documented
#     `openssl-3` compatibility package installed explicitly.
#
# In each image:
#
#   * `mtc version` starts the binary with only libc/libssl/libz installed;
#   * a program importing `std.stdio` builds and runs (a C compiler is present);
#   * `mtc check` resolves the packaged standard library;
#   * a program importing `std.raylib` fetches the vendored raylib tree and
#     builds with its bundled GLFW (X11/OpenGL development headers present).
#
# Docker or Podman is required.  Set CONTAINER_ENGINE to force one, or
# REQUIRE_CONTAINER=1 to fail instead of skipping when neither is installed.
# CONTAINER_IMAGE and CONTAINER_IMAGE_ARCH override the two images.
set -euo pipefail

TARBALL="${1:-}"
VERSION="${2:-}"
if [ -z "$TARBALL" ] || [ ! -f "$TARBALL" ]; then
    echo "usage: tools/release_container_smoke.sh PACKAGE.tar.gz [VERSION]" >&2
    exit 2
fi
TARBALL="$(cd "$(dirname "$TARBALL")" && pwd)/$(basename "$TARBALL")"

ENGINE="${CONTAINER_ENGINE:-}"
if [ -z "$ENGINE" ]; then
    if command -v docker >/dev/null 2>&1; then
        ENGINE=docker
    elif command -v podman >/dev/null 2>&1; then
        ENGINE=podman
    else
        if [ "${REQUIRE_CONTAINER:-0}" = "1" ]; then
            echo "release_container_smoke: FAIL: no Docker or Podman" >&2
            exit 1
        fi
        echo "release_container_smoke: skipped (no Docker or Podman)"
        exit 0
    fi
fi

run_smoke() {
    local image="$1"
    local install="$2"
    local label="$3"
    echo "release_container_smoke: engine=$ENGINE image=$image ($label)"
    "$ENGINE" run --rm \
        -e MTC_RELEASE_VERSION="$VERSION" \
        -e SMOKE_INSTALL="$install" \
        -v "$TARBALL:/release.tar.gz:ro" \
        "$image" bash -lc '
            set -euo pipefail
            export DEBIAN_FRONTEND=noninteractive
            eval "$SMOKE_INSTALL"

            mkdir -p /opt /work
            tar xzf /release.tar.gz -C /opt
            PKG="/opt/$(tar tzf /release.tar.gz | sed -n "1p" | cut -d/ -f1)"
            test -x "$PKG/bin/mtc"

            REPORTED="$("$PKG/bin/mtc" version)"
            if [ -n "${MTC_RELEASE_VERSION:-}" ] && [ "$REPORTED" != "mtc $MTC_RELEASE_VERSION" ]; then
                echo "release_container_smoke: FAIL: version $REPORTED, expected mtc $MTC_RELEASE_VERSION" >&2
                exit 1
            fi

            cd /work
            cat > hello.mt <<"MT"
import std.stdio as stdio

function main() -> int:
    stdio.print_line("container ok")
    return 0
MT
            "$PKG/bin/mtc" build hello.mt -o hello
            test "$(./hello)" = "container ok"
            "$PKG/bin/mtc" check hello.mt

            mkdir -p game/src
            cat > game/package.toml <<"TOML"
[package]
name = "game"
version = "0.1.0"
source_root = "src"

[build]
entry = "src/main.mt"
TOML
            cat > game/src/main.mt <<"MT"
import std.raylib as rl

function main() -> int:
    rl.init_window(320, 200, "container smoke")
    rl.close_window()
    return 0
MT
            if ! (cd game && "$PKG/bin/mtc" build . >build.log 2>&1); then
                cat game/build.log >&2
                echo "release_container_smoke: FAIL: raylib build" >&2
                exit 1
            fi
            test -x game/build/bin/linux/debug/game
            echo "release_container_smoke: ok ($REPORTED)"
        '
}

run_smoke \
    "${CONTAINER_IMAGE:-ubuntu:24.04}" \
    'apt-get update -qq && apt-get install -y -qq --no-install-recommends ca-certificates gcc git libc6-dev libssl3t64 zlib1g tar libx11-dev libxext-dev libxcursor-dev libxrandr-dev libxinerama-dev libxi-dev libgl-dev >/dev/null' \
    'OpenSSL 3 default'

run_smoke \
    "${CONTAINER_IMAGE_ARCH:-archlinux:latest}" \
    'pacman -Syu --noconfirm --needed bash ca-certificates gcc git gzip openssl-3 tar zlib libx11 libxext libxcursor libxrandr libxinerama libxi mesa >/dev/null' \
    'OpenSSL 4 default, openssl-3 compat package'
