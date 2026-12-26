#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")" && pwd)
mtc=${1:-tmp/mtc-dev}
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
ulimit -v 20000000
rc=0
timeout 90 "$mtc" build "$root/negative/raw_type.mt" -I . -I "$root/negative" --no-cache -o "$tmpdir/app" >"$tmpdir/build" 2>&1 || rc=$?
cat "$tmpdir/build"
if [ "$rc" -eq 0 ]; then
    echo 'FAIL: expected raw compile-time type handle in value position to be rejected'
    timeout 10 "$tmpdir/app"
    exit 1
fi
[ "$rc" -lt 124 ] || exit 1
grep -q 'field.type is compile-time only' "$tmpdir/build" || exit 1
grep -Eq 'raw_type\.mt:[0-9]+:[0-9]+' "$tmpdir/build" || exit 1
echo 'PASS: raw reflection type handles remain compile-time only.'
