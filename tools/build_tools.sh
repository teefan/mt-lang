#!/usr/bin/env bash
# build_tools.sh — build the native developer-tool harness (`mtc-tools`) with
# the committed stage0 seed.  The harness must never depend on the compiler
# under test: a broken compiler cannot build its own structural guard or
# oracle harness.  The binary is cached under build/tools/ until a tool source
# or the seed changes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

OUT="${MTC_TOOLS_BIN:-$ROOT/build/tools/mtc-tools}"

SEED="${MTC_BOOTSTRAP:-}"
if [ -z "$SEED" ]; then
    SEED="$("$ROOT/tools/bootstrap.sh" --print-stage0 2>/dev/null)"
fi

if [ -x "$OUT" ] && [ ! "$SEED" -nt "$OUT" ] && [ ! "$0" -nt "$OUT" ]; then
    if [ -z "$(find tools/mtc_tools -name '*.mt' -newer "$OUT" -print -quit)" ]; then
        exit 0
    fi
fi

mkdir -p "$(dirname "$OUT")"
TMP="${OUT}.tmp.$$"
LOG="${OUT}.build.$$.log"
trap 'rm -f "$TMP" "$TMP.mtdbg.json" "$LOG"' EXIT

if ! timeout 180 bash -c 'ulimit -v 20000000; exec "$@"' bash \
    "$SEED" build tools/mtc_tools/main.mt -I tools/mtc_tools -I . \
    --no-cache -o "$TMP" >"$LOG" 2>&1; then
    cat "$LOG" >&2
    echo "build_tools: failed to build mtc-tools with seed $SEED" >&2
    exit 1
fi

mv "$TMP" "$OUT"
if [ -f "$TMP.mtdbg.json" ]; then
    mv "$TMP.mtdbg.json" "$OUT.mtdbg.json" 2>/dev/null || true
fi
rm -f "$LOG"
trap - EXIT
