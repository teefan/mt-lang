#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")" && pwd)
mtc=${1:-tmp/mtc-dev}
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
ulimit -v 20000000
rc=0
timeout 90 "$mtc" build "$root/negative/missing_doc.mt" -I . -I "$root/negative" --no-cache -o "$tmpdir/app" >"$tmpdir/build" 2>&1 || rc=$?
cat "$tmpdir/build"
if [ "$rc" -eq 0 ]; then
    echo 'FAIL: expected reachable missing attribute read to be rejected'
    timeout 10 "$tmpdir/app"
    exit 1
fi
[ "$rc" -lt 124 ] || exit 1
grep -q 'cannot fold attribute_arg' "$tmpdir/build" || exit 1
grep -Eq 'missing_doc\.mt:[0-9]+:[0-9]+' "$tmpdir/build" || exit 1
echo 'PASS: reachable missing attribute read remains a lowering diagnostic.'
