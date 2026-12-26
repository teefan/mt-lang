#!/usr/bin/env bash
set -eu
exe=$(realpath "$1")
cd "$(dirname "$0")"
rc=0
bash previous/run.sh "$exe" || rc=1
results=$(mktemp)
echo "Dirty overlay results in $results"
python3 dirty.py "$exe" > "$results"
python3 check.py "$results" || rc=1
exit "$rc"
