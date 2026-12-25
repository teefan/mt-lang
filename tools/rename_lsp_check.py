#!/usr/bin/env python3
"""Permanent LSP rename-safety check over JSON-RPC stdio (M5.1.3).

M5.1.3 routes ordinary local renames through the same validated, in-memory
engine as the CLI (`query.rename.inspect_source`), over the current unsaved
buffer.  The engine returns the complete proven edit set, or the handler sends
a `rename/incomplete` JSON-RPC error with no WorkspaceEdit; a partial or
retargeted edit is never sent.  The M5.1.2 multiline grouped-local case
(`let sum = ( y + 1 )`) that the lexical LSP scope under-approximated now gets
the complete declaration-plus-continuation edit set (a clean refusal is still
accepted when completeness cannot be proven).  This pins:

* a multiline grouped local returns the complete edit set or a refusal, never
  one partial edit;
* the same holds for an unsaved/dirty buffer (didChange version), proving the
  in-memory document version is what gets analyzed;
* a simple local returns two edits;
* an inline named call keeps its argument label (no `g(y = y)` retarget);
* an interpolated local returns the full edit set through the shared engine;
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


def expect_complete_or_refused(name, reply, complete_lines=None):
    """M5.1.3 shared-service contract: never a partial WorkspaceEdit.

    The handler delegates ordinary locals to the same validated in-memory
    engine as the CLI.  It either returns the complete, proven edit set or a
    `rename/incomplete` JSON-RPC error with no result.  The old lexical LSP
    scope under-approximated a multiline grouped expression and could send a
    declaration-only edit; the engine now proves the full set, so the multiline
    fixture returns both the declaration and continuation edits.  A refusal is
    still accepted for shapes whose completeness cannot be established.
    """
    if reply is None:
        FAILURES.append((name, "no JSON-RPC response"))
        print("FAIL %s: no response" % name)
        return
    if "error" in reply:
        error = reply.get("error") or {}
        valid = (
            error.get("code") == -32603
            and "rename/incomplete" in error.get("message", "")
            and "result" not in reply
        )
        if not valid:
            FAILURES.append((name, "bad refusal shape: %r" % (error,)))
            print("FAIL %s: wrong error %r" % (name, error))
            return
        print("PASS %-34s refused (no partial edit)" % name)
        return
    changes = (reply.get("result") or {}).get("changes") or {}
    edits = next(iter(changes.values()), [])
    if not edits:
        FAILURES.append((name, "neither edits nor a refusal: %r" % (reply,)))
        print("FAIL %s: empty result" % name)
        return
    lines = sorted(e["range"]["start"]["line"] for e in edits)
    if complete_lines is not None and lines != complete_lines:
        FAILURES.append(
            (name, "expected complete lines %r, got %r" % (complete_lines, lines))
        )
        print("FAIL %s: lines %r" % (name, lines))
        return
    if len(edits) < 2:
        FAILURES.append((name, "partial edit set: %r" % (edits,)))
        print("FAIL %s: only %d edit(s)" % (name, len(edits)))
        return
    print("PASS %-34s complete %d edits lines=%r" % (name, len(edits), lines))


r_open = drive(MULTI, (2, 12), "inner")
expect_complete_or_refused("open multiline grouped local", r_open, [2, 4])

r_dirty = drive(SIMPLE, (2, 12), "inner", dirty_text=MULTI)
expect_complete_or_refused("dirty unsaved buffer (didChange)", r_dirty, [2, 4])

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

# M5.1.3: ordinary locals go through the shared validated engine, so an inline
# named call keeps its argument label (the old lexical path retargeted it to
# g(y = y), 32 -> 13) and an interpolated program keeps compiling.
INLINE = (
    "function main() -> int:\n"
    "    let x = 3\n"
    "    return g(x = x)\n\n"
    "function g(x: int = 1, y: int = 2) -> int:\n"
    "    return x * 10 + y\n"
)
r_inline = drive(INLINE, (1, 8), "y")
expect_edits("inline named call keeps label", r_inline, 2, "y")

FSTRING = (
    "import std.stdio as io\n\n"
    "function main() -> int:\n"
    "    let x = 3\n"
    '    io.print_format(f"#{x}")\n'
    "    return 0\n"
)
r_fstring = drive(FSTRING, (3, 8), "y")
expect_edits("interpolated local via shared engine", r_fstring, 2, "y")

# M5.1.4 issue 1: a use cursor on a multiline continuation must resolve to the
# same local binding as the declaration cursor.  The old line-range gate sent
# the continuation use into the broad identity/lexical path and renamed the
# outer `let x = 2` / `return x` too (4 edits); with a later `let y = 5` that
# became a C redefinition (exit 7 -> build failure).  Both cursor positions on
# both sources must yield exactly the inner declaration + use pair (lines 2,4).
BOUNDARY = (
    "function main() -> int:\n"
    "    if true:\n"
    "        let x = 3\n"
    "        let sum = (\n"
    "            x\n"
    "            + 1\n"
    "        )\n"
    "    let x = 2\n"
    "    return x\n"
)
COLLISION = (
    "function main() -> int:\n"
    "    if true:\n"
    "        let x = 3\n"
    "        let sum = (\n"
    "            x\n"
    "            + 1\n"
    "        )\n"
    "    let y = 5\n"
    "    let x = 2\n"
    "    return x + y\n"
)
for case_name, text in [("plain", BOUNDARY), ("collision", COLLISION)]:
    for cursor_label, pos in [("declaration", (2, 12)), ("use", (4, 12))]:
        reply = drive(text, pos, "y")
        edits = expect_edits(
            "boundary %s %s" % (case_name, cursor_label), reply, 2, "y"
        )
        if len(edits) == 2:
            lines = sorted(e["range"]["start"]["line"] for e in edits)
            if lines != [2, 4]:
                FAILURES.append(
                    (
                        "boundary %s %s" % (case_name, cursor_label),
                        "expected only inner lines [2,4], got %r" % lines,
                    )
                )
                print(
                    "FAIL boundary %s %s: lines %r"
                    % (case_name, cursor_label, lines)
                )


# M5.1.4 issue 2: at 17 nested f-strings the deepest interpolation is beyond the
# bounded traversal.  The shared engine refuses and the LSP returns
# `rename/incomplete` with zero WorkspaceEdits (never a partial/retargeted edit).
def deep_source(n=17):
    expr = "#{x}"
    for _ in range(n):
        expr = '#{f"' + expr + '"}'
    expr += " / #{x}"
    return (
        "import std.stdio as io\n\n"
        "function main() -> int:\n"
        "    let x = 777\n"
        "    if true:\n"
        "        let x = 3\n"
        '        io.print_format(f"' + expr + '")\n'
        "    return 0\n\n"
        "function size(s: str) -> int:\n"
        "    return int<-s.len\n"
    )


r_deep = drive(deep_source(), (5, 12), "y")
expect_refusal("deep interpolation over capacity refuses", r_deep)

if FAILURES:
    print("\n%d LSP rename check failure(s):" % len(FAILURES))
    for name, message in FAILURES:
        print("[FAIL] %s: %s" % (name, message))
    sys.exit(1)

print("\nAll LSP rename safety checks passed.")
