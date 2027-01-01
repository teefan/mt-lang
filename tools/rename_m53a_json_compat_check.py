#!/usr/bin/env python3
"""M5.3A.1: rename JSON compatibility regression (differential vs main).

Compares complete normalized JSON (target, diagnostics, edits, source hash,
plan_id, status, ok, complete, mode, evidence, validation, diff) for the
review repros plus success/collision controls.  Normalizes only genuinely
environment-dependent fields (compiler version/target).

Usage:
  python3 -BO tools/rename_m53a_json_compat_check.py ./tmp/mtc-dev [--reference ./tmp/mtc-main-dev]
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile

NORM_FIELDS = {"compiler"}  # version/target depend on build; compare structurally absent


def normalize(obj):
    if isinstance(obj, dict):
        out = {}
        for k, v in obj.items():
            if k in NORM_FIELDS:
                continue
            out[k] = normalize(v)
        return out
    if isinstance(obj, list):
        return [normalize(v) for v in obj]
    return obj


def run_rename(exe, cwd, path, line, col, new_name):
    cmd = [exe, "rename", path, str(line), str(col), new_name, "--format", "json"]
    p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    out = p.stdout.strip()
    if not out:
        return None, p.returncode, p.stderr
    try:
        return json.loads(out), p.returncode, p.stderr
    except Exception as e:
        return {"_parse_error": str(e), "_raw": out}, p.returncode, p.stderr


def case(name, source, args, expected_norm):
    return {"name": name, "source": source, "args": args, "expected": expected_norm}


# Expected normalized JSON captured from main (2678c1154) on the review repros.
# Compiler field normalized away.
CASES = [
    case(
        "A_param_unsupported_target_keeps_clicked_metadata",
        "function f(x: int) -> int:\n    return x\n",
        # rename score.mt 2 12 y
        (2, 12, "y"),
        {
            "schema": "mtc.rename.v1",
            "ok": False,
            "complete": False,
            "mode": "preview",
            "status": "refused",
            "target": {
                "kind": "local-binding",
                "name": "x",
                "module": "score",
                "path": "score.mt",
                "line": 2,
                "column": 12,
                "length": 1,
            },
            "new_name": "y",
            "original_sha256": None,  # filled at runtime
            "plan_id": None,
            "edits": [],
            "diff": "",
            "evidence": [],
            "validation": {
                "performed": False,
                "parse": "failed",
                "bindings": "failed",
                "types": "failed",
                "diagnostics": "failed",
                "detail": "",
            },
            "diagnostics": [
                {
                    "path": "score.mt",
                    "line": 2,
                    "column": 12,
                    "length": 0,
                    "severity": "error",
                    "code": "rename/unsupported-target",
                    "message": "target is a parameter or a non-local binding; M5.1 renames let/var locals only",
                }
            ],
        },
    ),
    case(
        "B_incomplete_graph_keeps_decl_target_metadata",
        "import missing\n\nfunction main() -> int:\n    let total = 3\n    return total\n",
        # rename 4 9 sum
        (4, 9, "sum"),
        {
            "schema": "mtc.rename.v1",
            "ok": False,
            "complete": False,
            "mode": "preview",
            "status": "refused",
            "target": {
                "kind": "local-binding",
                "name": "total",
                "module": "score",
                "path": "score.mt",
                "line": 4,
                "column": 9,
                "length": 5,
            },
            "new_name": "sum",
            "original_sha256": None,
            "plan_id": None,
            "edits": [],
            "diff": "",
            "evidence": [],
            "validation": {
                "performed": False,
                "parse": "failed",
                "bindings": "failed",
                "types": "failed",
                "diagnostics": "failed",
                "detail": "",
            },
            "diagnostics": [
                {
                    "path": "score.mt",
                    "line": 4,
                    "column": 9,
                    "length": 0,
                    "severity": "error",
                    "code": "rename/incomplete-graph",
                    "message": "required dependency evidence is unavailable; resolve imports/modules and run preview again",
                }
            ],
        },
    ),
    case(
        "C_same_name_keeps_clicked_metadata_and_empty_module",
        "function main() -> int:\n    let total = 3\n    return total\n",
        # rename 3 13 total (use site)
        (3, 13, "total"),
        {
            "schema": "mtc.rename.v1",
            "ok": False,
            "complete": False,
            "mode": "preview",
            "status": "refused",
            "target": {
                "kind": "local-binding",
                "name": "total",
                "module": "",
                "path": "score.mt",
                "line": 3,
                "column": 13,
                "length": 5,
            },
            "new_name": "total",
            "original_sha256": None,
            "plan_id": None,
            "edits": [],
            "diff": "",
            "evidence": [],
            "validation": {
                "performed": False,
                "parse": "failed",
                "bindings": "failed",
                "types": "failed",
                "diagnostics": "failed",
                "detail": "",
            },
            "diagnostics": [
                {
                    "path": "score.mt",
                    "line": 3,
                    "column": 13,
                    "length": 0,
                    "severity": "error",
                    "code": "rename/same-name",
                    "message": "new name is identical to the current name",
                }
            ],
        },
    ),
]


def fill_expected_hash(expected, actual):
    # sha256 is deterministic over the source; pin it from the actual run
    # but only if it is a well-formed sha256 (64 hex chars) and matches
    # across reference/candidate. We copy actual's hash into expected for
    # comparison of other fields, then separately assert hash equality
    # when doing reference diff.
    exp = json.loads(json.dumps(expected))
    if exp.get("original_sha256") is None and isinstance(actual, dict):
        exp["original_sha256"] = actual.get("original_sha256")
    return exp


def diff_json(expected, actual, path="$"):
    diffs = []
    if type(expected) != type(actual):
        diffs.append(f"{path}: type {type(expected).__name__} != {type(actual).__name__} ({expected!r} != {actual!r})")
        return diffs
    if isinstance(expected, dict):
        keys = sorted(set(expected.keys()) | set(actual.keys()))
        for k in keys:
            if k not in expected:
                diffs.append(f"{path}.{k}: unexpected key {actual[k]!r}")
            elif k not in actual:
                diffs.append(f"{path}.{k}: missing key (expected {expected[k]!r})")
            else:
                diffs.extend(diff_json(expected[k], actual[k], f"{path}.{k}"))
        return diffs
    if isinstance(expected, list):
        if len(expected) != len(actual):
            diffs.append(f"{path}: len {len(expected)} != {len(actual)}")
        for i, (e, a) in enumerate(zip(expected, actual)):
            diffs.extend(diff_json(e, a, f"{path}[{i}]"))
        return diffs
    if expected != actual:
        diffs.append(f"{path}: {expected!r} != {actual!r}")
    return diffs


def main():
    if len(sys.argv) < 2:
        print("usage: rename_m53a_json_compat_check.py CANDIDATE [--reference MAIN]", file=sys.stderr)
        return 2
    cand = os.path.abspath(sys.argv[1])
    ref = None
    args = sys.argv[2:]
    if "--reference" in args:
        i = args.index("--reference")
        ref = os.path.abspath(args[i + 1])

    failures = 0
    with tempfile.TemporaryDirectory(prefix="mt-rename-m53a-") as td:
        # write sources
        sources = {}
        for c in CASES:
            name = "score.mt"
            # each case uses its own dir to avoid module-name confusion
            cdir = os.path.join(td, c["name"])
            os.makedirs(cdir, exist_ok=True)
            path = os.path.join(cdir, name)
            with open(path, "w") as f:
                f.write(c["source"])
            sources[c["name"]] = (cdir, path)

        for c in CASES:
            cdir, path = sources[c["name"]]
            line, col, new_name = c["args"]
            actual, rc, stderr = run_rename(cand, cdir, "score.mt", line, col, new_name)
            if actual is None:
                print(f"FAIL {c['name']}: no JSON output rc={rc} stderr={stderr.strip()}")
                failures += 1
                continue
            norm_actual = normalize(actual)
            expected = fill_expected_hash(c["expected"], actual)

            # Also verify hash is a 64-hex sha256 and stable.
            h = actual.get("original_sha256")
            if not isinstance(h, str) or len(h) != 64:
                print(f"FAIL {c['name']}: original_sha256 missing/malformed: {h!r}")
                failures += 1

            if ref:
                ref_obj, ref_rc, ref_err = run_rename(ref, cdir, "score.mt", line, col, new_name)
                if ref_obj is None:
                    print(f"FAIL {c['name']}: reference produced no JSON rc={ref_rc} stderr={ref_err.strip()}")
                    failures += 1
                    continue
                # Full normalized differential
                norm_ref = normalize(ref_obj)
                diffs = diff_json(norm_ref, norm_actual, "$")
                if diffs:
                    print(f"FAIL {c['name']}: candidate differs from reference (main)")
                    for d in diffs[:40]:
                        print("  " + d)
                    failures += 1
                else:
                    # also pin hash equality
                    if actual.get("original_sha256") != ref_obj.get("original_sha256"):
                        print(f"FAIL {c['name']}: sha256 differs from reference")
                        failures += 1
                    else:
                        print(f"ok   {c['name']} (matches reference)")
                continue

            diffs = diff_json(expected, norm_actual, "$")
            if diffs:
                print(f"FAIL {c['name']}")
                for d in diffs[:40]:
                    print("  " + d)
                failures += 1
            else:
                print(f"ok   {c['name']}")

        # Controls (success + collision) - run against candidate only, assert key invariants.
        # Success control: rename local total -> sum
        cdir = os.path.join(td, "control_success")
        os.makedirs(cdir, exist_ok=True)
        with open(os.path.join(cdir, "score.mt"), "w") as f:
            f.write("function main() -> int:\n    let total = 3\n    return total\n")
        actual, rc, _ = run_rename(cand, cdir, "score.mt", 2, 9, "sum")
        if not actual or not actual.get("ok") or actual.get("status") not in ("change-proposed", "planned"):
            print(f"FAIL control_success: expected ok change-proposed, got {actual and actual.get('status')} rc={rc}")
            failures += 1
        else:
            edits = actual.get("edits") or []
            tgt = actual.get("target", {})
            if len(edits) != 2:
                print(f"FAIL control_success: expected 2 edits, got {len(edits)}")
                failures += 1
            elif tgt.get("line") != 2 or tgt.get("column") != 9 or tgt.get("length") != 5:
                print(f"FAIL control_success: bad target {tgt}")
                failures += 1
            elif not actual.get("plan_id") or not actual.get("original_sha256"):
                print(f"FAIL control_success: missing plan_id/hash")
                failures += 1
            else:
                print("ok   control_success")

        # Collision control
        cdir = os.path.join(td, "control_collision")
        os.makedirs(cdir, exist_ok=True)
        with open(os.path.join(cdir, "score.mt"), "w") as f:
            f.write("function main() -> int:\n    let total = 3\n    let sum = 4\n    return total + sum\n")
        actual, rc, _ = run_rename(cand, cdir, "score.mt", 2, 9, "sum")
        if not actual or actual.get("ok") or actual.get("status") != "refused":
            print(f"FAIL control_collision: expected refused, got {actual and actual.get('status')}")
            failures += 1
        else:
            diags = actual.get("diagnostics") or []
            if not diags or diags[0].get("code") != "rename/collision":
                print(f"FAIL control_collision: expected collision diag, got {diags}")
                failures += 1
            else:
                print("ok   control_collision")

    if failures:
        print(f"\n{failures} failure(s)")
        return 1
    print("\nAll M5.3A JSON compatibility checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
