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
for name in collision lowercase reverse branch local control positive; do
    check "cases/$name" $'yes\nyes'
done
check cases/param $'yes\nyes\nno\nno'
for name in effects or; do
    check "cases/$name" $'yes\ntick\nyes'
done
check modules/main $'item\nint'
check modules/identity $'m\no\nint'
echo "$failures / 12 positive checks failed"
test "$failures" -eq 0
