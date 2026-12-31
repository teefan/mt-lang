#!/usr/bin/env python3
"""Reproducible M5.3A.3 benchmark: inspect_local_binding scaling.

Measures two cubic-risk paths through inspect_local_binding:
- block-map / binding-site construction (many declarations)
- flow snapshot recording (many statements / scope growth)

Cases (N = 1/100/300/500/1000/5000):
  A  let vN = x                    (N decls referencing x)
  B  repeated y = y + x            (fixed locals, N assignment statements)
  C  let vN = 1; return x          (N unrelated decls, only decl+return of x)
  D  let vN = f"#{x}"              (N interpolated refs)

Each measured point builds one MT harness binary, runs a 1-iteration control
(startup+discovery) and a loop harness (adaptive iterations) with independent
timeouts, 3 runs where feasible, and reports medians + peak RSS (VmHWM).
Continues after timeout; never repeats a known-slow case.
"""
from __future__ import annotations

import argparse
import json
import os
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PEAK_RSS = ROOT / "tools" / "peak_rss.py"


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def gen_case(kind: str, n: int) -> tuple[str, int, int, int]:
    """Return (source, select_line, select_col, expected_occurrences)."""
    # x is declared on line 2, col 9 (1-based) in all cases.
    decl_line, decl_col = 2, 9
    if kind == "A":
        # let x = 1; N refs as `let v{i} = x`; return x
        lines = ["function main() -> int:", "    let x = 1"]
        for i in range(n):
            lines.append(f"    let v{i} = x")
        lines.append("    return x")
        expected = 1 + n + 1
    elif kind == "B":
        # fixed locals x,y; N assignments `y = y + x`; return x
        lines = ["function main() -> int:", "    let x = 1", "    var y = 0"]
        for i in range(n):
            lines.append("    y = y + x")
        lines.append("    return x")
        expected = 1 + n + 1
    elif kind == "C":
        # N unrelated decls, only x decl + return x
        lines = ["function main() -> int:", "    let x = 1"]
        for i in range(n):
            lines.append(f"    let v{i} = 1")
        lines.append("    return x")
        expected = 2
    elif kind == "D":
        # interpolated refs
        lines = ["function main() -> int:", "    let x = 1"]
        for i in range(n):
            lines.append(f'    let v{i} = f"#{{x}}"')
        lines.append("    return x")
        expected = 1 + n + 1
    else:
        raise ValueError(kind)
    return "\n".join(lines) + "\n", decl_line, decl_col, expected


def harness_source(source_path: str, line: int, col: int, expected: int, iters: int) -> str:
    return f'''import std.fs as fs
import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.lsp.rename as rename_mod
import mtc.query.binding as binding_query

function main() -> int:
    let source_path = "{source_path}"
    var source = fs.read_text(source_path).expect("read source")
    defer: source.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var overrides = vec.Vec[rename_mod.RenameSourceOverride].create()
    defer: overrides.release()
    var i: ptr_uint = 0
    let iters: ptr_uint = {iters}
    var last_count: ptr_uint = 0
    while i < iters:
        var res = binding_query.inspect_local_binding(
            source.as_str(),
            source_path,
            source_path,
            ".",
            {line},
            {col},
            resolver.Platform.linux,
            "auto",
            roots.as_span(),
            overrides.as_span(),
        )
        if not res.ok:
            res.release()
            return 2
        if not res.complete:
            res.release()
            return 3
        if res.declaration.line != {line} or res.declaration.column != {col}:
            res.release()
            return 4
        if res.selected.line != {line} or res.selected.column != {col}:
            res.release()
            return 5
        last_count = res.occurrences.len()
        res.release()
        i += 1
    if last_count != {expected}:
        return 6
    return 0
'''


def run(cmd: list[str], cwd: Path, env: dict, timeout: int) -> subprocess.CompletedProcess:
    return subprocess.run(
        cmd, cwd=cwd, env=env,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, timeout=timeout,
    )


def measure_once(cmd: list[str], cwd: Path, env: dict, timeout: int) -> dict:
    t0 = time.monotonic()
    try:
        proc = subprocess.Popen(cmd, cwd=cwd, env=env,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True)
        status = None
        rusage = None
        while True:
            try:
                pid, status, rusage = os.wait4(proc.pid, os.WNOHANG)
                if pid != 0:
                    break
            except ChildProcessError:
                status = 0
                rusage = None
                break
            if time.monotonic() - t0 > timeout:
                try:
                    proc.kill()
                except Exception:
                    pass
                try:
                    os.wait4(proc.pid, 0)
                except Exception:
                    pass
                return {"ok": False, "timeout": True, "elapsed_s": round(time.monotonic() - t0, 3)}
            time.sleep(0.02)
        wall = time.monotonic() - t0
        try:
            out = proc.stdout.read() if proc.stdout else ""
        except Exception:
            out = ""
        rc = os.waitstatus_to_exitcode(status) if isinstance(status, int) else (proc.returncode or 0)
        peak_kb = int(rusage.ru_maxrss) if rusage is not None else -1
        if rc != 0:
            return {"ok": False, "timeout": False, "returncode": rc,
                    "elapsed_s": round(wall, 4), "peak_rss_kb": peak_kb,
                    "output": (out or "")[-1200:]}
        return {"ok": True, "elapsed_s": round(wall, 4), "peak_rss_kb": peak_kb}
    except Exception as e:
        return {"ok": False, "timeout": False, "error": str(e)}


