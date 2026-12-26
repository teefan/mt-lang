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
for name in init typed_init assign call control not; do check "cases/$name" $'A\nB\nA\nB'; done
for name in compare reverse unequal compare_call compare_local; do check "cases/$name" $'A\nB\nB\nA'; done
check cases/flag_getter $'flag\nA\nflag\nB\nflag\nB\nflag\nA'
check cases/return A
check cases/effects $'test\nwidth\ndone\nnext\ntest\nfallback\nplain\nnext'
echo "$failures / 14 checks failed"
test "$failures" -eq 0
