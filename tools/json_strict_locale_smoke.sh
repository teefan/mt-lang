#!/usr/bin/env bash
# Locale-independence smoke test for the native strict JSON module.
# Usage: tools/json_strict_locale_smoke.sh [PATH_TO_MTC] [LOCALE...]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BIN="${1:-$ROOT/build/stage2/mtc}"
if [ $# -gt 0 ]; then
    shift
fi
if [ ! -x "$BIN" ]; then
    echo "json_strict_locale_smoke: compiler not executable: $BIN" >&2
    exit 1
fi
MTC="$(cd "$(dirname "$BIN")" && pwd)/$(basename "$BIN")"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mtc-json-locale.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

cat >"$TMP_DIR/locale_bind.mt" <<'MT'
external

include "locale.h"

external function setlocale(category: int, locale: cstr) -> cstr?
MT

cat >"$TMP_DIR/probe.mt" <<'MT'
import locale_bind as loc
import std.json.strict as strict
import std.mem.arena as arena
import std.stdio as io
import std.string as string

public function main(args: span[str]) -> int:
    if args.len < 2:
        return 2
    let locale_name = unsafe: read(args.data + 1)
    var space = arena.create(locale_name.len + 1)
    defer: space.release()
    let c_locale = space.to_cstr(locale_name)
    if loc.setlocale(6, c_locale) == null:
        return 3
    let input = "[1.23456789,1.0,-0.0,1000.0,0.0015,1e20]"
    var value = strict.parse(input) else as failure:
        failure.release()
        return 1
    defer: value.release()
    var rendered = strict.render(value) else as failure:
        failure.release()
        return 1
    defer: rendered.release()
    if not rendered.as_str().equal("[1.23456789,1.0,-0.0,1e+03,0.0015,1e+20]"):
        return 1
    return 0
MT

"$MTC" build "$TMP_DIR/probe.mt" -I "$TMP_DIR" -I "$ROOT" --no-cache -o "$TMP_DIR/probe" >/dev/null

if [ $# -gt 0 ]; then
    LOCALES=("$@")
else
    LOCALES=(de_DE.utf8 de_DE.UTF-8 fr_FR.utf8 fr_FR.UTF-8)
fi

TESTED=0
for locale_name in "${LOCALES[@]}"; do
    set +e
    "$TMP_DIR/probe" "$locale_name"
    rc=$?
    set -e
    if [ "$rc" -eq 3 ]; then
        continue
    fi
    if [ "$rc" -ne 0 ]; then
        echo "json_strict_locale_smoke: failed under locale $locale_name (exit $rc)" >&2
        exit 1
    fi
    echo "ok   - strict JSON parse/render locale-independent under $locale_name"
    TESTED=$((TESTED + 1))
done
if [ "$TESTED" -eq 0 ]; then
    echo "skip - none of the decimal-comma test locales are installed"
    exit 0
fi
echo "json_strict_locale_smoke: OK ($TESTED locale(s))"
