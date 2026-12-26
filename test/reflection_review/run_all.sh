#!/usr/bin/env bash
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
cd "$root"

mtc=${1:-tmp/mtc-dev}

bash "$here/round2/previous/run.sh" "$mtc"
bash "$here/round2/run.sh" "$mtc"
bash "$here/round2/check-negative.sh" "$mtc"
bash "$here/round3/run.sh" "$mtc"
bash "$here/round4/run.sh" "$mtc"
bash "$here/round5/run.sh" "$mtc"
bash "$here/round5/check-negative.sh" "$mtc"
bash "$here/round6/run.sh" "$mtc"
bash "$here/round6/check-negative.sh" "$mtc"
bash "$here/round7/run.sh" "$mtc"
bash "$here/round7/check-negative.sh" "$mtc"
bash "$here/round8/run.sh" "$mtc"
