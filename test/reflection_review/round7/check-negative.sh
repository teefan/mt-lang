#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")" && pwd)
mtc=${1:-tmp/mtc-dev}
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
ulimit -v 20000000
rc=0
timeout 90 "$mtc" build "$root/negative/reserved.mt" -I . -I "$root/negative" --no-cache -o "$tmpdir/invalid" >"$tmpdir/build" 2>&1 || rc=$?
cat "$tmpdir/build"
if [ "$rc" -eq 0 ]; then
    echo 'FAIL: expected reserved built-in type name as a value binding to be rejected'
    timeout 10 "$tmpdir/invalid" || true
    exit 1
fi
[ "$rc" -lt 124 ] || exit 1
grep -q 'reserved built-in type name int' "$tmpdir/build" || exit 1
grep -Eq 'reserved\.mt:[0-9]+:[0-9]+' "$tmpdir/build" || exit 1
echo 'PASS: reserved built-in type names remain illegal value bindings.'
