#!/usr/bin/env python3
"""Permanent LSP rename-safety check over JSON-RPC stdio (M5.1.2).

The M5.1.2 review found `textDocument/rename` return a single declaration
edit for a multiline grouped local (`let sum = ( y + 1 )`): the LSP line scope
under-approximates a statement that spans physical lines inside brackets, so
the use on the continuation line was dropped and the client received a
partial WorkspaceEdit.  The handler now refuses that case with a JSON-RPC
error instead of sending a partial edit, while simple locals still return the
full edit set.  This pins:

* an open multiline grouped buffer is refused (never one partial edit);
* the same refusal holds for an unsaved/dirty buffer (didChange version),
  proving the in-memory document version is what gets analyzed;
* a simple local returns two edits;
* UTF-16 position encoding yields correct ranges on a multibyte line.

Stdlib only.

    tools/rename_lsp_check.py /path/to/mtc
"""

import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

if len(sys.argv) != 2:
    print("usage: tools/rename_lsp_check.py /path/to/mtc", file=sys.stderr)
    sys.exit(2)

EXE = Path(sys.argv[1]).resolve()
FAILURES = []

MULTI = (
    "function f(flag: bool) -> int:\n"
    "    if flag:\n"
    "        let y = 1\n"
    "        let sum = (\n"
    "            y\n"
    "            + 1\n"
    "        )\n"
    "    let y = 2\n"
    "    return y\n"
)
SIMPLE = "function f() -> int:\n    let y = 1\n    return y\n"
# 🍵 is 4 UTF-8 bytes but 2 UTF-16 code units; the use `y` is on this line.
UTF16 = "function f() -> int:\n    let y = 1\n    return \"🍵\" + y\n"


def drive(initial_text, position, new_name, dirty_text=None):
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        doc_file = root / "score.mt"
        doc_file.write_text(initial_text)
        doc = dict(uri=doc_file.as_uri())
        frames = []
        request_id = [0]

        def add(method, params, request=True):
            obj = dict(jsonrpc="2.0", method=method, params=params)
            if request:
                request_id[0] += 1
                obj["id"] = request_id[0]
            body = json.dumps(obj).encode()
            frames.append(b"Content-Length: %d\r\n\r\n" % len(body) + body)

        add("initialize", dict(processId=None, rootUri=root.as_uri(), capabilities={}))
        add("initialized", {}, False)
        add(
            "textDocument/didOpen",
            dict(
                textDocument=dict(
                    **doc, languageId="milktea", version=1, text=initial_text
                )
            ),
            False,
        )
        if dirty_text is not None:
            add(
                "textDocument/didChange",
                dict(
                    textDocument=dict(**doc, version=2),
                    contentChanges=[{"text": dirty_text}],
                ),
                False,
            )
        line, character = position
        add(
            "textDocument/rename",
            dict(
                textDocument=doc,
                position=dict(line=line, character=character),
                newName=new_name,
            ),
        )
        add("shutdown", None)
        add("exit", None, False)

        result = subprocess.run(
            [EXE, "lsp", "--stdio"],
            cwd=root,
            input=b"".join(frames),
            capture_output=True,
            timeout=30,
        )
        responses = [
            json.loads(chunk)
            for chunk in re.split(rb"Content-Length: \d+\r\n\r\n", result.stdout)
            if chunk.strip()
        ]
        for response in responses:
            if "method" in response:
                continue
            if "error" in response:
                return response
            res = response.get("result")
            if isinstance(res, dict) and "changes" in res:
                return response
        return None


def expect_refusal(name, reply):
    error = (reply or {}).get("error")
    if error is None:
        FAILURES.append(
            (name, "expected a rename/incomplete refusal error, got %r" % (reply,))
        )
        print("FAIL %s: no refusal" % name)
        return
    if error.get("code") != -32603 or "rename/incomplete" not in error.get("message", ""):
        FAILURES.append((name, "unexpected error shape: %r" % (error,)))
        print("FAIL %s: wrong error %r" % (name, error))
        return
    if "result" in (reply or {}):
        FAILURES.append((name, "refusal must not carry a WorkspaceEdit result"))
        print("FAIL %s: refusal carried a result" % name)
        return
    print("PASS %-34s refused" % name)


def expect_edits(name, reply, count, new_name):
    if reply is None or "error" in reply:
        FAILURES.append((name, "expected %d edits, got %r" % (count, reply)))
        print("FAIL %s: %r" % (name, reply))
        return []
    changes = reply.get("result", {}).get("changes", {})
    edits = next(iter(changes.values()), [])
    if len(edits) != count:
        FAILURES.append((name, "expected %d edits, got %d: %r" % (count, len(edits), edits)))
        print("FAIL %s: %d edits" % (name, len(edits)))
        return edits
    for edit in edits:
        if edit.get("newText") != new_name:
            FAILURES.append((name, "unexpected newText in %r" % (edit,)))
    print("PASS %-34s %d edits" % (name, len(edits)))
    return edits


r_open = drive(MULTI, (2, 12), "inner")
expect_refusal("open multiline grouped local", r_open)

r_dirty = drive(SIMPLE, (2, 12), "inner", dirty_text=MULTI)
expect_refusal("dirty unsaved buffer (didChange)", r_dirty)

r_simple = drive(SIMPLE, (1, 8), "inner")
expect_edits("simple local returns full set", r_simple, 2, "inner")

r_utf16 = drive(UTF16, (1, 8), "inner")
utf_edits = expect_edits("utf16 multibyte line", r_utf16, 2, "inner")
use_edits = [e for e in utf_edits if e["range"]["start"]["line"] == 2]
if len(use_edits) != 1:
    FAILURES.append(("utf16 multibyte line", "missing the line-2 use edit: %r" % utf_edits))
else:
    use_char = use_edits[0]["range"]["start"]["character"]
    # Byte 0-based offset of `y` is 20; the emoji is 4 bytes but 2 UTF-16 units,
    # so the UTF-16 character is 20 - 4 + 2 = 18.
    if use_char != 18:
        FAILURES.append(("utf16 multibyte line", "expected use character 18, got %d" % use_char))
    else:
        print("PASS %-34s use range UTF-16 char=18" % "utf16 multibyte line")

if FAILURES:
    print("\n%d LSP rename check failure(s):" % len(FAILURES))
    for name, message in FAILURES:
        print("[FAIL] %s: %s" % (name, message))
    sys.exit(1)

print("\nAll LSP rename safety checks passed.")
