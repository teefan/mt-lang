#!/usr/bin/env bash
# Repository format/lint hygiene.
#
# Checks every tracked Milk Tea source with the current `mtc format` and the
# checked-in `.mt-lint.yml`.  Generated binding modules are included: the
# bindgen/imported-bindings generators already run the tidy formatter, so
# they stay canonical across regeneration.
#
# The position-sensitive diagnostics and conformance fixtures are excluded:
# their expected line/column data is recorded next to the source, so applying
# formatting would change the fixtures, not the product.
#
# Usage:
#   tools/format_lint.sh            # check (default)
#   tools/format_lint.sh --write    # format + apply safe lint fixes
#   tools/format_lint.sh --check    # explicit check
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MTC="${MTC_BIN:-$ROOT/build/stage2/mtc}"
MODE="${1:-check}"

case "$MODE" in
    --check|check) MODE=check ;;
    --write|write) MODE=write ;;
    -h|--help)
        sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    *)
        echo "format_lint: unknown mode '$MODE' (use --check or --write)" >&2
        exit 2
        ;;
esac

[ -x "$MTC" ] || {
    echo "format_lint: compiler not executable: $MTC" >&2
    echo "             build it with tools/bootstrap.sh --fast" >&2
    exit 1
}

cd "$ROOT"
mapfile -t files < <(
    git ls-files '*.mt' |
        grep -vE '^(test/mt/diagnostics/|conformance/)'
)

if [ "${#files[@]}" -eq 0 ]; then
    echo "format_lint: no source files found" >&2
    exit 1
fi

echo "format_lint: ${#files[@]} files"

if [ "$MODE" = write ]; then
    "$MTC" format --write "${files[@]}"
    "$MTC" lint --fix "${files[@]}"
    # A fix can change line shape; normalize once more before the check.
    "$MTC" format --write "${files[@]}"
fi

format_log="$(mktemp)"
lint_log="$(mktemp)"
trap 'rm -f "$format_log" "$lint_log"' EXIT

if ! "$MTC" format --check "${files[@]}" >"$format_log" 2>&1; then
    echo "format_lint: formatting is stale:" >&2
    tail -40 "$format_log" >&2
    exit 1
fi

if ! "$MTC" lint "${files[@]}" >"$lint_log" 2>&1; then
    echo "format_lint: lint is not clean:" >&2
    tail -80 "$lint_log" >&2
    exit 1
fi

echo "format_lint: format and lint clean"
