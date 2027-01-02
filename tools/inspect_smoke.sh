#!/usr/bin/env bash
# End-to-end CLI contract smoke test for `mtc inspect` (mtc.inspect.v1).
#
# Usage: tools/inspect_smoke.sh [PATH_TO_MTC]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BIN="${1:-$ROOT/build/stage2/mtc}"
if [ ! -x "$BIN" ]; then
    echo "inspect_smoke: compiler not executable: $BIN" >&2
    exit 1
fi
MTC="$(cd "$(dirname "$BIN")" && pwd)/$(basename "$BIN")"

TMP_ROOT="${TMPDIR:-/tmp}"
TMP_DIR="$(mktemp -d "$TMP_ROOT/mtc-inspect-smoke.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

fail() {
    echo "inspect_smoke: $*" >&2
    exit 1
}

expect_command_failure() {
    local label="$1"
    shift
    local out="$TMP_DIR/${label}.out"
    local err="$TMP_DIR/${label}.err"
    if "$@" >"$out" 2>"$err"; then
        fail "$label unexpectedly succeeded"
    fi
    if [ -s "$out" ]; then
        fail "$label emitted stdout on failure"
    fi
    if [ ! -s "$err" ]; then
        fail "$label emitted no stderr diagnostic"
    fi
}

# CLI discovery and help.
"$MTC" help inspect | grep -q "mtc inspect PATH|PACKAGE \[--format json\]"
"$MTC" help --json | grep -q '"name":"inspect"'
"$MTC" inspect --help | grep -q "mtc.inspect.v1"

# Checked example output.
MT_LANG_COMMIT=unknown "$MTC" inspect test/inspect/example.mt -I test/inspect --format json \
    >"$TMP_DIR/example.json" 2>"$TMP_DIR/example.err"
if [ -s "$TMP_DIR/example.err" ]; then
    fail "successful inspect wrote stderr"
fi
diff -u test/inspect/example.inspect.json "$TMP_DIR/example.json"

# Determinism across two checkout roots with identical inputs.
mkdir -p "$TMP_DIR/root-a" "$TMP_DIR/root-b"
cp test/inspect/example.mt "$TMP_DIR/root-a/example.mt"
cp test/inspect/example.mt "$TMP_DIR/root-b/example.mt"
MT_LANG_COMMIT=unknown "$MTC" inspect "$TMP_DIR/root-a/example.mt" -I "$TMP_DIR/root-a" --format json >"$TMP_DIR/a.json"
MT_LANG_COMMIT=unknown "$MTC" inspect "$TMP_DIR/root-b/example.mt" -I "$TMP_DIR/root-b" --format json >"$TMP_DIR/b.json"
diff -u "$TMP_DIR/a.json" "$TMP_DIR/b.json"

# Package directory resolution (entry from package.toml + source_root).
mkdir -p "$TMP_DIR/pkg/src/demo"
cat >"$TMP_DIR/pkg/package.toml" <<'EOF'
[package]
name = "inspect_pkg"
version = "0.1.0"
source_root = "src"

[build]
entry = "src/main.mt"
EOF
cat >"$TMP_DIR/pkg/src/demo/types.mt" <<'EOF'
public struct Health:
    current: int
EOF
cat >"$TMP_DIR/pkg/src/main.mt" <<'EOF'
import demo.types as demo
public struct Holder:
    health: demo.Health
EOF
"$MTC" inspect "$TMP_DIR/pkg" --format json >"$TMP_DIR/pkg.json" 2>"$TMP_DIR/pkg.err"
if [ -s "$TMP_DIR/pkg.err" ]; then
    fail "package inspect wrote stderr"
fi
grep -q '"root_module":"main"' "$TMP_DIR/pkg.json"
grep -q '"path":"src/main.mt"' "$TMP_DIR/pkg.json"
grep -q '"name":"demo.types"' "$TMP_DIR/pkg.json"
grep -q '"qualified_name":"demo.types.Health"' "$TMP_DIR/pkg.json"

# Library package directory resolution without [build] entry.
mkdir -p "$TMP_DIR/libpkg/src"
cat >"$TMP_DIR/libpkg/package.toml" <<'EOF'
[package]
name = "inspect_lib"
version = "0.1.0"
kind = "library"
source_root = "src"
EOF
cat >"$TMP_DIR/libpkg/src/helper.mt" <<'EOF'
public function twice(x: int) -> int:
    return x * 2
