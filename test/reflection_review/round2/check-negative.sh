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
[ "$rc" -lt 124 ] && grep -Ei 'attribute|blue.tool' "$tmpdir/build" || exit 1
echo 'Check the diagnostic manually for missing blue.tool on Draw and a valid use-site span.'
