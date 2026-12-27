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


def main():
    rows = generate_rows()
    ok, lines = check_rows(rows)
    for line in lines:
        print(line, flush=True)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