EOF
cat >"$TMP_DIR/libpkg/src/z_extra.mt" <<'EOF'
public function extra_value() -> int:
    return 7
EOF
"$MTC" inspect "$TMP_DIR/libpkg" --format json >"$TMP_DIR/libpkg.json" 2>"$TMP_DIR/libpkg.err"
if [ -s "$TMP_DIR/libpkg.err" ]; then
    fail "library package inspect wrote stderr"
fi
grep -q '"root_module":"helper"' "$TMP_DIR/libpkg.json"
grep -q '"qualified_name":"helper.twice"' "$TMP_DIR/libpkg.json"
grep -q '"name":"z_extra","path":"src/z_extra.mt"' "$TMP_DIR/libpkg.json"
grep -q '"qualified_name":"z_extra.extra_value"' "$TMP_DIR/libpkg.json"

# Malformed CLI options and usage errors.
expect_command_failure bad-format "$MTC" inspect test/inspect/example.mt --format yaml
expect_command_failure missing-format-value "$MTC" inspect test/inspect/example.mt --format
expect_command_failure unknown-option "$MTC" inspect test/inspect/example.mt --bogus
expect_command_failure missing-path "$MTC" inspect
expect_command_failure extra-path "$MTC" inspect test/inspect/example.mt test/inspect/example.mt --format json
grep -q "must be json" "$TMP_DIR/bad-format.err"
grep -q "requires a value" "$TMP_DIR/missing-format-value.err"
grep -q "unknown option" "$TMP_DIR/unknown-option.err"

# Semantic/load/attribute validation failures: empty stdout and structured stderr.
cat >"$TMP_DIR/bad_attr.mt" <<'EOF'
public attribute[field] boba_range(min: int, max: int)
public struct Bad:
    @[boba_range(min = "zero", max = 10)]
    value: int
EOF
cat >"$TMP_DIR/missing_import.mt" <<'EOF'
import no.such.module as missing
public function main() -> int:
    return 0
EOF
cat >"$TMP_DIR/semantic.mt" <<'EOF'
public struct Dup:
    value: int
public struct Dup:
    other: int
EOF
expect_command_failure attr-type "$MTC" inspect "$TMP_DIR/bad_attr.mt" --format json
grep -q "error\[inspect/attribute-type\]" "$TMP_DIR/attr-type.err"
expect_command_failure missing-import "$MTC" inspect "$TMP_DIR/missing_import.mt" --format json
grep -q "error\[module/error\]" "$TMP_DIR/missing-import.err"
expect_command_failure semantic "$MTC" inspect "$TMP_DIR/semantic.mt" --format json
grep -q "error\[sema/error\]" "$TMP_DIR/semantic.err"

# Unknown attribute and unsupported attribute argument expression diagnostics.
cat >"$TMP_DIR/unknown_attr.mt" <<'EOF'
public struct Thing:
    @[missing_attr]
    value: int
EOF
expect_command_failure unknown-attr "$MTC" inspect "$TMP_DIR/unknown_attr.mt" --format json
grep -q "error\[inspect/unknown-attribute\]" "$TMP_DIR/unknown-attr.err"

cat >"$TMP_DIR/expr_attr.mt" <<'EOF'
public attribute[field] marker(value: int)
public struct Thing:
    @[marker(value = 1 + 2)]
    value: int
EOF
expect_command_failure expr-attr "$MTC" inspect "$TMP_DIR/expr_attr.mt" --format json
grep -q "error\[inspect/attribute-value\]" "$TMP_DIR/expr-attr.err"

# Inspection is read-only with respect to the project tree on both success and
# failure; it must not create or overwrite generated artifacts.
mkdir -p "$TMP_DIR/readonly"
cp -R "$TMP_DIR/pkg/." "$TMP_DIR/readonly/"
cp "$TMP_DIR/bad_attr.mt" "$TMP_DIR/readonly/src/bad_attr.mt"
before="$(find "$TMP_DIR/readonly" -type f -print0 | sort -z | xargs -0 sha256sum)"
"$MTC" inspect "$TMP_DIR/readonly/src/main.mt" --format json >"$TMP_DIR/readonly-ok.json"
expect_command_failure readonly-fail "$MTC" inspect "$TMP_DIR/readonly/src/bad_attr.mt" --format json
after="$(find "$TMP_DIR/readonly" -type f -print0 | sort -z | xargs -0 sha256sum)"
if [ "$before" != "$after" ]; then
    fail "inspection modified project files"
fi

echo "inspect smoke OK"
