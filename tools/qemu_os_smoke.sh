#!/usr/bin/env bash
# qemu_os_smoke.sh — build and boot the committed freestanding OS smoke kernel.
#
# The fixture at test/os/qemu-kernel is a real 64-bit Multiboot kernel with no
# C `main`: boot.S enters long mode using Milk Tea-owned page tables/stack and
# calls the exported `kernel_main`.  The kernel exercises atomics, volatile
# MMIO, `@[interrupt]`, bounds checks, `std.rt`, data section/alignment/used
# attributes, `@[link_name]` data aliases, `external var` (same- and
# cross-module) and linker-script symbols, then prints `TESTS OK` over COM1.
#
# Usage:
#   tools/qemu_os_smoke.sh [--mtc PATH] [--cc COMPILER] [--profile debug|release]
#                          [--split] [--single-file] [--tcg] [--keep DIR]
#
# Defaults: MTC_BIN env, else build/stage2/mtc, else tmp/mtc-dev, else `mtc`;
# CC env or `cc`; profile `release`; object mode (cc-style module units);
# hardware KVM when /dev/kvm is available.  --single-file selects the
# monolithic fixed-point path; --split is accepted as a compatibility alias.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MTC="${MTC_BIN:-}"
CC="${CC:-cc}"
PROFILE="release"
SPLIT=1
USE_TCG=0
KEEP_DIR=""

while [ $# -gt 0 ]; do
    case "$1" in
        --mtc) MTC="${2:-}"; shift 2 ;;
        --cc) CC="${2:-}"; shift 2 ;;
        --profile) PROFILE="${2:-}"; shift 2 ;;
        --split) SPLIT=1; shift ;;
        --single-file) SPLIT=0; shift ;;
        --tcg) USE_TCG=1; shift ;;
        --keep) KEEP_DIR="${2:-}"; shift 2 ;;
        -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "qemu_os_smoke: unknown option $1" >&2; exit 2 ;;
    esac
done

case "$PROFILE" in
    debug|release) ;;
    *) echo "qemu_os_smoke: --profile must be debug or release" >&2; exit 2 ;;
esac

if [ -z "$MTC" ]; then
    if [ -x "$ROOT/build/stage2/mtc" ]; then
        MTC="$ROOT/build/stage2/mtc"
    elif [ -x "$ROOT/tmp/mtc-dev" ]; then
        MTC="$ROOT/tmp/mtc-dev"
    else
        MTC="$(command -v mtc || true)"
    fi
fi
[ -n "$MTC" ] && [ -x "$MTC" ] || {
    echo "qemu_os_smoke: compiler not found (pass --mtc PATH or set MTC_BIN)" >&2
    exit 2
}

for tool in qemu-system-x86_64 objcopy nm timeout; do
    command -v "$tool" >/dev/null 2>&1 || {
        echo "qemu_os_smoke: missing required tool: $tool" >&2
        exit 2
    }
done
command -v "$CC" >/dev/null 2>&1 || {
    echo "qemu_os_smoke: C compiler not found: $CC" >&2
    exit 2
}

if [ -n "$KEEP_DIR" ]; then
    mkdir -p "$KEEP_DIR"
    WORK="$KEEP_DIR"
else
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/mtc_qemu_os.XXXXXX")"
    trap 'rm -rf "$WORK"' EXIT
fi

KERNEL="$WORK/kernel.elf"
KERNEL32="$WORK/kernel32.elf"
SERIAL="$WORK/serial.log"
BUILD_LOG="$WORK/build.log"

build_cmd=("$MTC" build "$ROOT/test/os/qemu-kernel" --cc "$CC" --profile "$PROFILE" --no-cache --verify-ir -o "$KERNEL")
if [ "$SPLIT" -eq 0 ]; then
    build_cmd+=(--single-file)
fi
if ! "${build_cmd[@]}" >"$BUILD_LOG" 2>&1; then
    echo "qemu_os_smoke: build failed:" >&2
    tail -80 "$BUILD_LOG" >&2
    exit 1
fi

undefined="$(nm -u "$KERNEL" 2>/dev/null || true)"
if [ -n "$undefined" ]; then
    echo "qemu_os_smoke: kernel has undefined symbols:" >&2
    printf '%s\n' "$undefined" >&2
    exit 1
fi
if nm "$KERNEL" | awk '$3 == "main" { found = 1 } END { exit !found }'; then
    echo "qemu_os_smoke: freestanding kernel unexpectedly defines a C main symbol" >&2
    exit 1
fi
required_symbols=(
    kernel_main boot_page_tables kernel_stack asm_boot_magic asm_main_magic
    exported_global used_only_marker kept_ro_marker kept_rw_marker
)
for sym in "${required_symbols[@]}"; do
    if ! nm "$KERNEL" | awk '{ print $3 }' | grep -Eq "(^|_)${sym}$"; then
        echo "qemu_os_smoke: expected symbol missing: $sym" >&2
        nm "$KERNEL" | grep -E 'kernel_main|boot_page_tables|kernel_stack|asm_|exported_global|used_only_marker|kept_' >&2 || true
        exit 1
    fi
done

objcopy -O elf32-i386 "$KERNEL" "$KERNEL32"

if [ "$USE_TCG" -eq 0 ] && [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
    accel_args=(-accel kvm -cpu host)
else
    accel_args=(-accel tcg -cpu max)
fi

rm -f "$SERIAL"
set +e
timeout 20 qemu-system-x86_64 "${accel_args[@]}" -M q35 -m 128 \
    -display none -monitor none -serial "file:$SERIAL" -no-reboot \
    -device isa-debug-exit,iobase=0x501,iosize=0x03 -kernel "$KERNEL32" \
    >/dev/null 2>"$WORK/qemu.err"
qrc=$?
set -e
# isa-debug-exit encodes a guest exit code of 0 as host status 1.
if [ "$qrc" -ne 1 ] || ! grep -qx 'BOOT' "$SERIAL" 2>/dev/null || ! grep -qx 'TESTS OK' "$SERIAL" 2>/dev/null; then
    echo "qemu_os_smoke: kernel boot failed (qemu status $qrc)" >&2
    if [ -f "$SERIAL" ]; then
        echo "--- serial ---" >&2
        cat "$SERIAL" >&2
    fi
    if [ -s "$WORK/qemu.err" ]; then
        echo "--- qemu stderr ---" >&2
        cat "$WORK/qemu.err" >&2
    fi
    exit 1
fi

echo "qemu_os_smoke: ok (BOOT / TESTS OK; cc=$CC profile=$PROFILE split=$SPLIT accel=${accel_args[1]})"
