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
check scope/literal $'a\na'
check scope/nested $'ok\nok\nok\nok'
check scope/guard $'outer int guard\nouter int\ninner byte\nwidth\nsize\nrestored'
check scope/otherwise $'integer\nother'
check scope/shadow $'Long\nshadow\nwidth'
check selectors/bare red
check selectors/filter red
check selectors/qualified blue
echo "$failures / 8 output failures"
negative=0
for n in both reversed; do
    rc=0
    timeout 90 "$mtc" build "$root/selectors/$n.mt" -I . -I "$root/selectors" --no-cache -o "$tmpdir/app" >"$tmpdir/log" 2>&1 || rc=$?
    if [ "$rc" = 0 ]; then
        echo "$n accepted ambiguous selector, printed"
        timeout 10 "$tmpdir/app"
        negative=$((negative+1))
    elif [ "$rc" -ge 124 ] || ! grep -iq 'ambig' "$tmpdir/log" || ! grep -iq 'tool' "$tmpdir/log" ||
         ! grep -Eq "$n\.mt:[0-9]+:[0-9]+" "$tmpdir/log" ||
         ! grep -q 'red\.tool' "$tmpdir/log" || ! grep -q 'blue\.tool' "$tmpdir/log"; then
        cat "$tmpdir/log"
        negative=$((negative+1))
    else
        cat "$tmpdir/log"
    fi
done
echo "$negative / 2 ambiguity policy failures"
test $((negative+failures)) -eq 0