def measure(cmd: list[str], cwd: Path, env: dict, runs: int, timeout: int) -> dict:
    samples = []
    for _ in range(runs):
        r = measure_once(cmd, cwd, env, timeout)
        if not r.get("ok"):
            return r
        samples.append(r)
    times = [s["elapsed_s"] for s in samples]
    peaks = [s["peak_rss_kb"] for s in samples]
    return {
        "ok": True,
        "runs": runs,
        "median_s": round(statistics.median(times), 4),
        "min_s": round(min(times), 4),
        "max_s": round(max(times), 4),
        "median_peak_kb": int(statistics.median(peaks)),
        "samples": samples,
    }


def adaptive_iters(control_s: float) -> int:
    # Target ~2-8s loop runtime where possible.
    if control_s <= 0.001:
        return 200
    if control_s <= 0.02:
        return 100
    if control_s <= 0.2:
        return 20
    if control_s <= 2.0:
        return 5
    if control_s <= 10.0:
        return 2
    return 1


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("compiler", help="path to mtc compiler binary")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--timeout", type=int, default=60, help="per-run timeout seconds")
    ap.add_argument("--build-timeout", type=int, default=300)
    ap.add_argument("--cases", default="A,B,C,D")
    ap.add_argument("--sizes", default="1,100,300,500,1000,5000")
    ap.add_argument("--out", default="")
    ap.add_argument("--label", default="")
    ap.add_argument("--max-loop-iters", type=int, default=200)
    args = ap.parse_args()

    compiler = Path(args.compiler).resolve()
    env = os.environ.copy()
    env.setdefault("TMPDIR", str(ROOT / "tmp"))
    (ROOT / "tmp").mkdir(exist_ok=True)

    kinds = [k.strip() for k in args.cases.split(",") if k.strip()]
    sizes = [int(s.strip()) for s in args.sizes.split(",") if s.strip()]

    # Capture compiler identity/flags.
    ver = run([str(compiler), "--version"], ROOT, env, timeout=30)
    compiler_version = ver.stdout.strip() if ver.returncode == 0 else f"(exit {ver.returncode})"

    results = []
    # Track cases that already timed out so we don't repeat known-slow larger N.
    timed_out_keys: set[str] = set()

    for kind in kinds:
        for n in sizes:
            key = f"{kind}:{n}"
            # skip if a smaller size of same kind already timed out
            skip = False
            for prev_n in sizes:
                if prev_n >= n:
                    break
                if f"{kind}:{prev_n}" in timed_out_keys:
                    skip = True
                    break
            # Also skip if this exact class is known slow (larger N after timeout)
            for prev_n in sizes:
                if prev_n < n and f"{kind}:{prev_n}" in timed_out_keys:
                    skip = True
                    break
            if skip:
                row = {"case": kind, "n": n, "skipped": True, "reason": "smaller size timed out"}
                results.append(row)
                print(f"SKIP {key} (smaller size timed out)")
                sys.stdout.flush()
                continue

            print(f"CASE {key} ...")
            sys.stdout.flush()
            case_t0 = time.monotonic()
            with tempfile.TemporaryDirectory(dir=str(ROOT / "tmp")) as td:
                td = Path(td)
                src_text, line, col, expected = gen_case(kind, n)
                src_path = td / "fixture.mt"
                write(src_path, src_text)

                # Build control (1 iter) harness
                control_main = td / "control" / "main.mt"
                write(control_main, harness_source(str(src_path), line, col, expected, 1))
                control_bin = td / "control_bin"
                try:
                    b = run([str(compiler), "build", str(control_main),
                             "-I", str(ROOT / "projects/mtc/src"), "-I", str(ROOT),
                             "--no-cache", "-o", str(control_bin)], ROOT, env=env, timeout=args.build_timeout)
                except subprocess.TimeoutExpired:
                    row = {"case": kind, "n": n, "ok": False, "stage": "build_control", "timeout": True}
                    results.append(row)
                    timed_out_keys.add(key)
                    print(f"  TIMEOUT build control {key}")
                    continue
                if b.returncode != 0:
                    row = {"case": kind, "n": n, "ok": False, "stage": "build_control",
                           "output": b.stdout[-1500:]}
                    results.append(row)
                    print(f"  FAIL build control {key}: rc={b.returncode}")
                    print(b.stdout[-500:])
                    continue

                # Measure control
                control = measure([str(control_bin)], ROOT, env, runs=args.runs, timeout=args.timeout)
                if not control.get("ok"):
                    row = {"case": kind, "n": n, "ok": False, "stage": "control", "control": control,
                           "expected_occurrences": expected}
                    results.append(row)
                    if control.get("timeout"):
                        timed_out_keys.add(key)
                        print(f"  TIMEOUT control {key}")
                    else:
                        print(f"  FAIL control {key}: {control}")
                    sys.stdout.flush()
                    continue

                # Adaptive loop iterations
                iters = min(adaptive_iters(control["median_s"]), args.max_loop_iters)
                if iters < 2:
                    iters = 2
                # For very slow control, use only 2 iterations to bound time.
                if control["median_s"] > 10:
                    iters = 2

                loop_main = td / "loop" / "main.mt"
                write(loop_main, harness_source(str(src_path), line, col, expected, iters))
                loop_bin = td / "loop_bin"
                try:
                    b = run([str(compiler), "build", str(loop_main),
                             "-I", str(ROOT / "projects/mtc/src"), "-I", str(ROOT),
                             "--no-cache", "-o", str(loop_bin)], ROOT, env=env, timeout=args.build_timeout)
                except subprocess.TimeoutExpired:
                    row = {"case": kind, "n": n, "ok": False, "stage": "build_loop", "timeout": True,
                           "control": control}
                    results.append(row)
                    timed_out_keys.add(key)
                    print(f"  TIMEOUT build loop {key}")
                    continue
                if b.returncode != 0:
                    row = {"case": kind, "n": n, "ok": False, "stage": "build_loop",
                           "control": control, "output": b.stdout[-1500:]}
                    results.append(row)
                    print(f"  FAIL build loop {key}: rc={b.returncode}")
                    continue

                loop = measure([str(loop_bin)], ROOT, env, runs=args.runs, timeout=args.timeout)
                row = {
                    "case": kind, "n": n, "ok": loop.get("ok", False),
                    "expected_occurrences": expected,
                    "select": {"line": line, "column": col},
                    "control_1iter": control,
                    "loop_iters": iters,
                    "loop": loop,
                    "wall_s": round(time.monotonic() - case_t0, 3),
                }
                if loop.get("ok"):
                    per_iter_s = max(loop["median_s"] - control["median_s"], 0.0) / max(iters - 1, 1)
                    row["amortized_ms_per_discovery"] = round(per_iter_s * 1000.0, 4)
                    row["amortized_us_per_discovery"] = round(per_iter_s * 1_000_000.0, 2)
                    print(f"  OK {key} expected={expected} control={control['median_s']}s "
                          f"loop={loop['median_s']}s/{iters} peak={loop['median_peak_kb']}KB "
                          f"amortized_ms={row['amortized_ms_per_discovery']}")
                else:
                    if loop.get("timeout"):
                        timed_out_keys.add(key)
                        print(f"  TIMEOUT loop {key} (iters={iters})")
                    else:
                        print(f"  FAIL loop {key}: {loop}")
                results.append(row)
                sys.stdout.flush()

    # Scaling summary
    print("\n=== SCALING SUMMARY ===")
    for kind in kinds:
        rows = [r for r in results if r.get("case") == kind and r.get("ok") and "amortized_ms_per_discovery" in r]
        rows.sort(key=lambda r: r["n"])
        for i in range(1, len(rows)):
            base = rows[i - 1]
            cur = rows[i]
            t_ratio = cur["amortized_ms_per_discovery"] / base["amortized_ms_per_discovery"] if base["amortized_ms_per_discovery"] > 0 else None
            n_ratio = cur["n"] / base["n"] if base["n"] > 0 else None
            print(f"  {kind} {base['n']}->{cur['n']} (n x{n_ratio:.2f}): time x{t_ratio:.2f}  "
                  f"({base['amortized_ms_per_discovery']}ms -> {cur['amortized_ms_per_discovery']}ms)")

    report = {
        "label": args.label,
        "compiler": str(compiler),
        "compiler_version": compiler_version,
        "compiler_flags": "build -I projects/mtc/src -I . --no-cache",
        "runs": args.runs,
        "timeout_s": args.timeout,
        "results": results,
    }
    if args.out:
        out_path = Path(args.out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(report, indent=2) + "\n")
        print(f"REPORT {out_path}")
    print("BENCH_DONE")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
