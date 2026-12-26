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
check binding/control $'control\nfound draw\nfound width'
check binding/nested $'width\nsize\nrestored'
check binding/attrs $'draw\nerase'
for name in owners/localdecl owners/reversedecl owners/unfiltered params/unfiltered params/unfilteredrev imported/unfiltered imported/modules imported/qualified; do
    check "$name" $'left\nright'
done
echo "$failures / 11 checks failed"
test "$failures" -eq 0
