#!/usr/bin/env bash
set -eu
exe=$(realpath "$1")
cd "$(dirname "$0")"
d=$(mktemp -d)
echo "$d"
cp minimal/*.mt "$d/"
cd "$d"
for name in shadow distinct;do
    if [[ $name == distinct ]];then sed -i 's/let a =/let box =/;s/return a.BONUS/return box.BONUS/' main.mt;fi
    "$exe" build -I . main.mt --single-file --keep-c "$name.c" -o "$name"
    rc=0
    "./$name" || rc=$?
    echo "$name exit=$rc"
    grep -E 'BONUS|Box ' "$name.c" |tail -8
    if [[ $rc != 5 ]];then failed=1;fi
done
exit "${failed:-0}"
