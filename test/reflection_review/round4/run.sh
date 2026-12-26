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
check cases/outer $'inside\nbefore\nbefore'
check cases/local $'inside\nbefore\nbefore'
check cases/name_scope $'inside\nbefore\nbefore'
check cases/true_scope $'inside\nbefore\ninside\nbefore'
check cases/cast $'yes\nyes\nyes'
check cases/and $'integer\nother\nflag\nother'
check cases/or $'flag\nother\nflag\nflag'
check cases/or_first $'flag\nother\nflag\nflag'
check cases/mixed $'integer\nother\nflag\nflag'
check cases/name $'integer\nother\nflag\nflag'
check cases/chain $'other\nother\ninteger\ninteger'
check cases/known_first $'flag\nother\nflag\ninteger'
check cases/else_shadow $'inside\nbefore'
check cases/nested_scope $'outer\ninner\nouter'
check cases/defer_order $'inside\ncleanup\nafter'
check cases/effect_short_circuit $'probe\nflag\nprobe\nother\nprobe\nflag\nprobe\nflag\n4'
echo "$failures / 16 checks failed"
test "$failures" -eq 0
