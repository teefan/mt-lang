#!/usr/bin/env bash
# Single command running the permanent B5 semantic-rename regressions alongside
# the existing semantic-identity, navigation, rename-review and paired suites.
# Usage: bash tools/rename_b5_run_all.sh /absolute/path/to/mtc
set -euo pipefail
EXE="$(realpath "$1")"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
cd "$REPO"
# Test the checkout sources even if the dev binary was built outside the tree.
export MILK_TEA_STD_ROOT="$REPO"
rc=0

echo "=== B5 regressions (new 18 + extra 16) ==="
python3 tools/rename_b5_regressions_check.py "$EXE" all || rc=1

echo "=== B6 declaration/type site regressions (24 sites + extended) ==="
python3 tools/rename_b6_sites_check.py "$EXE" all || rc=1

echo "=== B7 closed-dependency edge matrix (24) + caller/internal/other-owner matrix (26) ==="
python3 tools/rename_b7_edges_check.py "$EXE" || rc=1
python3 tools/rename_b7_callers_check.py "$EXE" || rc=1

echo "=== B7 P0 grouped-receiver callable capture (30 + equal-return controls) ==="
python3 tools/rename_b7_capture_check.py "$EXE" || rc=1

echo "=== B7 hover parity/decoy (decl/use/reversed-order) ==="
python3 tools/rename_b7_hover_check.py "$EXE" || rc=1

echo "=== B7 cross-module same-position providers (32) ==="
python3 tools/rename_b7_providers_check.py "$EXE" || rc=1

echo "=== B7 callable fault injection ==="
python3 tools/rename_b7_callable_fault_check.py "$EXE" || rc=1

echo "=== B7 post-validation faults (permutation + extra span) ==="
python3 tools/rename_b7_postval_fault_check.py "$EXE" || rc=1
python3 tools/rename_b7_postval_permute_method_check.py "$EXE" || rc=1

echo "=== B7 origin faults ==="
python3 tools/rename_b7_origin_fault_check.py "$EXE" || rc=1

echo "=== B7 WorkspaceEdit checker negative controls ==="
python3 tools/rename_b7_control_negative_check.py || rc=1
python3 tools/rename_b7_batch_negative_check.py || rc=1

echo "=== B7 provider-swap faults (symmetric, method) ==="
python3 tools/rename_b7_provider_swap_check.py "$EXE" || rc=1
python3 tools/rename_b7_provider_swap_method_check.py "$EXE" || rc=1

echo "=== B7 string/comment edit faults ==="
python3 tools/rename_b7_string_fault_check.py "$EXE" || rc=1

echo "=== B7 unicode dirty-buffer ==="
python3 tools/rename_b7_unicode_check.py "$EXE" || rc=1
python3 tools/rename_b7_unicode_dirty_check.py "$EXE" || rc=1

python3 tools/rename_b7_deltas_check.py "$EXE" || rc=1
python3 tools/rename_b7_mapper_check.py "$EXE" || rc=1
python3 tools/rename_b7_provider_swap_late_check.py "$EXE" || rc=1

echo "=== B3 permanent semantic identity (20) ==="
python3 tools/rename_semantic_identity_check.py "$EXE" || rc=1

echo "=== Navigation (6) ==="
python3 tools/rename_review/navigation.py "$EXE" > "$OUT/nav.jsonl"
python3 tools/rename_review/assert_navigation.py "$OUT/nav.jsonl" || rc=1

echo "=== Navigation scope (4) ==="
python3 tools/rename_review/navigation_scope.py "$EXE" > "$OUT/scope.jsonl"
python3 tools/rename_review/assert_navigation_scope.py "$OUT/scope.jsonl" || rc=1

echo "=== Rename review (24 + CLI + diagnostic control) ==="
bash tools/rename_review/run.sh "$EXE" "$REPO" || rc=1

echo "=== Regression suite (76) ==="
bash tools/rename_review/regression/run.sh "$EXE" || rc=1

echo "=== B6 fault injection (18 faults + 2 controls) & counter frame check (1001 frames) ==="
python3 tools/rename_b6_fault_injection_check.py "$EXE" || rc=1

echo "=== Cache isolation ==="
CACHE_DIR="$(mktemp -d)"
sed "s|/tmp|$CACHE_DIR|g" tools/rename_cache_isolation.mt > "$CACHE_DIR/control.mt"
"$EXE" build "$CACHE_DIR/control.mt" -I . -I projects/mtc/src --single-file --no-cache -o "$CACHE_DIR/control"
echo BUFFER_ONLY > "$OUT/paired.log"
"$CACHE_DIR/control" >> "$OUT/paired.log"
printf 'const BONUS: int = 3\n\nfunction main() -> int:\n    return BONUS\n' > "$CACHE_DIR/mt_rename_cache_isolation.mt"
echo DISK_BACKED >> "$OUT/paired.log"
"$CACHE_DIR/control" >> "$OUT/paired.log"
rm -rf "$CACHE_DIR"
python3 - "$OUT/paired.log" <<'PY' || rc=1
import json, sys
raw = open(sys.argv[1], 'rb').read()
a, b = raw.split(b'BUFFER_ONLY\n')[1].split(b'DISK_BACKED\n')
bad = 0
for tag, part in [('virtual', a), ('disk', b)]:
    frames = []
    while part:
        header, part = part.split(b'\r\n\r\n', 1)
        n = int(header.split(b'Content-Length: ')[1])
        frames.append(json.loads(part[:n]))
        part = part[n:]
    if len(frames) != 2:
        print(tag, 'FAIL wrong frame count', len(frames))
        bad += 1
        continue
    ok, err = frames
    ch = (ok.get('result') or {}).get('changes', {})
    edits = sorted((e['range']['start']['line'], e['range']['start']['character'], e['range']['end']['line'], e['range']['end']['character'], e['newText']) for items in ch.values() for e in items)
    success = 'error' not in ok and len(ch) == 1 and edits == [(0, 6, 0, 11, 'REWARD'), (3, 11, 3, 16, 'REWARD')]
    refusal = 'result' not in err and 'rename/incomplete' in err.get('error', {}).get('message', '')
    print(tag, 'valid plan accepted', success, 'bad plan refused', refusal)
    bad += not (success and refusal)
sys.exit(bool(bad))
PY

exit "$rc"
