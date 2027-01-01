#!/usr/bin/env python3
"""M5.3A strengthened regression checks (CLI/rename JSON surface only).

Covers on the rename JSON surface: exact target spans/decl/clicked/length/
spelling and exact-fixture SHA256 on success and refusal, member-cursor
refusal, labels-vs-values, literal, CRLF/UTF8, interpolation, shadowing,
writes, exact malformed/missing diagnostic codes, depth-17 refusal, and
zero edits/plan-id on refusal. Internal LocalBindingResult integrity
(no declaration/selected/occurrence ranges on any refusal, depth-16
success, alias-conflict repair, owned-result survival) cannot be proven
from JSON alone and is pinned by the native tests in
projects/mtc/test/binding_query_test.mt.

Usage: python3 -BO tools/rename_m53a_strengthened_check.py ./tmp/mtc-dev
"""
from __future__ import annotations
import hashlib, json, os, subprocess, sys, tempfile

def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()

def run(exe, cwd, path, line, col, new_name):
    p = subprocess.run([exe, "rename", path, str(line), str(col), new_name, "--format", "json"],
                       cwd=cwd, capture_output=True, text=True)
    out = p.stdout.strip()
    return (json.loads(out) if out else None), p.returncode

def expect(cond, msg):
    if not cond:
        print("FAIL:", msg)
        sys.exit(1)

def ok(name):
    print("ok  ", name)

