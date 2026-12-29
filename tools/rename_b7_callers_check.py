#!/usr/bin/env python3
"""Permanent B7 caller-matrix regression: safe/other-owner false refusals.

Drives the real `mtc lsp --stdio` server through `rename_memory_check.Server`
over the reviewer's additional B7 matrix (the kit's callers.py/check_callers.py):

  2 layouts (free function, instance method)
  x 6 dependency modes (safe, open, closed, deep, unrelated, other-owner)
  x 2 cursors (use, declaration), plus both other.mt open starts = 26 rows.

The provider `left.mt` exports `BONUS` and, in every mode except `unrelated`,
also defines `internal()` which calls `BONUS` (same-document
internal caller).  `main.mt` is the open importer; `other.mt` is a second,
usually-closed importer.  The modes are:

  safe        closed other.mt imports left but does not reference BONUS
              (extra() returns 5); the only extra caller is left.internal().
  open        every document is open; other.mt really calls BONUS.
  closed      closed other.mt really calls a.BONUS().
  deep        the real closed caller is transitive middle.mt via other.mt.
  unrelated   no internal() call; other.mt is closed and unrelated (returns 5).
  other-owner closed other.mt defines its OWN `Other.BONUS` (same spelling,
              different owner); it must not be renamed or refused.

At the reviewed B7 tip (1184f38d) this matrix is 16/24: the eight red rows are
`safe` and `other-owner` x function/method x use/decl.  The conservative
closed-caller gate builds its candidate by renaming only the provider
declaration token, so left.internal()'s own BONUS call becomes unresolved in
the simulated candidate; that new diagnostic is misread as a closed importer
break and the rename is refused atomically with zero edits even though no
closed caller is affected.  The negative controls stay green: closed/deep
(real closed callers) must refuse atomically, unrelated must publish exactly
two edits, and open must publish all four.

Usage: python3 tools/rename_b7_callers_check.py /absolute/path/to/mtc
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

if len(sys.argv) < 2:
    print("usage: rename_b7_callers_check.py /absolute/path/to/mtc", file=sys.stderr)
    sys.exit(2)

EXE = Path(sys.argv[1]).resolve()

sys.path.insert(0, str(ROOT / "tools"))
_saved_argv = list(sys.argv)
sys.argv = [_saved_argv[0], str(EXE)]
import rename_memory_check as rmc  # noqa: E402
sys.argv = _saved_argv
rmc.EXE = EXE

LAYOUTS = ("function", "method")
MODES = ("safe", "open", "closed", "deep", "unrelated", "other-owner")
CURSORS = ("use", "decl")
NEW_NAME = "REWARD"
TARGET = "BONUS"


def build_files(layout, mode):
    """Return (files, main_src) for one caller-matrix cell.

    Mirrors the B7 kit callers.py fixture exactly.
    """
    left = "public const BONUS: int = 3\n"
    read = "a.BONUS"
    setup = ""
    if layout == "function":
        left = "public function BONUS() -> int:\n    return 3\n"
        read = "a.BONUS()"
    elif layout == "method":
        left = (
            "public struct Box:\n"
            "    base: int\n"
            "extending Box:\n"
            "    public function BONUS() -> int:\n"
            "        return this.base\n"
        )
        read = "v.BONUS()"
        setup = "    let v = a.Box(base = 3)\n"

    src = (
        "import left as a\n"
        "import other as b\n"
        "\n"
        "function main() -> int:\n"
        + setup
        + "    return "
        + read
        + " + b.extra()\n"
    )
    other = (
        "import left as a\n"
        "\n"
        "public function extra() -> int:\n"
        + setup
        + "    return "
        + (read if mode not in ("safe", "unrelated", "other-owner") else "5")
        + "\n"
    )

    if mode != "unrelated":
        if layout == "method":
            left += (
                "\npublic function internal() -> int:\n"
                "    let v = Box(base = 3)\n"
                "    return v.BONUS()\n"
            )
        else:
            left += (
                "\npublic function internal() -> int:\n"
                "    return BONUS()\n"
            )
        src = src.replace(" + b.extra()", " + b.extra() + a.internal()")

    if mode == "other-owner":
        other = (
            "import left as a\n"
            "\n"
            "public function extra() -> int:\n"
            "    let t = Other(base = 5)\n"
            "    return t.BONUS()\n"
            "\n"
            "struct Other:\n"
            "    base: int\n"
            "\n"
            "extending Other:\n"
            "    function BONUS() -> int:\n"
            "        return this.base\n"
        )

    files = {"main.mt": src, "left.mt": left, "other.mt": other}

    if mode == "deep":
        files["middle.mt"] = other
        files["other.mt"] = (
            "import middle as mid\n"
            "\n"
            "public function extra() -> int:\n"
            "    return mid.extra()\n"
        )

    return files, src


def run_app(root):
    """Build main.mt in the temp project and run it; return rc or stderr."""
    proc = subprocess.run(
        [str(EXE), "build", "main.mt", "-I", ".", "-I", str(ROOT), "-o", "app"],
        cwd=root,
        capture_output=True,
        timeout=30,
    )
    if proc.returncode:
        return proc.stderr.decode()[:300]
    return subprocess.run(
        [root / "app"], cwd=root, capture_output=True, timeout=30
    ).returncode


def cursor_params(root, files, src, layout, label):
    if label == "use":
        line = next(i for i, l in enumerate(src.splitlines()) if TARGET in l)
        path = "main.mt"
    else:
        line = 3 if layout == "method" else 0
        path = "left.mt"
    character = files[path].splitlines()[line].index(TARGET)
    return dict(
        textDocument=dict(uri=(root / path).as_uri()),
        position=dict(line=line, character=character),
    )


def generate_rows():
    rows = []
    for layout in LAYOUTS:
        for mode in MODES:
            with tempfile.TemporaryDirectory() as td:
                root = Path(td)
                files, src = build_files(layout, mode)
                for name, text in files.items():
                    (root / name).write_text(text)

                before = run_app(root)
                srv = rmc.Server(str(root))
                try:
                    srv.send(
                        "initialize",
                        dict(rootUri=root.as_uri(), capabilities={}, processId=None),
                    )
                    srv.send("initialized", {}, False)
                    for name, text in files.items():
                        if name not in ("main.mt", "left.mt") and mode != "open":
                            continue
                        srv.send(
                            "textDocument/didOpen",
                            dict(
                                textDocument=dict(
                                    uri=(root / name).as_uri(),
                                    version=1,
                                    languageId="milktea",
                                    text=text,
                                )
                            ),
                            False,
                        )

                    cursors = [
                        ("use", cursor_params(root, files, src, layout, "use")),
                        ("decl", cursor_params(root, files, src, layout, "decl")),
                    ]
                    if mode == "open":
                        other_line = 4 if layout == "method" else 3
                        cursors.append(("other", dict(
                            textDocument=dict(uri=(root / "other.mt").as_uri()),
                            position=dict(line=other_line, character=13),
                        )))
                    for cursor_label, params in cursors:
                        replies = {}
                        requests = [
                            ("definition", {}),
                            ("references", dict(context=dict(includeDeclaration=True))),
                            ("references", dict(context=dict(includeDeclaration=False))),
                            ("prepareRename", {}),
                            ("rename", dict(newName=NEW_NAME)),
                        ]
                        for method, extra in requests:
                            resp = srv.send(
                                "textDocument/" + method, dict(**params, **extra)
                            )
                            if method == "rename":
                                replies["wire"] = resp
                            replies[method if method not in replies else "uses"] = (
                                resp.get("result", resp.get("error"))
                            )

                        changes = (replies.get("rename") or {}).get("changes", {})
                        if changes:
                            for uri, edits in changes.items():
                                name = uri.split("/")[-1]
                                lines = files[name].splitlines(True)
                                for edit in sorted(
                                    edits,
                                    key=lambda e: tuple(
                                        e["range"]["start"].values()
                                    ),
                                    reverse=True,
                                ):
                                    start, end = edit["range"]["start"], edit["range"]["end"]
                                    ln = start["line"]
                                    lines[ln] = (
                                        lines[ln][: start["character"]]
                                        + edit["newText"]
                                        + lines[ln][end["character"] :]
                                    )
                                (root / name).write_text("".join(lines))
                            replies["after"] = run_app(root)
                            for name, text in files.items():
                                (root / name).write_text(text)

                        rows.append(
                            dict(
                                mode=mode,
                                layout=layout,
                                cursor=cursor_label,
                                before=before,
                                **replies,
                            )
                        )
                finally:
                    srv.close()
    return rows


def _span(file_name, edit):
    start, end = edit["range"]["start"], edit["range"]["end"]
    return (
        file_name,
        start["line"],
        start["character"],
        end["line"],
        end["character"],
    )


def _at(file_name, line, col):
    return file_name, line, col, line, col + len(TARGET)


def check_rows(rows):
    expected_keys = sorted(
        (layout, mode, cursor)
        for layout in LAYOUTS
        for mode in MODES
        for cursor in (CURSORS + ("other",) if mode == "open" else CURSORS)
    )
    actual_keys = sorted(
        (r["layout"], r["mode"], r["cursor"]) for r in rows
    )
    if expected_keys != actual_keys:
        return False, [
            f"missing or duplicate rows: expected {len(expected_keys)}, "
            f"got {len(actual_keys)}"
        ]

    output = []
    failures = 0

    for row in rows:
        layout, mode, cursor = row["layout"], row["mode"], row["cursor"]
        is_method = layout == "method"
        # unrelated has no internal() and extra() returns 5 -> exit 8;
        # safe/other-owner run main+extra+internal = 3+5+3 = 11;
        # open/closed/deep have the closed/open caller also return BONUS=3.
        expected_before = (
            8 if mode == "unrelated"
            else 11 if mode in ("safe", "other-owner")
            else 9
        )
        wire = row["wire"]
        checks = {"before": row["before"] == expected_before}

        if mode in ("closed", "deep"):
            checks["atomic-refusal"] = (
                "result" not in wire
                and "rename/" in wire.get("error", {}).get("message", "")
            )
        else:
            decl = _at("left.mt", 3, 20) if is_method else _at("left.mt", 0, 16)
            use = _at("main.mt", 4 + (1 if is_method else 0), 13)
            expected = [decl, use]
            if mode != "unrelated":
                internal = (
                    _at("left.mt", 8, 13) if is_method else _at("left.mt", 4, 11)
                )
                expected.append(internal)
            if mode == "open":
                expected.append(
                    _at("other.mt", 3 + (1 if is_method else 0), 13)
                )

            origin = {"decl": decl, "use": use, "other": expected[-1]}[cursor]
            def location(item):
                if not isinstance(item, dict) or "uri" not in item or "range" not in item:
                    return None
                return _span(item["uri"].rsplit("/", 1)[-1], item)
            def exact_locations(items, wanted):
                if not isinstance(items, list):
                    return False
                actual = [location(item) for item in items]
                return None not in actual and sorted(actual) == sorted(wanted)
            checks["definition"] = location(row["definition"]) == decl
            checks["references"] = exact_locations(row["references"], expected)
            checks["uses"] = exact_locations(row["uses"], expected[1:])
            prep = row["prepareRename"]
            checks["prepare"] = (
                isinstance(prep, dict) and "range" in prep
                and _span(origin[0], prep) == origin
            )
            changes = (wire.get("result") or {}).get("changes", {})
            normalized = {}
            for uri, edits in changes.items():
                normalized[uri.split("/")[-1]] = edits
            actual_edits = sorted(
                (_span(file_name, edit), edit["newText"])
                for file_name, edits in normalized.items()
                for edit in edits
            )
            expected_edits = [(span, NEW_NAME) for span in sorted(expected)]
            checks["edits"] = (
                "error" not in wire and actual_edits == expected_edits
            )
            checks["runtime"] = row.get("after") == expected_before

        bad = [name for name, ok in checks.items() if not ok]
        if bad:
            output.append(f"{layout} {mode} {cursor} FAIL {','.join(bad)}")
            failures += 1
        else:
            output.append(f"{layout} {mode} {cursor} PASS")

    output.append(f"{len(rows) - failures} passed, {failures} failed")
    return failures == 0, output


def recursion_files():
    left = (
        "public function BONUS(depth: int) -> int:\n"
        "    if depth <= 0:\n"
        "        return 3\n"
        "    return BONUS(depth - 1)\n"
    )
    main = (
        "import left as a\n"
        "\n"
        "function main() -> int:\n"
        "    return a.BONUS(2)\n"
    )
    return {"left.mt": left, "main.mt": main}


def occurrence_spans(files):
    spans = []
    for name, text in files.items():
        for li, line in enumerate(text.splitlines()):
            start = 0
            while True:
                col = line.find(TARGET, start)
                if col < 0:
                    break
                before = line[col - 1] if col > 0 else ""
                after_idx = col + len(TARGET)
                after = line[after_idx] if after_idx < len(line) else ""
                if not (before.isalnum() or before == "_") and not (
                    after.isalnum() or after == "_"
                ):
                    spans.append((name, li, col, li, col + len(TARGET)))
                start = col + len(TARGET)
    return sorted(spans)


def check_recursion():
    """Self-recursive target call: BONUS calls its own name in its body.

    The matrix internal()->BONUS() case is a separate caller; this is genuine
    recursion and must still publish the declaration + recursive-use edits
    rather than atomically refuse, with the renamed program building and
    returning the same value.
    """
    files = recursion_files()
    output = []
    failures = 0

    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for name, text in files.items():
            (root / name).write_text(text)

        before = run_app(root)
        if before != 3:
            return False, [
                f"recursion fixture invalid: app exit {before}, expected 3"
            ]

        expected = occurrence_spans(files)
        decl_span = next(s for s in expected if s[0] == "left.mt" and s[1] == 0)
        use_spans = [s for s in expected if s != decl_span]
        if len(expected) != 3 or len(use_spans) != 2:
            return False, [
                f"recursion fixture expected decl + 2 uses, found {expected}"
            ]

        srv = rmc.Server(str(root))
        try:
            srv.send(
                "initialize",
                dict(rootUri=root.as_uri(), capabilities={}, processId=None),
            )
            srv.send("initialized", {}, False)
            for name, text in files.items():
                srv.send(
                    "textDocument/didOpen",
                    dict(
                        textDocument=dict(
                            uri=(root / name).as_uri(),
                            version=1,
                            languageId="milktea",
                            text=text,
                        )
                    ),
                    False,
                )

            main_lines = files["main.mt"].splitlines()
            use_line = next(i for i, l in enumerate(main_lines) if TARGET in l)
            use_col = main_lines[use_line].index(TARGET)
            left0 = files["left.mt"].splitlines()[0]
            cursors = [
                ("use", dict(
                    textDocument=dict(uri=(root / "main.mt").as_uri()),
                    position=dict(line=use_line, character=use_col),
                )),
                ("decl", dict(
                    textDocument=dict(uri=(root / "left.mt").as_uri()),
                    position=dict(line=0, character=left0.index(TARGET)),
                )),
            ]

            for cursor_label, params in cursors:
                wire = {}
                refs_decl = None
                refs_uses = None
                for method, extra in [
                    ("definition", {}),
                    ("references", dict(context=dict(includeDeclaration=True))),
                    ("references", dict(context=dict(includeDeclaration=False))),
                    ("prepareRename", {}),
                    ("rename", dict(newName=NEW_NAME)),
                ]:
                    resp = srv.send(
                        "textDocument/" + method, dict(**params, **extra)
                    )
                    if method == "rename":
                        wire = resp if isinstance(resp, dict) else {}
                    elif method == "references" and refs_decl is None:
                        refs_decl = (
                            resp.get("result", resp.get("error"))
                            if isinstance(resp, dict) else None
                        )
                    elif method == "references":
                        refs_uses = (
                            resp.get("result", resp.get("error"))
                            if isinstance(resp, dict) else None
                        )

                checks = {}
                result = wire.get("result") if isinstance(wire, dict) else None
                changes = (
                    (result or {}).get("changes", {})
                    if isinstance(result, dict) else {}
                )
                normalized = {}
                for uri, edits in changes.items():
                    normalized[uri.split("/")[-1]] = edits
                actual_edits = sorted(
                    (_span(fn, ed), ed.get("newText"))
                    for fn, edits in normalized.items()
                    for ed in edits
                )
                checks["edits"] = (
                    "error" not in wire
                    and actual_edits == [(sp, NEW_NAME) for sp in expected]
                )

                def ref_spans(items):
                    if not isinstance(items, list):
                        return None
                    out = []
                    for it in items:
                        if (
                            not isinstance(it, dict)
                            or "uri" not in it
                            or "range" not in it
                        ):
                            return None
                        out.append(_span(it["uri"].rsplit("/", 1)[-1], it))
                    return sorted(out)

                checks["references-decl"] = ref_spans(refs_decl) == sorted(expected)
                checks["references-uses"] = ref_spans(refs_uses) == sorted(use_spans)

                after = before
                if changes:
                    for uri, edits in changes.items():
                        name = uri.split("/")[-1]
                        lines = files[name].splitlines(True)
                        for edit in sorted(
                            edits,
                            key=lambda e: tuple(e["range"]["start"].values()),
                            reverse=True,
                        ):
                            st, en = edit["range"]["start"], edit["range"]["end"]
                            ln = st["line"]
                            lines[ln] = (
                                lines[ln][: st["character"]]
                                + edit["newText"]
                                + lines[ln][en["character"]:]
                            )
                        (root / name).write_text("".join(lines))
                    after = run_app(root)
                    for name, text in files.items():
                        (root / name).write_text(text)
                checks["runtime"] = after == before

                bad = [k for k, ok in checks.items() if not ok]
                if bad:
                    output.append(f"recursion {cursor_label} FAIL {','.join(bad)}")
                    failures += 1
                else:
                    output.append(f"recursion {cursor_label} PASS")
        finally:
            srv.close()

    return failures == 0, output


def ownership_files():
    """Provider co-locates a free function BONUS() and an unrelated Other.BONUS().

    The free function has exactly two real callers (left.internal and main via
    a.BONUS); Other.BONUS is a different declaration identity with its own
    caller (other_extra -> t.BONUS) and must never be counted or renamed as the
    free function.
    """
    left = (
        "public function BONUS() -> int:\n"
        "    return 3\n"
        "\n"
        "public function internal() -> int:\n"
        "    return BONUS()\n"
        "\n"
        "public function other_extra() -> int:\n"
        "    let t = Other(base = 5)\n"
        "    return t.BONUS()\n"
        "\n"
        "struct Other:\n"
        "    base: int\n"
        "\n"
        "extending Other:\n"
        "    function BONUS() -> int:\n"
        "        return this.base\n"
    )
    main = (
        "import left as a\n"
        "\n"
        "function main() -> int:\n"
        "    return a.BONUS() + a.internal() + a.other_extra()\n"
    )
    return {"left.mt": left, "main.mt": main}


def _owner_ref_spans(items):
    """Sorted (file, sl, sc, el, ec) spans for an LSP references result."""
    if not isinstance(items, list):
        return None
    out = []
    for it in items:
        if not isinstance(it, dict) or "uri" not in it or "range" not in it:
            return None
        out.append(_span(it["uri"].rsplit("/", 1)[-1], it))
    return sorted(out)


def _owner_def_spans(result):
    """Definition result (Location or Location[]) -> sorted span list."""
    if isinstance(result, dict) and "uri" in result and "range" in result:
        return [_span(result["uri"].rsplit("/", 1)[-1], result)]
    if isinstance(result, list):
        spans = []
        for it in result:
            if isinstance(it, dict) and "uri" in it and "range" in it:
                spans.append(_span(it["uri"].rsplit("/", 1)[-1], it))
        return sorted(spans)
    return []


def _apply_owner_changes(root, files, changes):
    """Apply a rename WorkspaceEdit to disk, build/run, then restore files.

    Returns the process exit code (int) or the build stderr (str).  The
    in-memory LSP server buffers are untouched; this only exercises the
    emitted edit set through a real compile+run and always restores disk.
    """
    try:
        for uri, edits in changes.items():
            name = uri.split("/")[-1]
            lines = files[name].splitlines(True)
            for edit in sorted(
                edits,
                key=lambda e: tuple(e["range"]["start"].values()),
                reverse=True,
            ):
                st, en = edit["range"]["start"], edit["range"]["end"]
                ln = st["line"]
                lines[ln] = (
                    lines[ln][: st["character"]]
                    + edit["newText"]
                    + lines[ln][en["character"]:]
                )
            (root / name).write_text("".join(lines))
        return run_app(root)
    finally:
        for name, text in files.items():
            (root / name).write_text(text)


def owner_identity_suite(label, files, origins, free_decl, free_spans,
                         method_decl, method_spans, expected_runtime):
    """Every-occurrence canonical callable identity regression.

    `origins` is an ordered list of (origin_label, file, line, col, kind)
    where kind is "free" or "method".  For each cursor it pins exact
    definition, references with and without the declaration, prepareRename,
    the exact rename WorkspaceEdit (newName REWARD), and a real compile+run
    after applying the edits.  Free and method same-spelling declarations
    are separate identities: a method cursor must bind to the method
    declaration and edit only method occurrences, and a free cursor must
    bind to the free declaration and edit only free occurrences.
    """
    output = []
    failures = 0
    identities = {
        "free": (free_decl, sorted(free_spans)),
        "method": (method_decl, sorted(method_spans)),
    }
    all_identity_spans = sorted(free_spans) + sorted(method_spans)

    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for name, text in files.items():
            (root / name).write_text(text)

        before = run_app(root)
        if before != expected_runtime:
            return False, [
                f"{label} fixture invalid: app exit {before!r}, "
                f"expected {expected_runtime}"
            ]

        all_spans = occurrence_spans(files)
        if sorted(all_spans) != sorted(all_identity_spans):
            return False, [
                f"{label} fixture textual spans mismatch: expected "
                f"{sorted(all_identity_spans)}, found {sorted(all_spans)}"
            ]

        srv = rmc.Server(str(root))
        try:
            srv.send(
                "initialize",
                dict(rootUri=root.as_uri(), capabilities={}, processId=None),
            )
            srv.send("initialized", {}, False)
            for name, text in files.items():
                srv.send(
                    "textDocument/didOpen",
                    dict(
                        textDocument=dict(
                            uri=(root / name).as_uri(),
                            version=1,
                            languageId="milktea",
                            text=text,
                        )
                    ),
                    False,
                )

            for origin_label, fn, line, col, kind in origins:
                decl, id_spans = identities[kind]
                expected_set = sorted(id_spans)
                expected_uses = sorted(s for s in id_spans if s != decl)
                origin_span = (fn, line, col, line, col + len(TARGET))
                params = dict(
                    textDocument=dict(uri=(root / fn).as_uri()),
                    position=dict(line=line, character=col),
                )

                wire = {}
                refs_decl = None
                refs_uses = None
                prep = None
                definition = None
                for method, extra in [
                    ("definition", {}),
                    ("references", dict(context=dict(includeDeclaration=True))),
                    ("references", dict(context=dict(includeDeclaration=False))),
                    ("prepareRename", {}),
                    ("rename", dict(newName=NEW_NAME)),
                ]:
                    resp = srv.send(
                        "textDocument/" + method, dict(**params, **extra)
                    )
                    if not isinstance(resp, dict):
                        continue
                    if method == "rename":
                        wire = resp
                    elif method == "definition":
                        definition = resp.get("result", resp.get("error"))
                    elif method == "references" and refs_decl is None:
                        refs_decl = resp.get("result", resp.get("error"))
                    elif method == "references":
                        refs_uses = resp.get("result", resp.get("error"))
                    elif method == "prepareRename":
                        prep = resp.get("result", resp.get("error"))

                checks = {}

                checks["definition"] = _owner_def_spans(definition) == [decl]

                decl_spans = _owner_ref_spans(refs_decl)
                use_spans = _owner_ref_spans(refs_uses)
                checks["references-decl"] = decl_spans == expected_set
                checks["references-uses"] = use_spans == expected_uses

                prep_span = None
                if isinstance(prep, dict) and "range" in prep:
                    try:
                        prep_span = _span(fn, prep)
                    except Exception:
                        prep_span = None
                checks["prepare"] = prep_span == origin_span

                result = wire.get("result") if isinstance(wire, dict) else None
                rename_error = (
                    bool(wire.get("error")) if isinstance(wire, dict) else True
                )
                changes = (
                    (result or {}).get("changes", {})
                    if isinstance(result, dict) else {}
                )
                normalized = {}
                for uri, edits in changes.items():
                    normalized[uri.split("/")[-1]] = edits
                actual_edits = sorted(
                    (_span(file_name, ed), ed.get("newText"))
                    for file_name, edits in normalized.items()
                    for ed in edits
                )
                expected_edits = [(sp, NEW_NAME) for sp in expected_set]
                checks["edits"] = (
                    not rename_error and actual_edits == expected_edits
                )

                after = before
                if changes:
                    after = _apply_owner_changes(root, files, changes)
                checks["runtime"] = after == expected_runtime

                bad = [k for k, ok in checks.items() if not ok]
                if bad:
                    output.append(
                        f"{label} {origin_label} FAIL {','.join(bad)}"
                    )
                    failures += 1
                else:
                    output.append(f"{label} {origin_label} PASS")
        finally:
            srv.close()

    return failures == 0, output


def check_ownership():
    """Same-provider owner identity: free BONUS vs Other.BONUS.

    Fires from every BONUS occurrence: the free declaration (0,16), the
    internal bare call (4,11), the imported qualified call in main (3,13),
    the Other.BONUS method call (8,13) and the private method declaration
    (14,13).  Free cursors must rename exactly the three free spans; method
    cursors must resolve to the method declaration and rename exactly the
    two method spans -- never the unrelated free function.
    """
    files = ownership_files()

    free_decl = ("left.mt", 0, 16, 0, 21)
    free_expected = [
        free_decl,
        ("left.mt", 4, 11, 4, 16),   # internal() bare call to free BONUS
        ("main.mt", 3, 13, 3, 18),   # qualified a.BONUS() call
    ]
    method_decl = ("left.mt", 14, 13, 14, 18)
    other_expected = [
        ("left.mt", 8, 13, 8, 18),   # other_extra(): t.BONUS() on Other
        method_decl,                 # Other.BONUS method declaration
    ]

    origins = [
        ("use",         "main.mt", 3, 13,  "free"),
        ("decl",        "left.mt", 0, 16,  "free"),
        ("internal",    "left.mt", 4, 11,  "free"),
        ("method-call", "left.mt", 8, 13,  "method"),
        ("method-decl", "left.mt", 14, 13, "method"),
    ]

    return owner_identity_suite(
        "ownership", files, origins,
        free_decl, free_expected,
        method_decl, other_expected,
        11,
    )


def exported_owner_files():
    """Exported Other + method, with both calls on one importer line.

    The provider co-locates the free BONUS() and a now-public Other.BONUS;
    main constructs an exported Other and calls t.BONUS() next to the
    module-qualified a.BONUS() on the same return line.  Runtime is
    Other(base=13).BONUS() (13) + free BONUS() (3) = 16.
    """
    left = (
        "public function BONUS() -> int:\n"
        "    return 3\n"
        "\n"
        "public struct Other:\n"
        "    base: int\n"
        "\n"
        "extending Other:\n"
        "    public function BONUS() -> int:\n"
        "        return this.base\n"
    )
    main = (
        "import left as a\n"
        "\n"
        "function main() -> int:\n"
        "    let t = a.Other(base = 13)\n"
        "    return t.BONUS() + a.BONUS()\n"
    )
    return {"left.mt": left, "main.mt": main}


def exported_owner_hover_files():
    """Phase-5 hover parity fixture (prompt): Second.BONUS(n:int) suffix/decoy context.

    Runtime: u.BONUS(2) + t.BONUS() + a.BONUS() = (7+2) + 13 + 3 = 25.
    """
    left = (
        "public function BONUS() -> int:\n"
        "    return 3\n"
        "\n"
        "public struct Other:\n"
        "    base: int\n"
        "\n"
        "extending Other:\n"
        "    public function BONUS() -> int:\n"
        "        return this.base\n"
        "\n"
        "public struct Second:\n"
        "    base: int\n"
        "\n"
        "extending Second:\n"
        "    public function BONUS(n: int) -> int:\n"
        "        return this.base + n\n"
        "    public function BONUS2() -> int:\n"
        "        return this.base + 100\n"
    )
    main = (
        "import left as a\n"
        "\n"
        "function main() -> int:\n"
        "    let t = a.Other(base = 13)\n"
        "    let u = a.Second(base = 7)\n"
        "    return u.BONUS(2) + t.BONUS() + a.BONUS()\n"
    )
    return {"left.mt": left, "main.mt": main}


def exported_owner_hover_reversed_files():
    """Phase-5 reversed-order/suffix-decoy fixture."""
    left = (
        "public struct Second:\n"
        "    base: int\n"
        "\n"
        "extending Second:\n"
        "    public function BONUS(n: int) -> int:\n"
        "        return this.base + n\n"
        "    public function BONUS2() -> int:\n"
        "        return this.base + 100\n"
        "\n"
        "public struct Other:\n"
        "    base: int\n"
        "\n"
        "extending Other:\n"
        "    public function BONUS() -> int:\n"
        "        return this.base\n"
        "\n"
        "public function BONUS() -> int:\n"
        "    return 3\n"
    )
    main = (
        "import left as a\n"
        "\n"
        "function main() -> int:\n"
        "    let t = a.Other(base = 13)\n"
        "    let u = a.Second(base = 7)\n"
        "    return u.BONUS(2) + t.BONUS() + a.BONUS()\n"
    )
    return {"left.mt": left, "main.mt": main}


def check_exported_owner_hover():
    """Phase-5 hover/def parity (prompt fixture): exact owner-qualified signature+position."""
    def run_queries(files, expected_runtime, queries, name):
        out=[]
        bad=0
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            for n,t in files.items(): (root/n).write_text(t)
            got = run_app(root)
            if got != expected_runtime:
                return False, [f"{name} runtime {got!r} != {expected_runtime!r}"]
            srv = rmc.Server(str(root))
            try:
                srv.send('initialize', dict(rootUri=root.as_uri(), capabilities={}, processId=None))
                srv.send('initialized', {}, False)
                for n,t in files.items():
                    srv.send('textDocument/didOpen', dict(textDocument=dict(uri=(root/n).as_uri(),version=1,languageId='milktea',text=t)), False)
                for fn,line,col,label,expect_def,expect_hover in queries:
                    p = dict(textDocument=dict(uri=(root/fn).as_uri()), position=dict(line=line,character=col))
                    d = srv.send('textDocument/definition', p).get('result')
                    h = srv.send('textDocument/hover', p).get('result')
                    ds = _owner_def_spans(d)[0] if _owner_def_spans(d) else d
                    hv = None
                    contents = (h or {}).get('contents')
                    value = contents.get('value') if isinstance(contents, dict) else contents
                    if isinstance(value, str):
                        for raw in value.splitlines():
                            ln = raw.strip()
                            if ln.startswith('```'):
                                continue
                            if ln:
                                hv = ln
                                break
                    if ds != expect_def:
                        out.append(f"{name} {label} def FAIL {ds}")
                        bad += 1
                    elif hv != expect_hover:
                        out.append(f"{name} {label} hover FAIL {hv!r}")
                        bad += 1
                    else:
                        out.append(f"{name} {label} PASS")
            finally:
                srv.close()
        return bad==0, out

    files = exported_owner_hover_files()
    queries = [
        ('left.mt', 7, 20, 'Other.decl', ('left.mt',7,20,7,25), 'function BONUS() -> int'),
        ('main.mt', 5, 26, 'Other.call', ('left.mt',7,20,7,25), 'function BONUS() -> int'),
        ('left.mt', 14, 20, 'Second.decl', ('left.mt',14,20,14,25), 'function BONUS(n: int) -> int'),
        ('main.mt', 5, 13, 'Second.call', ('left.mt',14,20,14,25), 'function BONUS(n: int) -> int'),
        ('left.mt', 0, 16, 'free.decl', ('left.mt',0,16,0,21), 'function BONUS() -> int'),
        ('main.mt', 5, 38, 'free.call', ('left.mt',0,16,0,21), 'function BONUS() -> int'),
        ('left.mt', 16, 20, 'BONUS2.decl', ('left.mt',16,20,16,26), 'function BONUS2() -> int'),
    ]
    ok, lines = run_queries(files, 25, queries, 'exported-owner-hover')

    rfiles = exported_owner_hover_reversed_files()
    rqueries = [
        ('left.mt', 4, 20, 'Second.decl', ('left.mt',4,20,4,25), 'function BONUS(n: int) -> int'),
        ('main.mt', 5, 13, 'Second.call', ('left.mt',4,20,4,25), 'function BONUS(n: int) -> int'),
        ('left.mt', 13, 20, 'Other.decl', ('left.mt',13,20,13,25), 'function BONUS() -> int'),
        ('main.mt', 5, 26, 'Other.call', ('left.mt',13,20,13,25), 'function BONUS() -> int'),
        ('left.mt', 16, 16, 'free.decl', ('left.mt',16,16,16,21), 'function BONUS() -> int'),
        ('main.mt', 5, 38, 'free.call', ('left.mt',16,16,16,21), 'function BONUS() -> int'),
        ('left.mt', 6, 20, 'BONUS2.decl', ('left.mt',6,20,6,26), 'function BONUS2() -> int'),
    ]
    ok2, lines2 = run_queries(rfiles, 25, rqueries, 'exported-owner-hover-reversed')
    return ok and ok2, lines + lines2


def check_exported_owner():
    """Cross-module exported method vs free function, same-line calls.

    The importer line `t.BONUS() + a.BONUS()` has two same-spelling calls
    with different owners (Other method vs module free function).  Each
    cursor must bind to its own declaration and rename only its own spans;
    the method declaration cursor must not be captured by the free function.
    """
    files = exported_owner_files()

    free_decl = ("left.mt", 0, 16, 0, 21)
    free_spans = [
        free_decl,
        ("main.mt", 4, 25, 4, 30),   # a.BONUS() module-qualified free call
    ]
    method_decl = ("left.mt", 7, 20, 7, 25)
    method_spans = [
        method_decl,                # exported Other.BONUS declaration
        ("main.mt", 4, 13, 4, 18),   # t.BONUS() receiver-bound method call
    ]

    origins = [
        ("free-decl",   "left.mt", 0, 16, "free"),
        ("method-decl", "left.mt", 7, 20, "method"),
        ("method-call", "main.mt", 4, 13, "method"),
        ("free-call",   "main.mt", 4, 25, "free"),
    ]

    return owner_identity_suite(
        "exported-owner", files, origins,
        free_decl, free_spans,
        method_decl, method_spans,
        16,
    )


def reversed_order_files():
    """Method declared before the same-named free function (order reversed).

    ownership_files() has the free BONUS at line 0 and Other.BONUS later; here
    struct + extending method come first, then the free function.  MilkTea
    resolves module-wide names, so calls still bind; this pins declaration
    order independence of the exact-self method resolution.
    """
    left = (
        "struct Other:\n"
        "    base: int\n"
        "\n"
        "extending Other:\n"
        "    function BONUS() -> int:\n"
        "        return this.base\n"
        "\n"
        "public function BONUS() -> int:\n"
        "    return 3\n"
        "\n"
        "public function internal() -> int:\n"
        "    return BONUS()\n"
        "\n"
        "public function other_extra() -> int:\n"
        "    let t = Other(base = 5)\n"
        "    return t.BONUS()\n"
    )
    main = (
        "import left as a\n"
        "\n"
        "function main() -> int:\n"
        "    return a.BONUS() + a.internal() + a.other_extra()\n"
    )
    return {"left.mt": left, "main.mt": main}


def check_reversed_order():
    """Method-first declaration order must not change owner identity."""
    files = reversed_order_files()

    free_decl = ("left.mt", 7, 16, 7, 21)
    free_spans = [
        free_decl,
        ("left.mt", 11, 11, 11, 16),   # internal() bare call to free BONUS
        ("main.mt", 3, 13, 3, 18),     # qualified a.BONUS() call
    ]
    method_decl = ("left.mt", 4, 13, 4, 18)
    method_spans = [
        ("left.mt", 15, 13, 15, 18),  # other_extra(): t.BONUS() on Other
        method_decl,                  # Other.BONUS method declaration
    ]

    origins = [
        ("use",         "main.mt", 3, 13,  "free"),
        ("free-decl",   "left.mt", 7, 16,  "free"),
        ("internal",    "left.mt", 11, 11, "free"),
        ("method-call", "left.mt", 15, 13, "method"),
        ("method-decl", "left.mt", 4, 13,  "method"),
    ]

    return owner_identity_suite(
        "reversed-order", files, origins,
        free_decl, free_spans,
        method_decl, method_spans,
        11,
    )


def recursive_method_files():
    """Co-located free BONUS and a recursive Calc.BONUS(depth) method.

    The method recurses through this.BONUS(depth - 1); the self-call and the
    importer's t.BONUS(2) bind to the method while a.BONUS() binds to the free
    function, with both calls on main's return line.
    """
    left = (
        "public function BONUS() -> int:\n"
        "    return 3\n"
        "\n"
        "public struct Calc:\n"
        "    base: int\n"
        "\n"
        "extending Calc:\n"
        "    public function BONUS(depth: int) -> int:\n"
        "        if depth <= 0:\n"
        "            return this.base\n"
        "        return this.BONUS(depth - 1)\n"
    )
    main = (
        "import left as a\n"
        "\n"
        "function main() -> int:\n"
        "    let t = a.Calc(base = 7)\n"
        "    return t.BONUS(2) + a.BONUS()\n"
    )
    return {"left.mt": left, "main.mt": main}


def check_recursive_method():
    """Recursive this.BONUS self-call + external t.BONUS vs free a.BONUS."""
    files = recursive_method_files()

    free_decl = ("left.mt", 0, 16, 0, 21)
    free_spans = [
        free_decl,
        ("main.mt", 4, 26, 4, 31),     # a.BONUS() module-qualified free call
    ]
    method_decl = ("left.mt", 7, 20, 7, 25)
    method_spans = [
        method_decl,                  # Calc.BONUS(depth) declaration
        ("left.mt", 10, 20, 10, 25),  # this.BONUS(depth - 1) recursive self-call
        ("main.mt", 4, 13, 4, 18),    # t.BONUS(2) receiver-bound call
    ]

    origins = [
        ("free-decl",      "left.mt", 0, 16,  "free"),
        ("method-decl",    "left.mt", 7, 20,  "method"),
        ("recursive-call", "left.mt", 10, 20, "method"),
        ("method-call",    "main.mt", 4, 13,  "method"),
        ("free-call",      "main.mt", 4, 26,  "free"),
    ]

    return owner_identity_suite(
        "recursive-method", files, origins,
        free_decl, free_spans,
        method_decl, method_spans,
        10,
    )


def main():
    rows = generate_rows()
    ok, lines = check_rows(rows)
    rec_ok, rec_lines = check_recursion()
    ok = ok and rec_ok
    lines = lines + rec_lines
    own_ok, own_lines = check_ownership()
    ok = ok and own_ok
    lines = lines + own_lines
    exp_ok, exp_lines = check_exported_owner()
    ok = ok and exp_ok
    lines = lines + exp_lines
    rev_ok, rev_lines = check_reversed_order()
    ok = ok and rev_ok
    lines = lines + rev_lines
    rmet_ok, rmet_lines = check_recursive_method()
    ok = ok and rmet_ok
    lines = lines + rmet_lines
    hover_ok, hover_lines = check_exported_owner_hover()
    ok = ok and hover_ok
    lines = lines + hover_lines
    for line in lines:
        print(line, flush=True)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
