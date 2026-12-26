#!/usr/bin/env bash
set -eu
exe=$(realpath "$1")
cd "$(dirname "$0")"
out=$(mktemp -d)
echo "Results in $out"
rc=0
for suite in assignment probe distant; do
    python3 "$suite.py" "$exe" > "$out/$suite.jsonl"
    checker=old_check.py
    if [[ $suite == assignment ]]; then checker=check.py; fi
    python3 "$checker" "$out/$suite.jsonl" || rc=1
done
python3 imports.py "$exe" > "$out/imports.jsonl"
python3 check_imports.py "$out/imports.jsonl" || rc=1
exit "$rc"
