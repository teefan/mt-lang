#!/usr/bin/env python3
"""Permanent B7 edge regression: closed-dependency rename safety by symbol kind.

Drives the real `mtc lsp --stdio` server through `rename_memory_check.Server`
over the B7 review matrix:

  3 layouts (free function, instance method, module constant)
  x 4 dependency modes (closed, deep, safe, open)
  x 2 cursors (use, declaration) = 24 rows.

The provider `left.mt` exports a same-named `BONUS`; `main.mt` imports it and
`other.mt` is a second importer.  In `closed` mode only main+left are open and
other.mt is a closed caller that itself uses BONUS; in `deep` mode the closed
caller is a transitive `middle.mt`; in `safe` mode the closed other.mt is
unrelated (it does not reference BONUS); in `open` mode every document is open.

The eight red regressions are the function and method closed/deep rows: the
old open-path identifier scan published two edits (left + main) and left the
real closed call behind, so applying the WorkspaceEdit turned a working
exit-6 program into an unknown member/method compile error.  Constants
already refuse atomically, and the closed-unrelated (safe) and all-open
positives must keep producing complete edits -- a blanket refusal of every
closed dependency fails the contract.

This is the committed failing coverage that precedes the semantic-route
repair; the kit's edges.py/check_edges.py is the independent oracle
(16 passed, 8 failed at the B6 tip).

Usage: python3 tools/rename_b7_edges_check.py /absolute/path/to/mtc
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

if len(sys.argv) < 2:
    print("usage: rename_b7_edges_check.py /absolute/path/to/mtc", file=sys.stderr)
    sys.exit(2)

EXE = Path(sys.argv[1]).resolve()

sys.path.insert(0, str(ROOT / "tools"))
_saved_argv = list(sys.argv)
sys.argv = [_saved_argv[0], str(EXE)]
import rename_memory_check as rmc  # noqa: E402
sys.argv = _saved_argv
rmc.EXE = EXE

LAYOUTS = ("function", "method", "constant")
MODES = ("closed", "deep", "safe", "open")
CURSORS = ("use", "decl")
NEW_NAME = "REWARD"
TARGET = "BONUS"


def build_files(layout, mode):
    """Return (files, main_src) for one matrix cell.

    `files` maps basename -> current text; `main_src` is main.mt's text so the
    caller can locate the use cursor.  Mirrors the B7 kit edges.py fixture.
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
        + (read if mode != "safe" else "5")
        + "\n"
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
    )
    if proc.returncode:
        return proc.stderr.decode()[:300]
    return subprocess.run([root / "app"], cwd=root, capture_output=True).returncode


def cursor_params(root, files, src, label):
    if label == "use":
        line = next(i for i, l in enumerate(src.splitlines()) if TARGET in l)
        path = "main.mt"
    else:
        line = 3 if _layout_of(files) == "method" else 0
        path = "left.mt"
    text_line = files[path].splitlines()[line]
    character = text_line.index(TARGET)
    return dict(
        textDocument=dict(uri=(root / path).as_uri()),
        position=dict(line=line, character=character),
    )


def _layout_of(files):
    # The method fixture is the only one with an extending Box block.
    return "method" if "extending Box" in files["left.mt"] else (
        "function" if "public function BONUS" in files["left.mt"] else "constant"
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
                        ("use", cursor_params(root, files, src, "use")),
                        ("decl", cursor_params(root, files, src, "decl")),
                    ]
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
        for cursor in CURSORS
    )
    actual_keys = sorted(
        (r["layout"], r["mode"], r["cursor"]) for r in rows
    )
    if expected_keys != actual_keys:
        return False, [
            f"missing/extra row: expected {len(expected_keys)} rows, got {len(actual_keys)}"
        ]

    decl_span = {"constant": (0, 13), "method": (3, 20), "function": (0, 16)}
    output = []
    failures = 0

    for row in rows:
        layout, mode, cursor = row["layout"], row["mode"], row["cursor"]
        expected_before = 8 if mode == "safe" else 6
        wire = row["wire"]
        checks = {"before": row["before"] == expected_before}

        if mode in ("closed", "deep"):
            checks["atomic-refusal"] = (
                "result" not in wire
                and "rename/" in wire.get("error", {}).get("message", "")
            )
        else:
            is_method = 1 if layout == "method" else 0
            expected = [
                _at("left.mt", *decl_span[layout]),
                _at("main.mt", 4 + is_method, 13),
            ]
            if mode == "open":
                expected.append(_at("other.mt", 3 + is_method, 13))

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