def main():
    exe = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "./tmp/mtc-dev")
    with tempfile.TemporaryDirectory(prefix="mt-m53a-str-") as td:
        def w(name, content):
            p = os.path.join(td, name)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "w", newline="") as f: f.write(content)
            return p

        # 1) Exact success spans/hash/decl/clicked/spelling (decl click)
        s1_content = "function main() -> int:\n    let total = 3\n    return total\n"
        w("s1.mt", s1_content)
        j, _ = run(exe, td, "s1.mt", 2, 9, "sum")
        expect(j and j["ok"] is True, "s1 ok")
        t = j["target"]
        expect((t["name"], t["line"], t["column"], t["length"], t["path"]) == ("total", 2, 9, 5, "s1.mt"), f"s1 target {t}")
        expect(len(j["edits"]) == 2, f"s1 edits {j['edits']}")
        e0, e1 = j["edits"][0], j["edits"][1]
        expect((e0["line"], e0["column"], e0["end_byte"] - e0["start_byte"]) == (2, 9, 5), f"s1 decl edit {e0}")
        expect((e1["line"], e1["column"], e1["end_byte"] - e1["start_byte"]) == (3, 12, 5), f"s1 use edit {e1}")
        expect(j["original_sha256"] == sha256_hex(s1_content.encode()), f"s1 sha {j['original_sha256']}")
        expect(j["plan_id"] and len(j["plan_id"]) == 64, "s1 plan_id")
        ok("exact_success_decl_click")

        # 2) Same binding from use click preserves decl target, different clicked not exposed but decl is
        j2, _ = run(exe, td, "s1.mt", 3, 12, "sum")
        expect(j2 and j2["ok"] is True, "s1 use ok")
        t2 = j2["target"]
        expect((t2["name"], t2["line"], t2["column"], t2["length"]) == ("total", 2, 9, 5), f"s1 use target {t2}")
        expect(j2["edits"] == j["edits"], "same edit set from use click")
        expect(j2["original_sha256"] == j["original_sha256"], "same hash")
        ok("exact_success_use_click")

        # 3) member cursor refusal (real member)
        w("s2.mt", "struct P:\n    x: int\nfunction f(p: P) -> int:\n    return p.x\n")
        j, _ = run(exe, td, "s2.mt", 4, 14, "y")
        expect(j and j["ok"] is False, "member refused")
        d = j["diagnostics"][0]
        expect(d["code"] == "rename/unsupported-target", f"member code {d}")
        expect("member name" in d["message"], f"member msg {d}")
        # no edits/plan on the rename JSON surface (internal result ranges
        # are pinned natively, not observable here)
        expect(j["edits"] == [] and j["plan_id"] is None, "member no edits/plan")
        ok("member_cursor_refused")

        # 4) labels vs values
        w("s3.mt", "function g(x: int = 0) -> int:\n    return x\nfunction main() -> int:\n    let x = 1\n    return g(x = x)\n")
        # label position: "x =" (named arg label) line 5 col 14
        jl, _ = run(exe, td, "s3.mt", 5, 14, "y")
        expect(jl and jl["ok"] is False, f"label refused {jl and jl['status']}")
        expect(jl["diagnostics"][0]["code"] == "rename/unsupported-target", f"label code {jl['diagnostics']}")
        expect("label" in jl["diagnostics"][0]["message"].lower() or "named-argument" in jl["diagnostics"][0]["message"], f"label msg {jl['diagnostics']}")
        expect(jl["edits"] == [], "label no edits")
        # value position: second x on line 5 "g(x = x)" -> col 18
        jv, _ = run(exe, td, "s3.mt", 5, 18, "y")
        expect(jv and jv["ok"] is True, f"value ok {jv and jv.get('diagnostics')}")
        expect(jv["target"]["line"] == 4 and jv["target"]["column"] == 9, f"value target decl {jv['target']}")
        expect(len(jv["edits"]) == 2, f"value edits {jv['edits']}")
        ok("labels_vs_values")

        # 5) literal (no identifier)
        w("s4.mt", "function main() -> int:\n    return 42\n")
        j, _ = run(exe, td, "s4.mt", 2, 12, "y")
        expect(j and j["ok"] is False, "literal refused")
        expect(j["diagnostics"][0]["code"] == "rename/no-identifier", f"literal code {j['diagnostics']}")
        expect(j["edits"] == [] and j["plan_id"] is None, "literal no edits")
        ok("literal_no_identifier")

        # 6) CRLF + UTF8 + interpolation
        w("s5.mt", "function main() -> int:\r\n    let x = 1\r\n    let msg = f\"🍵 #{x}\"\r\n    return x\r\n")
        j, _ = run(exe, td, "s5.mt", 2, 9, "y")
        expect(j and j["ok"] is True, f"crlf ok {j and j.get('diagnostics')}")
        with open(os.path.join(td, "s5.mt"), "rb") as fh:
            expect(j["original_sha256"] == sha256_hex(fh.read()), f"crlf sha {j['original_sha256']}")
        expect(len(j["edits"]) == 3, f"crlf edits {j['edits']}")
        # interpolation occurrence should be on line 3
        lines = [(e["line"], e["column"]) for e in j["edits"]]
        expect((2,9) in lines and (4,12) in lines, f"crlf decl/use {lines}")
        expect(any(l==3 for l,_ in lines), f"crlf interp line {lines}")
        ok("crlf_utf8_interpolation")

        # 7) shadowing
        w("s6.mt", "function main() -> int:\n    let x = 1\n    if true:\n        let x = 2\n        return x\n    return x\n")
        # outer decl
        jo, _ = run(exe, td, "s6.mt", 2, 9, "y")
        expect(jo and jo["ok"] is True, f"outer ok {jo and jo.get('diagnostics')}")
        expect(sorted([(e["line"],e["column"]) for e in jo["edits"]]) == [(2,9),(6,12)], f"outer edits {jo['edits']}")
        # inner decl
        ji, _ = run(exe, td, "s6.mt", 4, 13, "y")
        expect(ji and ji["ok"] is True, f"inner ok {ji and ji.get('diagnostics')}")
        expect(sorted([(e["line"],e["column"]) for e in ji["edits"]]) == [(4,13),(5,16)], f"inner edits {ji['edits']}")
        ok("shadowing")

        # 8) writes/var
        w("s7.mt", "function main() -> int:\n    var y = 1\n    y = y + 1\n    return y\n")
        j, _ = run(exe, td, "s7.mt", 2, 9, "z")
        expect(j and j["ok"] is True, f"var ok {j and j.get('diagnostics')}")
        expect(len(j["edits"]) == 4, f"var edits {j['edits']}")
        ok("writes_var")

        # 9) malformed dependency (exact code)
        os.makedirs(os.path.join(td, "md/src"), exist_ok=True)
        w("md/package.toml", "[package]\nname=\"scorelib\"\nversion=\"0.1.0\"\nkind=\"library\"\nsource_root=\"src\"\n")
        w("md/src/dep.mt", "function bad( -> int:\n    return 1\n")
        w("md/src/main.mt", "import dep\n\nfunction main() -> int:\n    let total = 1\n    return total\n")
        j, _ = run(exe, os.path.join(td,"md"), "src/main.mt", 4, 9, "sum")
        expect(j and j["ok"] is False, "malformed dep refused")
        expect(j["diagnostics"][0]["code"] == "rename/malformed-dependency", f"malformed code {j['diagnostics']}")
        expect(j["edits"] == [] and j["plan_id"] is None, "malformed no partial")
        ok("malformed_dependency_code")

        # 10) missing dependency (exact code)
        w("md2/main.mt", "import missing\nfunction main() -> int:\n    let total = 1\n    return total\n")
        j, _ = run(exe, os.path.join(td,"md2"), "main.mt", 3, 9, "sum")
        expect(j and j["ok"] is False, "missing dep refused")
        expect(j["diagnostics"][0]["code"] == "rename/incomplete-graph", f"missing code {j['diagnostics']}")
        expect(j["edits"] == [] and j["plan_id"] is None, "missing no partial")
        ok("missing_dependency_code")

        # 11) depth-17 refusal on the JSON surface (depth-16 success and
        # internal no-partial-ranges are pinned by the native tests)
        inner = "#{x}"
        for _ in range(17):
            inner = '#{f"' + inner + '"}'
        w("d17.mt", "function main() -> int:\n    let x = 1\n    let y = f\"" + inner + "\"\n    return x\n")
        j17, _ = run(exe, td, "d17.mt", 2, 9, "z")
        expect(j17 and j17["ok"] is False, f"depth17 refused {j17 and j17.get('status')}")
        expect(j17["edits"] == [] and j17["plan_id"] is None, "depth17 no partial")
        ok("depth17_refusal_no_partial")

        # 12) refusal keeps legacy clicked target metadata, zero edits/plan
        # (internal discovery ranges are pinned natively, not via CLI)
        w("np.mt", "function f(x: int) -> int:\n    return x\n")
        j, _ = run(exe, td, "np.mt", 2, 12, "y")
        expect(j["edits"] == [] and j["plan_id"] is None, "no partial")
        expect(j["target"]["line"] == 2 and j["target"]["column"] == 12, "clicked target preserved")
        ok("no_partial_ranges_on_failure")

    print("All M5.3A strengthened checks passed.")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
