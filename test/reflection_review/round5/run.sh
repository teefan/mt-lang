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
check cases/control $'width\nplain\nwidth\nplain'
check cases/dead $'width\nplain\nflag\nflag'
check cases/tail $'width\nplain\nflag\nflag'
check cases/rhs $'plain\nplain\nwidth\nplain'
check cases/lhs $'plain\nplain\nwidth\nplain'
check cases/effect $'tick\nA\ncleanup A\nend\ntick\nB\ncleanup B\nend'
check cases/skip $'tick\nA\ncleanup A\nend\nB\ncleanup B\nend'
check cases/negate $'tick\nB\ncleanup B\nend\ntick\nA\ncleanup A\nend'
check cases/wrapped $'A\ncleanup A\nend\nB\ncleanup B\nend'
check cases/local_init $'A\nB'
check cases/nested_call $'A\nB'
check cases/by_name $'width\nplain\nflag\nflag'
check cases/by_doc $'width\nplain\nflag\nflag'
check cases/tick_dead $'tick\nplain\ntick\nplain\ntick\nwidth\ntick\nplain'
echo "$failures / 14 checks failed"
test "$failures" -eq 0
