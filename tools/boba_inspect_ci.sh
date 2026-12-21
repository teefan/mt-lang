#!/usr/bin/env bash
# Reproducible downstream live-inspection integration: build a Milk Tea
# candidate compiler from this checkout, verify its matching std/identity, then
# run Boba's compiler-inspect integration against a Boba checkout.
#
# Usage:
#   tools/boba_inspect_ci.sh --boba-checkout PATH [options]
#
# Options:
#   --boba-checkout DIR     Boba Engine checkout (or set BOBA_LOCAL_CHECKOUT)
#   --boba-ref REF          Require checkout HEAD to equal this immutable ref
#   --candidate-bin PATH    Use an already built candidate compiler
#   --candidate-commit SHA  Override candidate commit identity (default HEAD)
#   --full-verify           Also run Boba's pinned ./tools/verify.sh (release pin)
#
# Local coordinated development:
#   tools/boba_inspect_ci.sh --boba-checkout ../BobaEngine
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BOBA_CHECKOUT="${BOBA_LOCAL_CHECKOUT:-}"
BOBA_REF="${BOBA_INSPECT_REF:-}"
CANDIDATE_BIN="${BOBA_CANDIDATE_MTC:-}"
CANDIDATE_COMMIT="${BOBA_CANDIDATE_COMMIT:-}"
FULL_VERIFY=0

while [ $# -gt 0 ]; do
    case "$1" in
        --boba-checkout)
            BOBA_CHECKOUT="${2:-}"
            shift 2
            ;;
        --boba-ref)
            BOBA_REF="${2:-}"
            shift 2
            ;;
        --candidate-bin)
            CANDIDATE_BIN="${2:-}"
            shift 2
            ;;
        --candidate-commit)
            CANDIDATE_COMMIT="${2:-}"
            shift 2
            ;;
        --full-verify)
            FULL_VERIFY=1
            shift
            ;;
        -h|--help)
            sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "boba_inspect_ci: unknown option $1" >&2
            exit 2
            ;;
    esac
done

if [ -z "$BOBA_CHECKOUT" ]; then
    echo "boba_inspect_ci: missing --boba-checkout (or BOBA_LOCAL_CHECKOUT)" >&2
    exit 2
fi
if [ ! -d "$BOBA_CHECKOUT" ]; then
    echo "boba_inspect_ci: Boba checkout not found: $BOBA_CHECKOUT" >&2
    exit 2
fi
BOBA_ABS="$(cd "$BOBA_CHECKOUT" && pwd)"
if [ ! -f "$BOBA_ABS/tools/compiler_inspect_test.py" ]; then
    echo "boba_inspect_ci: checkout lacks tools/compiler_inspect_test.py (needs the compiler adapter)" >&2
    exit 2
fi

cd "$ROOT"
mkdir -p "$ROOT/tmp"

if [ -n "$BOBA_REF" ]; then
    ACTUAL_REF="$(git -C "$BOBA_ABS" rev-parse HEAD 2>/dev/null || true)"
    EXPECTED_REF="$(git -C "$BOBA_ABS" rev-parse "$BOBA_REF" 2>/dev/null || true)"
    if [ -z "$ACTUAL_REF" ] || [ -z "$EXPECTED_REF" ]; then
        echo "boba_inspect_ci: cannot resolve Boba ref '$BOBA_REF'" >&2
        exit 1
    fi
    if [ "$ACTUAL_REF" != "$EXPECTED_REF" ]; then
        echo "boba_inspect_ci: Boba checkout HEAD $ACTUAL_REF does not match pinned ref $BOBA_REF ($EXPECTED_REF)" >&2
        exit 1
    fi
fi

if [ -z "$CANDIDATE_BIN" ]; then
    SEED="$("$ROOT/tools/bootstrap.sh" --print-stage0)"
    CANDIDATE_BIN="$ROOT/tmp/mtc-inspect-candidate"
    echo "boba_inspect_ci: building candidate compiler with verified seed $SEED"
    "$SEED" build projects/mtc -I . --no-cache -o "$CANDIDATE_BIN"
fi
if [ ! -x "$CANDIDATE_BIN" ]; then
    echo "boba_inspect_ci: candidate compiler not executable: $CANDIDATE_BIN" >&2
    exit 1
fi
CANDIDATE_ABS="$(cd "$(dirname "$CANDIDATE_BIN")" && pwd)/$(basename "$CANDIDATE_BIN")"
if [ -z "$CANDIDATE_COMMIT" ]; then
    CANDIDATE_COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
fi
CANDIDATE_SHA="$(sha256sum "$CANDIDATE_ABS" | awk '{print $1}')"
BOBA_HEAD="$(git -C "$BOBA_ABS" rev-parse HEAD 2>/dev/null || echo unknown)"

echo "boba_inspect_ci: candidate=$CANDIDATE_ABS sha256=$CANDIDATE_SHA commit=$CANDIDATE_COMMIT"
echo "boba_inspect_ci: boba_checkout=$BOBA_ABS head=$BOBA_HEAD"
python3 "$BOBA_ABS/tools/compiler_inspect_test.py" \
    --candidate-bin "$CANDIDATE_ABS" \
    --candidate-commit "$CANDIDATE_COMMIT" \
    --evidence "$ROOT/tmp/boba_inspect_evidence.json"

if [ "$FULL_VERIFY" = "1" ]; then
    echo "boba_inspect_ci: running Boba pinned verification (released toolchain.env pin)"
    (
        cd "$BOBA_ABS"
        env -u MTC_BIN -u MT_LANG_COMMIT ./tools/verify.sh
    )
fi
echo "boba_inspect_ci: OK"
