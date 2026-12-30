from pathlib import Path
import json
import subprocess
import sys
import tempfile

exe = Path(sys.argv[1]).resolve()


def run(cmd, cwd):
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=60)


def preview_json(root, file, line, col, new_name, extra=None):
    cmd = [str(exe), "rename", file, str(line), str(col), new_name, "--format", "json"]
    if extra:
        cmd.extend(extra)
    p = run(cmd, root)
    try:
        data = json.loads(p.stdout)
    except Exception:
        print("BAD JSON", p.returncode)
        print(p.stdout)
        print(p.stderr)
        raise
    return p, data


def assert_refused_zero_edits(data, label):
    assert data.get("ok") is False, (label, "ok", data)
    assert data.get("complete") is False, (label, "complete", data)
    assert data.get("status") == "refused", (label, "status", data)
    assert data.get("plan_id") is None, (label, "plan_id", data)
    assert data.get("edits") == [], (label, "edits", data)
    assert data.get("diff") == "", (label, "diff", data)
    diags = data.get("diagnostics") or []
    assert len(diags) >= 1, (label, "diagnostics", data)
    print("PASS", label, "code=", diags[0].get("code"))


def make_pkg(root, score_source):
    (root / "src").mkdir(parents=True, exist_ok=True)
    (root / "package.toml").write_text(
        "[package]\nname = \"scorelib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n"
    )
    (root / "src" / "score.mt").write_text(score_source)


with tempfile.TemporaryDirectory() as td:
    td = Path(td)

    # direct missing import
    root = td / "direct"
    make_pkg(root, "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n")
    p, data = preview_json(root, "src/score.mt", 4, 9, "sum")
    assert_refused_zero_edits(data, "direct-missing-import")

    # transitive missing import
    root = td / "transitive"
    make_pkg(root, "import middle as m\n\nfunction main() -> int:\n    let total = m.value()\n    return total\n")
    (root / "src" / "middle.mt").write_text(
        "import missing as x\n\npublic function value() -> int:\n    return x.nope()\n"
    )
    p, data = preview_json(root, "src/score.mt", 4, 9, "sum")
    assert_refused_zero_edits(data, "transitive-missing-import")

    # partially resolved imports
    root = td / "partial"
    make_pkg(root, "import tools as t\nimport missing as m\n\nfunction main() -> int:\n    let total = t.add(m.value())\n    return total\n")
    (root / "src" / "tools.mt").write_text(
        "public function add(a: int) -> int:\n    return a\n"
    )
    p, data = preview_json(root, "src/score.mt", 5, 9, "sum")
    assert_refused_zero_edits(data, "partially-resolved-import")

    # malformed direct dependency (issue 2) must also expose zero edits
    root = td / "malformed"
    make_pkg(root, "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n")
    (root / "src" / "tools.mt").write_text("public function add(a: int ->\n")
    p, data = preview_json(root, "src/score.mt", 4, 9, "sum")
    assert_refused_zero_edits(data, "malformed-direct-dependency")
    assert data["diagnostics"][0]["code"] == "rename/malformed-dependency", data["diagnostics"]
    assert "structurally malformed" in data["diagnostics"][0]["message"], data["diagnostics"]

    # transitive malformed dependency
    root = td / "transmal"
    make_pkg(root, "import middle as m\n\nfunction main() -> int:\n    let total = m.value()\n    return total\n")
    (root / "src" / "middle.mt").write_text(
        "import leaf as l\n\npublic function value() -> int:\n    return l.value()\n"
    )
    (root / "src" / "leaf.mt").write_text("public function value( -> int:\n")
    p, data = preview_json(root, "src/score.mt", 4, 9, "sum")
    assert_refused_zero_edits(data, "transitive-malformed-dependency")
    assert data["diagnostics"][0]["code"] == "rename/malformed-dependency", data["diagnostics"]

    # malformed dep: apply must refuse and not mutate
    root = td / "malformed-apply"
    score = "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n"
    make_pkg(root, score)
    (root / "src" / "tools.mt").write_text("public function add(a: int ->\n")
    p, data = preview_json(root, "src/score.mt", 4, 9, "sum")
    assert_refused_zero_edits(data, "malformed-preview")
    p2 = run([str(exe), "rename", "src/score.mt", "4", "9", "sum", "--format", "json", "--apply", "0" * 64], root)
    a2 = json.loads(p2.stdout)
    assert a2.get("ok") is False, a2
    assert (root / "src" / "score.mt").read_text() == score, "target mutated on malformed apply"
    print("PASS malformed-apply-refused-and-unchanged")

    # fresh preview after repair succeeds
    root = td / "repair"
    score = "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n"
    make_pkg(root, score)
    (root / "src" / "tools.mt").write_text("public function add(a: int ->\n")
    p, bad = preview_json(root, "src/score.mt", 4, 9, "sum")
    assert bad.get("ok") is False, bad
    (root / "src" / "tools.mt").write_text("public function add(a: int) -> int:\n    return a\n")
    p, good = preview_json(root, "src/score.mt", 4, 9, "sum")
    assert good.get("ok") is True, good
    assert len(good.get("edits") or []) >= 1, good
    print("PASS fresh-preview-after-repair")

print("RESULT PASS")
