#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")" && pwd)
mtc=${1:-tmp/mtc-dev}
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
ulimit -v 20000000
rc=0
timeout 90 "$mtc" build "$root/selectors/direct.mt" -I . -I "$root/selectors" --no-cache -o "$tmpdir/app" >"$tmpdir/build" 2>&1 || rc=$?
cat "$tmpdir/build"
if [ "$rc" -eq 0 ]; then
    echo 'FAIL: expected rejection, executable printed'
    timeout 10 "$tmpdir/app"
    exit 1
fi
[ "$rc" -lt 124 ] || exit 1
grep -q 'blue.tool' "$tmpdir/build" || exit 1
grep -Eq 'direct\.mt:[0-9]+:[0-9]+' "$tmpdir/build" || exit 1
grep -Eiq 'matched no application|no application' "$tmpdir/build" || exit 1
echo 'PASS: missing qualified selector rejected with use-site location and missing application identity.'
