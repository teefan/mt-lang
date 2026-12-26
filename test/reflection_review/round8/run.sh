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
for name in global inequality two; do check "values/$name" $'yes\ntick\nyes'; done
for name in direct direct_when; do check "types/$name" first; done
for name in generic reverse when; do check "types/$name" $'first\nsecond\ncount'; done
for name in local_import local_first local_when; do check "types/$name" $'local\nimported'; done
for name in bound simple special_ne special_reverse special_when specialized vec_special_when vec_specialized ordinary direct_inside; do
    check "types/$name" $'int\nother'
done
check types/no_field $'int\nint'
check extra/nested_generic $'int\nother'
check extra/generic_identity $'m\no\nint'
check extra/runtime_index $'yes\nyes'
check extra/generic_call $'yes\nyes'
echo "$failures / 26 checks failed"
test "$failures" -eq 0
