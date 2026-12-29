#!/usr/bin/env python3
"""Permanent B6 declaration/type-level semantic site regression suite.

Exercises:
  1. `sites` mode: the exact 12-layout x 2-cursor (use, decl) = 24-row matrix
     from the B6 review kit (assert, default, nested-default, array,
     double-array, imp-default, imp-assert, imp-init, imp-array, diamond,
     diamond-safe, local) with identical acceptance criteria:
       - original build+run exit code matches expected value
       - definition, references(includeDeclaration=True/False), prepareRename
       - exact WorkspaceEdit set and post-edit compile+run exit code
       - affected closed diamond refuses with `rename/` and no `result`
  2. `extended` mode:
       - direct cursor starts directly on the 6 missed default/array tokens
       - additional language-accepted declaration/type forms:
         method default, local array type, function signature param+return array
         type, union field array, variant field array, module var array type,
         generic value parameter on struct and function
       - UTF-16 character positions (emoji surrogate pair prefix before BONUS)
       - dirty unsaved provider and importer buffers via didChange
       - negative/unrelated-name controls: struct field/constructor label,
         parameter/named-argument label, and type-vs-value argument distinction

Usage:
  python3 tools/rename_b6_sites_check.py /absolute/path/to/mtc [sites|extended|all]
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXE = Path(sys.argv[1]).resolve()
MODE = sys.argv[2] if len(sys.argv) > 2 else "all"
sys.path.insert(0, str(ROOT / "tools"))
_saved_argv = list(sys.argv)
sys.argv = [_saved_argv[0], str(EXE)]
import rename_memory_check as rmc  # noqa: E402
sys.argv = _saved_argv
rmc.EXE = EXE


def at(f, i, j, length=5):
    return (f, i, j, i, j + length)


def span(f, e):
    a, b = e["range"]["start"], e["range"]["end"]
    return (f, a["line"], a["character"], b["line"], b["character"])


def loc(e):
    return span(e["uri"], e)


def utf16_col(line_text, py_index):
    return len(line_text[:py_index].encode("utf-16-le")) // 2


def apply_utf16_edits(text, edits):
    lines = text.splitlines(True)
    ordered = sorted(
        edits,
        key=lambda e: (e["range"]["start"]["line"], e["range"]["start"]["character"]),
        reverse=True,
    )
    for e in ordered:
        a, b = e["range"]["start"], e["range"]["end"]
        assert a["line"] == b["line"], f"multiline edit not supported: {e}"
        li = a["line"]
        line = lines[li]
        raw16 = line.encode("utf-16-le")
        s_off = a["character"] * 2
        e_off = b["character"] * 2
        new_line = (
            raw16[:s_off].decode("utf-16-le")
            + e["newText"]
            + raw16[e_off:].decode("utf-16-le")
        )
        lines[li] = new_line
    return "".join(lines)


def build_and_run(root):
    p = subprocess.run(
        [str(EXE), "build", "main.mt", "-I", ".", "-I", str(ROOT), "-o", "app"],
        cwd=root,
        capture_output=True,
        timeout=120,
    )
    if p.returncode != 0:
        return "BUILD_FAIL: " + p.stderr.decode("utf-8", "replace")[:300]
    run = subprocess.run([str(root / "app")], cwd=root, capture_output=True, timeout=30)
    return run.returncode


def strip_root(obj, root_uri_prefix):
    return json.loads(json.dumps(obj).replace(root_uri_prefix, ""))


def query_cursor(srv, root, files, file_key, line, utf16_char, new_name="REWARD"):
    params = dict(
        textDocument=dict(uri=(root / file_key).as_uri()),
        position=dict(line=line, character=utf16_char),
    )
    replies = {}
    for method, extra in [
        ("definition", {}),
        ("references", dict(context=dict(includeDeclaration=True))),
        ("references", dict(context=dict(includeDeclaration=False))),
        ("prepareRename", {}),
        ("rename", dict(newName=new_name)),
    ]:
        r = srv.send("textDocument/" + method, dict(**params, **extra))
        if method == "rename":
            replies["wire"] = r
        key = method if method not in replies else "uses"
        replies[key] = r.get("result", r.get("error"))
    changes = (replies["rename"] or {}).get("changes", {})
    if changes:
        edited_texts = dict(files)
        for uri, edits in changes.items():
            k = uri.split("/")[-1]
            edited_texts[k] = apply_utf16_edits(edited_texts[k], edits)
            (root / k).write_text(edited_texts[k])
        replies["after"] = build_and_run(root)
        for k, v in files.items():
            (root / k).write_text(v)
    return strip_root(replies, root.as_uri() + "/")


def make_site_project(layout):
    left = "public const BONUS: int = 3\n"
    src = "import left as a\n\nfunction main() -> int:\n    return a.BONUS\n"
    files = {}
    if layout == "assert":
        left += '\nstatic_assert(BONUS == 3, "three")\n'
    if layout in ("default", "nested-default"):
        left += "\npublic function get(x: int = BONUS) -> int:\n    return x\n"
        src = src.replace("a.BONUS", "a.BONUS + a.get()")
    if layout == "nested-default":
        left = left.replace("= BONUS)", "= BONUS + 2)")
    if layout == "double-array":
        left += "\nstruct Buffer:\n    data: array[int, BONUS]\n    more: array[int, BONUS]\n"
    if layout == "array":
        left += "\nstruct Buffer:\n    data: array[int, BONUS]\n"
    if layout == "imp-default":
        src = (
            src.replace("a.BONUS", "a.BONUS + get()")
            + "\nfunction get(x: int = a.BONUS) -> int:\n    return x\n"
        )
    if layout == "imp-assert":
        src += '\nstatic_assert(a.BONUS == 3, "three")\n'
    if layout == "imp-array":
        src += "\nstruct Buffer:\n    data: array[int, a.BONUS]\n"
    if layout == "imp-init":
        src = (
            src.replace("a.BONUS", "a.BONUS + SECOND")
            + "\nconst SECOND: int = a.BONUS + 1\n"
        )
    if layout.startswith("diamond"):
        files["middle.mt"] = (
            "import left as a\n\npublic function get() -> int:\n    return "
            + ("a.BONUS" if layout == "diamond" else "4")
            + "\n"
        )
        for key in ["first", "second"]:
            files[key + ".mt"] = (
                "import middle as m\n\npublic function get() -> int:\n    return m.get()\n"
            )
        src = (
            "import first as f\nimport second as s\n"
            + src.replace("a.BONUS", "a.BONUS + f.get() + s.get()")
        )
    if layout == "local":
        left += "\npublic function get() -> int:\n    let BONUS = 5\n    return BONUS\n"
        src = src.replace("a.BONUS", "a.BONUS + a.get()")
    files.update({"main.mt": src, "left.mt": left})
    return files


def run_sites_matrix():
    m, l = "main.mt", "left.mt"
    d = at(l, 0, 13)
    cases = {
        "assert": (3, [at(l, 2, 14)]),
        "default": (6, [at(l, 2, 29)]),
        "nested-default": (8, [at(l, 2, 29)]),
        "array": (3, [at(l, 3, 21)]),
        "double-array": (3, [at(l, 3, 21), at(l, 4, 21)]),
        "imp-default": (6, [at(m, 5, 24)]),
        "imp-assert": (3, [at(m, 5, 16)]),
        "imp-init": (7, [at(m, 5, 22)]),
        "imp-array": (3, [at(m, 6, 23)]),
        "diamond": (9, []),
        "diamond-safe": (11, []),
        "local": (8, []),
    }
    fail = 0
    total = 0
    for layout, (expected_rc, extras) in cases.items():
        files = make_site_project(layout)
        src = files["main.mt"]
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            for k, v in files.items():
                (root / k).write_text(v)
            before = build_and_run(root)
            s = rmc.Server(td)
            try:
                s.send("initialize", dict(rootUri=root.as_uri(), capabilities={}, processId=None))
                s.send("initialized", {}, False)
                for k in ("main.mt", "left.mt"):
                    s.send(
                        "textDocument/didOpen",
                        dict(
                            textDocument=dict(
                                uri=(root / k).as_uri(),
                                version=1,
                                languageId="milktea",
                                text=files[k],
                            )
                        ),
                        False,
                    )
                use_line = next(
                    i
                    for i, ln in enumerate(src.splitlines())
                    if "a.BONUS" in ln and "print_format" not in ln
                )
                use_char = src.splitlines()[use_line].index("BONUS")
                decl_char = files["left.mt"].splitlines()[0].index("BONUS")
                u = at(m, 5 if layout.startswith("diamond") else 3, 13)
                for cursor_label, fkey, ln, ch, origin in [
                    ("use", "main.mt", use_line, use_char, u),
                    ("decl", "left.mt", 0, decl_char, d),
                ]:
                    total += 1
                    replies = query_cursor(s, root, files, fkey, ln, ch)
                    w = replies["wire"]
                    checks = {"original": before == expected_rc}
                    if layout == "diamond":
                        checks["refusal"] = (
                            "result" not in w
                            and "rename/" in w.get("error", {}).get("message", "")
                        )
                    else:
                        changes = (w.get("result") or {}).get("changes", {})
                        edits = sorted(
                            (span(f, e), e["newText"])
                            for f, es in changes.items()
                            for e in es
                        )
                        checks.update(
                            definition=bool(replies["definition"])
                            and loc(replies["definition"]) == d,
                            references=sorted(map(loc, replies["references"] or []))
                            == sorted([d, u] + extras),
                            uses=sorted(map(loc, replies["uses"] or []))
                            == sorted([u] + extras),
                            prepare=bool(replies["prepareRename"])
                            and span(origin[0], replies["prepareRename"]) == origin,
                            edits="error" not in w
                            and edits == [(sp, "REWARD") for sp in sorted([d, u] + extras)],
                            runtime=replies.get("after") == expected_rc,
                        )
                    bad = [a for a, b in checks.items() if not b]
                    print(
                        f"sites {layout} {cursor_label}",
                        "FAIL " + ",".join(bad) if bad else "PASS",
                    )
                    fail += bool(bad)
            finally:
                s.close()
    assert total == 24, f"expected 24 site rows, got {total}"
    print(f"sites summary: {total - fail} passed, {fail} failed")
    return fail


def check_positive_case(label, files, expected_rc, decl_span, use_spans, cursors, dirty_updates=None):
    all_spans = sorted([decl_span] + list(use_spans))
    only_uses = sorted(list(use_spans))
    fail = 0
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for k, v in files.items():
            (root / k).write_text(v)
        effective_files = dict(files)
        if dirty_updates:
            effective_files.update(dirty_updates)
        # Verify the effective program compiles and produces expected_rc
        for k, v in effective_files.items():
            (root / k).write_text(v)
        before = build_and_run(root)
        # Restore original on-disk contents before opening LSP if dirty_updates exist
        for k, v in files.items():
            (root / k).write_text(v)
        s = rmc.Server(td)
        try:
            s.send("initialize", dict(rootUri=root.as_uri(), capabilities={}, processId=None))
            s.send("initialized", {}, False)
            for k in sorted(files.keys()):
                s.send(
                    "textDocument/didOpen",
                    dict(
                        textDocument=dict(
                            uri=(root / k).as_uri(),
                            version=1,
                            languageId="milktea",
                            text=files[k],
                        )
                    ),
                    False,
                )
            if dirty_updates:
                for k, new_text in dirty_updates.items():
                    s.send(
                        "textDocument/didChange",
                        dict(
                            textDocument=dict(uri=(root / k).as_uri(), version=2),
                            contentChanges=[dict(text=new_text)],
                        ),
                        False,
                    )
            for cname, fkey, ln, ch, expected_origin in cursors:
                try:
                    replies = query_cursor(s, root, effective_files, fkey, ln, ch)
                except Exception as exc:
                    print(f"extended {label} {cname} FAIL server_crash({exc})")
                    fail += 1
                    break
                w = replies["wire"]
                changes = (w.get("result") or {}).get("changes", {})
                edits = sorted(
                    (span(f, e), e["newText"])
                    for f, es in changes.items()
                    for e in es
                )
                checks = dict(
                    original=before == expected_rc,
                    definition=bool(replies["definition"])
                    and loc(replies["definition"]) == decl_span,
                    references=sorted(map(loc, replies["references"] or [])) == all_spans,
                    uses=sorted(map(loc, replies["uses"] or [])) == only_uses,
                    prepare=bool(replies["prepareRename"])
                    and span(expected_origin[0], replies["prepareRename"]) == expected_origin,
                    edits="error" not in w
                    and edits == [(sp, "REWARD") for sp in all_spans],
                    runtime=replies.get("after") == expected_rc,
                )
                bad = [a for a, b in checks.items() if not b]
                print(
                    f"extended {label} {cname}",
                    "FAIL " + ",".join(bad) if bad else "PASS",
                )
                fail += bool(bad)
        finally:
            s.close()
    return fail


def run_extended():
    fail = 0
    m, l = "main.mt", "left.mt"
    d = at(l, 0, 13)

    # 1. Direct cursor starts on each of the 6 previously missed tokens
    direct_targets = [
        ("direct-default", "default", 6, l, 2, 29, [at(m, 3, 13), at(l, 2, 29)]),
        ("direct-nested-default", "nested-default", 8, l, 2, 29, [at(m, 3, 13), at(l, 2, 29)]),
        ("direct-array", "array", 3, l, 3, 21, [at(m, 3, 13), at(l, 3, 21)]),
        ("direct-double-array-2", "double-array", 3, l, 4, 21, [at(m, 3, 13), at(l, 3, 21), at(l, 4, 21)]),
        ("direct-imp-default", "imp-default", 6, m, 5, 24, [at(m, 3, 13), at(m, 5, 24)]),
        ("direct-imp-array", "imp-array", 3, m, 6, 23, [at(m, 3, 13), at(m, 6, 23)]),
    ]
    for label, layout, rc, fkey, ln, ch, uses in direct_targets:
        files = make_site_project(layout)
        origin = at(fkey, ln, ch)
        fail += check_positive_case(label, files, rc, d, uses, [("site", fkey, ln, ch, origin)])

    # 2. Additional language-accepted declaration/type forms
    # 2a. Method default parameter
    left_md = (
        "public const BONUS: int = 3\n"
        "public struct Box:\n"
        "    base: int\n"
        "extending Box:\n"
        "    public function add(x: int = BONUS) -> int:\n"
        "        return this.base + x\n"
    )
    main_md = (
        "import left as a\n"
        "function main() -> int:\n"
        "    let b = a.Box(base = 2)\n"
        "    return a.BONUS + b.add()\n"
    )
    md_site = at(l, 4, 33)
    md_use = at(m, 3, 13)
    fail += check_positive_case(
        "method-default",
        {l: left_md, m: main_md},
        8,
        d,
        [md_site, md_use],
        [("decl", l, 0, 13, d), ("site", l, 4, 33, md_site)],
    )

    # 2b. Local variable array type + array constructor type in function bodies
    left_la = (
        "public const BONUS: int = 3\n"
        "public function total() -> int:\n"
        "    var buf: array[int, BONUS] = array[int, BONUS](1, 2, 3)\n"
        "    return buf[0] + buf[2]\n"
    )
    main_la = (
        "import left as a\n"
        "function main() -> int:\n"
        "    var local_buf: array[int, a.BONUS] = array[int, a.BONUS](1, 2, 3)\n"
        "    return a.BONUS + a.total() + local_buf[1]\n"
    )
    la_uses = [at(l, 2, 24), at(l, 2, 44), at(m, 2, 32), at(m, 2, 54), at(m, 3, 13)]
    fail += check_positive_case(
        "local-array",
        {l: left_la, m: main_la},
        9,
        d,
        la_uses,
        [("decl", l, 0, 13, d), ("site-local-ty", l, 2, 24, at(l, 2, 24)), ("site-imp-ty", m, 2, 32, at(m, 2, 32))],
    )

    # 2c. Function signature param & return array types
    left_sr = (
        "public const BONUS: int = 3\n"
        "public function make(xs: array[int, BONUS]) -> array[int, BONUS]:\n"
        "    return xs\n"
    )
    main_sr = (
        "import left as a\n"
        "function forward(xs: array[int, a.BONUS]) -> array[int, a.BONUS]:\n"
        "    return a.make(xs)\n"
        "function main() -> int:\n"
        "    let arr = forward(array[int, a.BONUS](1, 2, 4))\n"
        "    return a.BONUS + arr[2]\n"
    )
    sr_uses = [
        at(l, 1, 36),
        at(l, 1, 58),
        at(m, 1, 34),
        at(m, 1, 58),
        at(m, 4, 35),
        at(m, 5, 13),
    ]
    fail += check_positive_case(
        "sig-return-array",
        {l: left_sr, m: main_sr},
        7,
        d,
        sr_uses,
        [("decl", l, 0, 13, d), ("ret-site", l, 1, 58, at(l, 1, 58)), ("imp-ret-site", m, 1, 58, at(m, 1, 58))],
    )

    # 2d. Union + variant + module var array types
    left_uv = (
        "public const BONUS: int = 3\n"
        "public union Raw:\n"
        "    bytes: array[ubyte, BONUS]\n"
        "    tag: ubyte\n"
        "public variant Packet:\n"
        "    full(data: array[int, BONUS])\n"
        "    empty\n"
        "var store: array[int, BONUS] = array[int, BONUS](1, 2, 3)\n"
        "public function first() -> int:\n"
        "    return store[0]\n"
    )
    main_uv = (
        "import left as a\n"
        "function main() -> int:\n"
        "    return a.BONUS + a.first()\n"
    )
    uv_uses = [at(l, 2, 24), at(l, 5, 26), at(l, 7, 22), at(l, 7, 42), at(m, 2, 13)]
    fail += check_positive_case(
        "union-variant-var-array",
        {l: left_uv, m: main_uv},
        4,
        d,
        uv_uses,
        [("decl", l, 0, 13, d), ("union-site", l, 2, 24, at(l, 2, 24)), ("variant-site", l, 5, 26, at(l, 5, 26))],
    )

    # 2e. Generic value parameter arguments on struct and function
    left_gv = (
        "public const BONUS: int = 3\n"
        "public struct Fixed[N: int]:\n"
        "    data: array[int, N]\n"
        "public function size_of_n[N: int]() -> int:\n"
        "    return N\n"
    )
    main_gv = (
        "import left as a\n"
        "struct Holder:\n"
        "    box: a.Fixed[a.BONUS]\n"
        "function main() -> int:\n"
        "    return a.BONUS + a.size_of_n[a.BONUS]()\n"
    )
    gv_uses = [at(m, 2, 19), at(m, 4, 13), at(m, 4, 35)]
    fail += check_positive_case(
        "generic-value-arg",
        {l: left_gv, m: main_gv},
        6,
        d,
        gv_uses,
        [("decl", l, 0, 13, d), ("struct-arg", m, 2, 19, at(m, 2, 19)), ("fn-arg", m, 4, 35, at(m, 4, 35))],
    )

    # 3. UTF-16 position test (surrogate pair emoji prefix before BONUS on same line)
    left_u16 = (
        'public const BONUS: int = 3\n'
        'public function tag(label: str = "🎉", x: int = BONUS) -> int:\n'
        '    return x\n'
    )
    main_u16 = (
        'import left as a\n'
        'function main() -> int:\n'
        '    let s = "🎉"; let v = a.BONUS\n'
        '    return v + a.tag()\n'
    )
    # Wait: Milk Tea uses newline-separated statements, not semicolons; use a call argument with emoji before a.BONUS!
    main_u16 = (
        'import left as a\n'
        'function pick(msg: str, n: int) -> int:\n'
        '    return n\n'
        'function main() -> int:\n'
        '    return pick("🎉", a.BONUS) + a.tag()\n'
    )
    l_line1 = left_u16.splitlines()[1]
    m_line4 = main_u16.splitlines()[4]
    l_u16_col = utf16_col(l_line1, l_line1.index("BONUS"))
    m_u16_col = utf16_col(m_line4, m_line4.index("BONUS"))
    u16_uses = [at(l, 1, l_u16_col), at(m, 4, m_u16_col)]
    fail += check_positive_case(
        "utf16-positions",
        {l: left_u16, m: main_u16},
        6,
        d,
        u16_uses,
        [("decl", l, 0, 13, d), ("u16-default", l, 1, l_u16_col, at(l, 1, l_u16_col)), ("u16-use", m, 4, m_u16_col, at(m, 4, m_u16_col))],
    )

    # 4. Dirty unsaved buffers (both provider and importer modified via didChange)
    disk_left = "public const BONUS: int = 3\n"
    disk_main = "import left as a\n\nfunction main() -> int:\n    return a.BONUS\n"
    dirty_left = (
        "public const BONUS: int = 3\n"
        "public function get(x: int = BONUS) -> int:\n"
        "    return x\n"
    )
    dirty_main = (
        "import left as a\n"
        "struct Buffer:\n"
        "    data: array[int, a.BONUS]\n"
        "function main() -> int:\n"
        "    return a.BONUS + a.get()\n"
    )
    dirty_uses = [at(l, 1, 29), at(m, 2, 23), at(m, 4, 13)]
    fail += check_positive_case(
        "dirty-provider-importer",
        {l: disk_left, m: disk_main},
        6,
        d,
        dirty_uses,
        [("decl", l, 0, 13, d), ("dirty-default", l, 1, 29, at(l, 1, 29)), ("dirty-array", m, 2, 23, at(m, 2, 23))],
        dirty_updates={l: dirty_left, m: dirty_main},
    )

    # 5. Unrelated same-spelled names & negative cases
    # 5a. Struct field named BONUS & constructor named arg BONUS = 4 untouched
    left_neg1 = (
        "public const BONUS: int = 3\n"
        "public struct Box:\n"
        "    BONUS: int\n"
    )
    main_neg1 = (
        "import left as a\n"
        "function main() -> int:\n"
        "    let b = a.Box(BONUS = 4)\n"
        "    return a.BONUS + b.BONUS\n"
    )
    fail += check_positive_case(
        "unrelated-field-and-label",
        {l: left_neg1, m: main_neg1},
        7,
        d,
        [at(m, 3, 13)],
        [("decl", l, 0, 13, d), ("use", m, 3, 13, at(m, 3, 13))],
    )

    # 5b. Parameter named BONUS and named call argument BONUS = 5 untouched
    left_neg2 = (
        "public const BONUS: int = 3\n"
        "public function pick(BONUS: int = 4) -> int:\n"
        "    return BONUS\n"
    )
    main_neg2 = (
        "import left as a\n"
        "function main() -> int:\n"
        "    return a.BONUS + a.pick(BONUS = 5)\n"
    )
    fail += check_positive_case(
        "unrelated-param-and-label",
        {l: left_neg2, m: main_neg2},
        8,
        d,
        [at(m, 2, 13)],
        [("decl", l, 0, 13, d), ("use", m, 2, 13, at(m, 2, 13))],
    )

    # 5c. Type argument named BONUS (unrelated local struct BONUS) must NOT be treated as value a.BONUS
    left_neg3 = (
        "public const BONUS: int = 3\n"
        "public struct Wrap[T]:\n"
        "    item: T\n"
    )
    main_neg3 = (
        "import left as a\n"
        "struct BONUS:\n"
        "    v: int\n"
        "function main() -> int:\n"
        "    let w: a.Wrap[BONUS] = a.Wrap[BONUS](item = BONUS(v = 4))\n"
        "    return a.BONUS + w.item.v\n"
    )
    fail += check_positive_case(
        "type-arg-vs-value-arg",
        {l: left_neg3, m: main_neg3},
        7,
        d,
        [at(m, 5, 13)],
        [("decl", l, 0, 13, d), ("use", m, 5, 13, at(m, 5, 13))],
    )

    # 5d. Negative cursor: renaming from field `b.BONUS` must NOT edit provider const BONUS
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for k, v in {l: left_neg1, m: main_neg1}.items():
            (root / k).write_text(v)
        s = rmc.Server(td)
        try:
            s.send("initialize", dict(rootUri=root.as_uri(), capabilities={}, processId=None))
            s.send("initialized", {}, False)
            for k, v in {l: left_neg1, m: main_neg1}.items():
                s.send(
                    "textDocument/didOpen",
                    dict(textDocument=dict(uri=(root / k).as_uri(), version=1, languageId="milktea", text=v)),
                    False,
                )
            # Cursor on b.BONUS (line 3, col 23)
            r = s.send(
                "textDocument/rename",
                dict(
                    textDocument=dict(uri=(root / m).as_uri()),
                    position=dict(line=3, character=23),
                    newName="REWARD",
                ),
            )
            bad_neg = "result" in r or "rename/" not in r.get("error", {}).get("message", "")
            print("extended neg-cursor-field", "FAIL" if bad_neg else "PASS")
            fail += bool(bad_neg)
        finally:
            s.close()

    print(f"extended summary: fail={fail}")
    return fail


def main():
    fail = 0
    if MODE in ("sites", "all"):
        fail += run_sites_matrix()
    if MODE in ("extended", "all"):
        fail += run_extended()
    if fail:
        sys.exit(1)
    print("rename_b6_sites_check: PASS")


if __name__ == "__main__":
    main()
