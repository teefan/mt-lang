#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")" && pwd)
mtc=${1:-tmp/mtc-dev}
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
ulimit -v 20000000
failures=0
check() {
    src="$root/$1.mt"
    printf '%s ' "$1"
    if timeout 90 "$mtc" build "$src" -I . -I "$(dirname "$src")" --no-cache -o "$tmpdir/app" >"$tmpdir/build" 2>&1 &&
       timeout 10 "$tmpdir/app" >"$tmpdir/actual"; then
        printf '%s\n' "$2" >"$tmpdir/expected"
        if diff -u "$tmpdir/expected" "$tmpdir/actual"; then echo PASS; return; fi
    else
        cat "$tmpdir/build"
    fi
    failures=$((failures+1))
}
check scope/names $'w\ns\nwidth\nsize\nrestored'
check scope/types $'outer int\ninner byte\nwidth\nsize\nrestored'
check scope/ordinary $'Long\nLong\nwidth'
check selectors/main red
check alias/control correct
check alias/main correct
check generic/main $'left\nleft\nright\nright\nleft\nleft'
echo "$failures failures"
test "$failures" -eq 0
