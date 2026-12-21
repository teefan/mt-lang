# Milk Tea Docker Image

Newcomer development image built from `ubuntu:24.04` (linux/amd64). It
installs the published release archive through its own `install.sh`, then puts
`mtc` on `PATH` for the unprivileged `ubuntu` user (uid/gid 1000, matching the
usual first host user).

## Build

```sh
docker build -t milk-tea:0.42.0 docker/
```

`MTC_VERSION` defaults to `0.42.0`; override it with
`--build-arg MTC_VERSION=<version>`. On ARM hosts, build for the published
x86_64 archive with `--platform linux/amd64`.

## Start building

```sh
docker run --rm -it -v "$PWD:/work" milk-tea:0.42.0
```

Inside the container, build and run a first program:

```sh
cat > hello.mt <<'MT'
import std.stdio as stdio

function main() -> int:
    stdio.print_line("Hello, Milk Tea!")
    return 0
MT
mtc run hello.mt

mtc new hello
cd hello
mtc check . -Werror
mtc build .        # -> build/bin/linux/debug/hello
mtc test tests     # after adding @[test] files under tests/
```

The image carries `gcc`, `libc6-dev`, `libssl3t64`, `zlib1g`, `git`, and the
X11/OpenGL development headers needed to compile the vendored raylib binding on
demand; raylib's bundled GLFW needs no system GLFW package.

## Smoke test

`tools/docker_smoke.sh` builds the image and runs the onboarding flow
(install, single-file run, scaffold, check/lint/format/test/build, docs).
Pass `--with-raylib` to also build a `std.raylib` program, which exercises the
on-demand vendored fetch and static raylib compile.
