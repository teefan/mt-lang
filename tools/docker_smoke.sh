#!/usr/bin/env bash
# docker_smoke.sh — build the newcomer Docker image and run the onboarding flow.
#
# Usage: tools/docker_smoke.sh [--no-build] [--with-raylib]
#
# Builds docker/Dockerfile for the version in cli_help.VERSION and exercises
# the steps a newcomer follows inside the container as the unprivileged user:
# mtc is installed and on PATH, a single .mt file runs, `mtc new` scaffolds a
# package that builds/tests/checks/lints/formats, and the bundled docs answer.
# --with-raylib also builds a std.raylib program (clones vendored raylib once).
# Docker or Podman is required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BUILD=1
WITH_RAYLIB=0
for arg in "$@"; do
    case "$arg" in
        --no-build) BUILD=0 ;;
        --with-raylib) WITH_RAYLIB=1 ;;
        -h|--help)
            sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "docker_smoke: unknown option $arg" >&2
            exit 2
            ;;
    esac
done

VERSION="$(sed -n 's/^public const VERSION: str = "\([^"]*\)"$/\1/p' projects/mtc/src/mtc/cli_help.mt)"
if [ -z "$VERSION" ]; then
    echo "docker_smoke: cannot read cli_help.VERSION" >&2
    exit 1
fi

ENGINE="${CONTAINER_ENGINE:-}"
if [ -z "$ENGINE" ]; then
    if command -v docker >/dev/null 2>&1; then
        ENGINE=docker
    elif command -v podman >/dev/null 2>&1; then
        ENGINE=podman
    else
        echo "docker_smoke: FAIL: no Docker or Podman" >&2
        exit 1
    fi
fi

IMAGE="${DOCKER_SMOKE_IMAGE:-milk-tea:$VERSION}"
if [ "$BUILD" = 1 ]; then
    echo "docker_smoke: building $IMAGE"
    "$ENGINE" build --build-arg "MTC_VERSION=$VERSION" -t "$IMAGE" docker/
fi

echo "docker_smoke: running onboarding flow in $IMAGE"
"$ENGINE" run --rm -e "MTC_VERSION=$VERSION" -e "WITH_RAYLIB=$WITH_RAYLIB" "$IMAGE" bash -lc '
set -euo pipefail

[ "$(id -u)" -ne 0 ]
[ "$(command -v mtc)" = "$HOME/.local/bin/mtc" ]
REPORTED="$(mtc version)"
[ "$REPORTED" = "mtc $MTC_VERSION" ] || { echo "unexpected version: $REPORTED" >&2; exit 1; }
echo "ok   - install: $REPORTED on PATH as $(id -un) (uid $(id -u))"

cat > /tmp/hello.mt <<"MT"
import std.stdio as stdio

function main() -> int:
    stdio.print_line("Hello, Milk Tea!")
    return 0
MT
[ "$(mtc run /tmp/hello.mt)" = "Hello, Milk Tea!" ]
echo "ok   - single file: mtc run hello.mt"

mtc new hello >/dev/null
test -f hello/package.toml && test -f hello/src/main.mt
cat > hello/src/greet.mt <<"MT"
public function greeting() -> str:
    return "Hello from Milk Tea"
MT
cat > hello/src/main.mt <<"MT"
import std.stdio as stdio
import greet


function main() -> int:
    stdio.print_line(greet.greeting())
    return 0
MT
mkdir -p hello/tests
cat > hello/tests/greet_test.mt <<"MT"
import greet


@[test]
function test_greeting() -> void:
    expect_eq(greet.greeting(), "Hello from Milk Tea")
MT
cd hello
[ "$(mtc run .)" = "Hello from Milk Tea" ]
mtc check . -Werror >/dev/null
mtc lint src tests >/dev/null
mtc format src tests --check >/dev/null
mtc test tests >/tmp/test.out
grep -q "ok   - test_greeting" /tmp/test.out
mtc build . >/dev/null
[ "$(./build/bin/linux/debug/hello)" = "Hello from Milk Tea" ]
echo "ok   - package: new, run, check -Werror, lint, format --check, test, build"

mtc docs --print match | grep -q "### 4.2 Match"
echo "ok   - docs: mtc docs --print match"

if [ "$WITH_RAYLIB" = 1 ]; then
    cat > /tmp/window.mt <<"MT"
import std.raylib as rl

function main() -> int:
    rl.init_window(320, 200, "hi")
    rl.close_window()
    return 0
MT
    if ! mtc build /tmp/window.mt -o /tmp/window >/tmp/raylib.log 2>&1; then
        cat /tmp/raylib.log >&2
        exit 1
    fi
    test -x /tmp/window
    echo "ok   - raylib: vendored binding fetched and built on demand"
fi
'

echo "docker_smoke: ok ($IMAGE)"
