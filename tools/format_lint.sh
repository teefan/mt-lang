#!/usr/bin/env bash
# Repository format/lint hygiene.
#
# Checks every tracked Milk Tea source with the current `mtc format` and the
# checked-in `.mt-lint.yml`.  Generated binding modules are included: the
# bindgen/imported-bindings generators already run the tidy formatter, so
# they stay canonical across regeneration.
#
# The position-sensitive diagnostics, conformance, and external reflection
# review fixtures are excluded: their expected diagnostics, compile-failure,
# output, and intentionally degenerate compiler-behavior cases are recorded
# next to the source, so formatting or lint fixes would change the fixtures,
# not the product.
#
# Usage:
#   tools/format_lint.sh            # check (default)
#   tools/format_lint.sh --write    # format + apply safe lint fixes
#   tools/format_lint.sh --check    # explicit check
#
#   JOBS=N                          # concurrent compiler processes (default 4,
#                                   # capped at 4: each lint process can peak
#                                   # around a gigabyte)
#
# The file list is split into contiguous chunks (four per job) and each chunk
# runs one compiler process.  Contiguous chunks keep concatenated output in file
# order; the extra chunks let a work queue balance the expensive compiler files
# instead of leaving one static chunk as the tail.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MTC="${MTC_BIN:-$ROOT/build/stage2/mtc}"
MODE="${1:-check}"
JOBS="${JOBS:-4}"

case "$MODE" in
    --check|check) MODE=check ;;
    --write|write) MODE=write ;;
    -h|--help)
        sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    *)
        echo "format_lint: unknown mode '$MODE' (use --check or --write)" >&2
        exit 2
        ;;
esac

case "$JOBS" in
    ''|*[!0-9]*) JOBS=1 ;;
esac
[ "$JOBS" -lt 1 ] 2>/dev/null && JOBS=1
[ "$JOBS" -gt 4 ] && JOBS=4

[ -x "$MTC" ] || {
    echo "format_lint: compiler not executable: $MTC" >&2
    echo "             build it with tools/bootstrap.sh" >&2
    exit 1
}

cd "$ROOT"
mapfile -t files < <(
    git ls-files '*.mt' |
        grep -vE '^(test/mt/diagnostics/|conformance/|test/reflection_review/)' |
        while IFS= read -r path; do
            [ -f "$path" ] && printf '%s\n' "$path"
        done
)

if [ "${#files[@]}" -eq 0 ]; then
    echo "format_lint: no source files found" >&2
    exit 1
fi

echo "format_lint: ${#files[@]} files, ${JOBS} job(s)"

tmp_root="$(mktemp -d)"
trap 'rm -rf "$tmp_root"' EXIT

# One exported chunk runner: read the chunk's file list and run the compiler
# phase over it, keeping the phase's output and status per chunk.
run_one_chunk() {
    local dir="$1" index="$2"
    local name
    printf -v name '%03d' "$index"
    shift 2
    local -a chunk_files=()
    mapfile -t chunk_files < "$dir/list-$name"
    if [ "${#chunk_files[@]}" -eq 0 ]; then
        : > "$dir/part-$name"
        echo 0 > "$dir/rc-$name"
        return 0
    fi
    "$@" "${chunk_files[@]}" > "$dir/part-$name" 2>&1
    echo $? > "$dir/rc-$name"
}
export -f run_one_chunk

# Run one compiler phase over the whole list.  Returns 1 when any chunk failed.
run_chunks() {
    local dir="$1"
    shift
    rm -rf "$dir"
    mkdir -p "$dir"

    local total="${#files[@]}"
    local chunk_count=$((JOBS * 4))
    [ "$chunk_count" -gt "$total" ] && chunk_count="$total"
    local chunk_size=$(( (total + chunk_count - 1) / chunk_count ))
    [ "$chunk_size" -lt 1 ] && chunk_size=1
    chunk_count=$(( (total + chunk_size - 1) / chunk_size ))

    local index=0 start=0 name
    while [ "$start" -lt "$total" ]; do
        printf -v name '%03d' "$index"
        printf '%s\n' "${files[@]:start:chunk_size}" > "$dir/list-$name"
        start=$((start + chunk_size))
        index=$((index + 1))
    done

    printf '%s\n' $(seq 0 $((chunk_count - 1))) \
        | xargs -P "$JOBS" -I{} bash -c 'run_one_chunk "$@"' _ "$dir" {} "$@"

    local rc=0 rc_value
    for index in $(seq 0 $((chunk_count - 1))); do
        printf -v name '%03d' "$index"
        rc_value="$(cat "$dir/rc-$name" 2>/dev/null || echo 1)"
        [ "$rc_value" = 0 ] || rc=1
    done
    return "$rc"
}

dump_parts() {
    local dir="$1" lines="$2"
    local part
    for part in "$dir"/part-*; do
        [ -e "$part" ] || continue
        tail -n "$lines" "$part"
    done
}

if [ "$MODE" = write ]; then
    if ! run_chunks "$tmp_root/format-write-1" "$MTC" format --write; then
        echo "format_lint: format --write failed:" >&2
        dump_parts "$tmp_root/format-write-1" 40 >&2
        exit 1
    fi
    cat "$tmp_root/format-write-1"/part-* 2>/dev/null || true

    if ! run_chunks "$tmp_root/lint-fix" "$MTC" lint --fix; then
        echo "format_lint: lint --fix failed:" >&2
        dump_parts "$tmp_root/lint-fix" 80 >&2
        exit 1
    fi
    cat "$tmp_root/lint-fix"/part-* 2>/dev/null || true

    # A fix can change line shape; normalize once more before the check.
    if ! run_chunks "$tmp_root/format-write-2" "$MTC" format --write; then
        echo "format_lint: format --write failed:" >&2
        dump_parts "$tmp_root/format-write-2" 40 >&2
        exit 1
    fi
    cat "$tmp_root/format-write-2"/part-* 2>/dev/null || true
fi

if ! run_chunks "$tmp_root/format-check" "$MTC" format --check; then
    echo "format_lint: formatting is stale:" >&2
    dump_parts "$tmp_root/format-check" 40 >&2
    exit 1
fi

if ! run_chunks "$tmp_root/lint-check" "$MTC" lint; then
    echo "format_lint: lint is not clean:" >&2
    dump_parts "$tmp_root/lint-check" 80 >&2
    exit 1
fi

echo "format_lint: format and lint clean"
