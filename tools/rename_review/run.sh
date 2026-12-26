#!/usr/bin/env bash
set -eu
exe=$(realpath "$1")
repo=$(realpath "$2")
cd "$(dirname "$0")"
out=$(mktemp -d)
echo "Results in $out"
rc=0
bash verify.sh "$exe" || rc=1
python3 cli.py "$exe" > "$out/cli.log" || rc=1
python3 local.py "$exe" > "$out/local.jsonl"
python3 routes.py "$exe" > "$out/routes.jsonl"
python3 check.py "$out/local.jsonl" "$out/routes.jsonl" || rc=1
python3 diagnostic_control.py "$repo/tools/rename_memory_check.py" "$exe" || rc=1
exit "$rc"
