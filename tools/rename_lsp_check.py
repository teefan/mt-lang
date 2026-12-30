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
UTF16 = 'function f() -> int:\n    let y = 1\n    return "🍵" + y\n'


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
    if error.get("code") != -32603 or "rename/incomplete" not in error.get(
        "message", ""
    ):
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
        FAILURES.append(
            (name, "expected %d edits, got %d: %r" % (count, len(edits), edits))
        )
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
    FAILURES.append(
        ("utf16 multibyte line", "missing the line-2 use edit: %r" % utf_edits)
    )
else:
    use_char = use_edits[0]["range"]["start"]["character"]
    # Byte 0-based offset of `y` is 20; the emoji is 4 bytes but 2 UTF-16 units,
    # so the UTF-16 character is 20 - 4 + 2 = 18.
    if use_char != 18:
        FAILURES.append(
            ("utf16 multibyte line", "expected use character 18, got %d" % use_char)
        )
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
                    "FAIL boundary %s %s: lines %r" % (case_name, cursor_label, lines)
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


# ---------------------------------------------------------------------------
# M5.1.5: proven definition identity for resolved non-local targets
# (methods, imported/qualified functions), with exact cross-file edits and
# apply-and-run equivalence, plus the global-function-in-interpolation refusal.
# ---------------------------------------------------------------------------


def _m515_pos(text, line_fragment, token):
    for i, line in enumerate(text.splitlines()):
        if line_fragment in line:
            return (i, line.index(token))
    raise AssertionError("line fragment not found: %r" % (line_fragment,))


def _m515_run(root, entry):
    r = subprocess.run(
        [EXE, "run", "-I", ".", entry],
        cwd=root,
        capture_output=True,
        timeout=90,
    )
    err = r.stderr.decode().replace(str(root), "ROOT")[:160]
    return [r.returncode, r.stdout.decode(), err]


def _m515_apply(root, changes):
    applied = {}
    for uri, edits in changes.items():
        path = Path(uri[7:]) if uri.startswith("file://") else Path(uri)
        lines = path.read_text().splitlines(True)
        for e in sorted(
            edits,
            key=lambda x: (
                x["range"]["start"]["line"],
                x["range"]["start"]["character"],
            ),
            reverse=True,
        ):
            s, en = e["range"]["start"], e["range"]["end"]
            assert s["line"] == en["line"], "unexpected multiline edit: %r" % (e,)
            i = s["line"]
            b = lines[i].encode("utf-16-le")
            lines[i] = (
                b[: 2 * s["character"]]
                + e["newText"].encode("utf-16-le")
                + b[2 * en["character"] :]
            ).decode("utf-16-le")
        text = "".join(lines)
        path.write_text(text)
        applied[path.name] = text
    return applied


def drive_project(files, entry, position, new_name, closed_files=()):
    """Open a multi-file disposable project, rename, apply and run before/after.

    Names in closed_files are written to disk but never sent via didOpen,
    simulating a declaration module the editor has not opened.
    """
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for name, text in files.items():
            (root / name).write_text(text)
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
        for name, text in files.items():
            if name in closed_files:
                continue
            add(
                "textDocument/didOpen",
                dict(
                    textDocument=dict(
                        uri=(root / name).as_uri(),
                        languageId="milktea",
                        version=1,
                        text=text,
                    )
                ),
                False,
            )
        line, character = position
        add(
            "textDocument/rename",
            dict(
                textDocument=dict(uri=(root / entry).as_uri()),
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
        reply = None
        for response in responses:
            if "method" in response:
                continue
            res = response.get("result")
            if "error" in response or (isinstance(res, dict) and "changes" in res):
                reply = response
                break
        changes = {}
        error = (reply or {}).get("error")
        res = (reply or {}).get("result")
        if isinstance(res, dict) and "changes" in res:
            changes = res["changes"]

        before = _m515_run(root, entry)
        applied = _m515_apply(root, changes) if changes else {}
        after = _m515_run(root, entry) if changes else before
        return dict(
            reply=reply,
            error=error,
            changes=changes,
            before=before,
            after=after,
            applied=applied,
        )


METHOD_SRC = (
    "function main() -> int:\n"
    "    var total: int = 0\n"
    "    let s = Sample(x = 1, y = 2)\n"
    "    total += s.sum()\n"
    "    total += make_sample().sum()\n"
    "    return total\n"
    "\n"
    "struct Sample:\n"
    "    x: int\n"
    "    y: int\n"
    "\n"
    "extending Sample:\n"
    "    function sum() -> int:\n"
    "        return this.x + this.y\n"
    "\n"
    "function make_sample() -> Sample:\n"
    "    return Sample(x = 2, y = 3)\n"
)
METHOD_USE = _m515_pos(METHOD_SRC, "s.sum()", "sum")
METHOD_DECL = _m515_pos(METHOD_SRC, "function sum()", "sum")

for cursor_label, pos in [("use", METHOD_USE), ("declaration", METHOD_DECL)]:
    r = drive_project({"main.mt": METHOD_SRC}, "main.mt", pos, "renamed_sum")
    tag = "method identity %s" % cursor_label
    if r["error"] is not None or len(r["changes"]) != 1:
        FAILURES.append(
            (tag, "expected one-file identity edits, got %r" % (r["reply"],))
        )
        print("FAIL %-34s %r" % (tag, r["reply"]))
        continue
    edits = next(iter(r["changes"].values()))
    lines = sorted(e["range"]["start"]["line"] for e in edits)
    if len(edits) != 3 or lines != [3, 4, 12]:
        FAILURES.append((tag, "expected 3 edits on lines [3,4,12], got %r" % (edits,)))
        print("FAIL %-34s edits=%r" % (tag, edits))
    bad_text = [e for e in edits if e.get("newText") != "renamed_sum"]
    if bad_text:
        FAILURES.append((tag, "unexpected newText: %r" % (bad_text,)))
    applied = r["applied"].get("main.mt", "")
    if applied.count("renamed_sum") != 3:
        FAILURES.append((tag, "expected def + 2 call renames, got %r" % (applied,)))
        print("FAIL %-34s applied=%r" % (tag, applied))
    if r["before"][0] != 8 or r["after"][:2] != r["before"][:2]:
        FAILURES.append(
            (tag, "runtime mismatch before=%r after=%r" % (r["before"], r["after"]))
        )
        print("FAIL %-34s runtime before=%r after=%r" % (tag, r["before"], r["after"]))
    if not any(f[0] == tag for f in FAILURES):
        print(
            "PASS %-34s 3 identity edits (def + 2 calls), apply+run rc=%s"
            % (tag, r["after"][0])
        )


IMP_MAIN_SRC = (
    "import flat_mod\n\nfunction main() -> int:\n    return flat_mod.flat_fn(5)\n"
)
FLAT_MOD_SRC = "public function flat_fn(value: int) -> int:\n    return value + 2\n"
IMP_POS = _m515_pos(IMP_MAIN_SRC, "flat_mod.flat_fn", "flat_fn")
r_imp = drive_project(
    {"main.mt": IMP_MAIN_SRC, "flat_mod.mt": FLAT_MOD_SRC},
    "main.mt",
    IMP_POS,
    "renamed_flat_fn",
)
imp_tag = "imported function two-file identity"
if r_imp["error"] is not None or len(r_imp["changes"]) != 2:
    FAILURES.append(
        (imp_tag, "expected two-file identity edits, got %r" % (r_imp["reply"],))
    )
    print("FAIL %-34s %r" % (imp_tag, r_imp["reply"]))
else:
    by_name = {}
    for uri, edits in r_imp["changes"].items():
        by_name[Path(uri[7:]).name if uri.startswith("file://") else uri] = edits
    if sorted(by_name) != ["flat_mod.mt", "main.mt"]:
        FAILURES.append((imp_tag, "URI set %r" % (sorted(by_name),)))
    main_e = by_name.get("main.mt", [])
    flat_e = by_name.get("flat_mod.mt", [])

    def _span(e):
        s, en = e["range"]["start"], e["range"]["end"]
        return (s["line"], s["character"], en["line"], en["character"])

    if (
        len(main_e) != 1
        or _span(main_e[0]) != (3, 20, 3, 27)
        or main_e[0].get("newText") != "renamed_flat_fn"
    ):
        FAILURES.append((imp_tag, "main.mt edit wrong: %r" % (main_e,)))
    if (
        len(flat_e) != 1
        or _span(flat_e[0]) != (0, 16, 0, 23)
        or flat_e[0].get("newText") != "renamed_flat_fn"
    ):
        FAILURES.append((imp_tag, "flat_mod.mt edit wrong: %r" % (flat_e,)))
    applied_main = r_imp["applied"].get("main.mt", "")
    applied_flat = r_imp["applied"].get("flat_mod.mt", "")
    if (
        "import flat_mod" not in applied_main
        or "flat_mod.renamed_flat_fn(5)" not in applied_main
        or "function renamed_flat_fn" not in applied_flat
    ):
        FAILURES.append(
            (
                imp_tag,
                "applied sources wrong: main=%r flat=%r" % (applied_main, applied_flat),
            )
        )
    if r_imp["before"][0] != 7 or r_imp["after"][:2] != r_imp["before"][:2]:
        FAILURES.append(
            (
                imp_tag,
                "runtime mismatch before=%r after=%r"
                % (r_imp["before"], r_imp["after"]),
            )
        )
        print(
            "FAIL %-34s runtime before=%r after=%r"
            % (imp_tag, r_imp["before"], r_imp["after"])
        )
    if not any(f[0] == imp_tag for f in FAILURES):
        print(
            "PASS %-34s two-file exact edits, apply+run rc=%s"
            % (imp_tag, r_imp["after"][0])
        )


# A global function used inside an f-string interpolation is invisible to the
# outer identity occurrence scan.  The rename must refuse the whole operation
# with zero edits rather than emit a partial outer-only edit that leaves the
# interpolation calling the old name.  This is independent of the depth cap:
# the interpolation is shallow and valid; the miss is the plain-token scan.
P_GLOBALFMT = (
    "import std.stdio as io\n"
    "\n"
    "function x() -> int:\n"
    "    return 3\n"
    "\n"
    "function main() -> int:\n"
    '    io.print_format(f"#{x()}")\n'
    "    return x()\n"
)
r_gf = drive(P_GLOBALFMT, (2, 9), "y")
expect_refusal("global function in interpolation refuses", r_gf)
_gf_err = (r_gf or {}).get("error") or {}
if _gf_err and "interpolated" not in _gf_err.get("message", ""):
    FAILURES.append(
        (
            "globalformat",
            "expected the interpolation-completeness refusal, got %r" % (_gf_err,),
        )
    )
    print("FAIL globalformat wrong refusal: %r" % (_gf_err,))

P_GLOBAL = (
    "function x() -> int:\n    return 3\n\nfunction main() -> int:\n    return x()\n"
)
r_g = drive(P_GLOBAL, (0, 9), "y")
expect_edits("ordinary global rename keeps working", r_g, 2, "y")

P_CAPTURE = (
    "function main() -> int:\n"
    "    let y = 3\n"
    "    if true:\n"
    "        let x = 1\n"
    "        return x + y\n"
    "    return y\n"
)
r_cap = drive(P_CAPTURE, (4, 15), "y")
expect_refusal("old/new name capture refuses", r_cap)

P_SIBLING = (
    "function main() -> int:\n"
    "    if false:\n"
    "        let x = 2\n"
    "        return x\n"
    "    else:\n"
    "        let x = 3\n"
    "        return x\n"
)
r_sib = drive(P_SIBLING, (6, 15), "y")
expect_edits("sibling if/else scope use", r_sib, 2, "y")

P_RADIX = (
    "import std.stdio as io\n"
    "\n"
    "function main() -> int:\n"
    "    let x = 31\n"
    '    io.print_format(f"#{x:x} #{x:b}")\n'
    "    return x\n"
)
r_rad = drive(P_RADIX, (3, 8), "y")
expect_edits("format-spec interpolation local", r_rad, 4, "y")

P_LABEL = (
    "function main() -> int:\n"
    "    let x = 3\n"
    "    return g(x = x)\n"
    "\n"
    "function g(x: int = 1, y: int = 2) -> int:\n"
    "    return x * 10 + y\n"
)
r_lbl = drive(P_LABEL, (2, 13), "y")
expect_refusal("direct named-argument label target refuses", r_lbl)


# ---------------------------------------------------------------------------
# M5.1.6: a same-named bare local is not renamed with a method, receiver and
# definition identity exclude other types, and a closed imported declaration
# fails closed.  Permanent form of the M5.1.6 review-kit cases.
# ---------------------------------------------------------------------------


def _m516_method_case(tag, src, new_name, expected_rc, pos=None):
    """Rename Sample.sum (the s.sum() use by default); require 3 method-only edits."""
    if pos is None:
        pos = _m515_pos(src, "s.sum()", "sum")
    r = drive_project({"main.mt": src}, "main.mt", pos, new_name)
    if r["error"] is not None or len(r["changes"]) != 1:
        FAILURES.append(
            (tag, "expected one-file identity edits, got %r" % (r["reply"],))
        )
        print("FAIL %-36s %r" % (tag, r["reply"]))
        return
    edits = next(iter(r["changes"].values()))
    expected = (
        src.replace("s.sum()", "s.%s()" % new_name)
        .replace("make_sample().sum()", "make_sample().%s()" % new_name)
        .replace("function sum()", "function %s()" % new_name, 1)
    )
    applied = r["applied"].get("main.mt", "")
    runtime_ok = (
        r["before"][0] == expected_rc
        and r["after"][0] == expected_rc
        and r["after"][:2] == r["before"][:2]
    )
    if len(edits) != 3 or applied != expected or not runtime_ok:
        FAILURES.append(
            (
                tag,
                "edits=%d before=%r after=%r applied=%r expected=%r"
                % (len(edits), r["before"], r["after"], applied, expected),
            )
        )
        print(
            "FAIL %-36s edits=%d rc %s->%s"
            % (tag, len(edits), r["before"][0], r["after"][0])
        )
        return
    print(
        "PASS %-36s 3 method-only edits, local untouched, apply+run rc=%s"
        % (tag, r["after"][0])
    )


# shadow: a bare `let sum = 5` local and its use must not follow the method.
SHADOW_SRC = METHOD_SRC.replace(
    "    return total",
    "    let sum = 5\n    return total + sum",
)
_m516_method_case("shadow same-named local preserved", SHADOW_SRC, "renamed_sum", 13)

# collision: sum -> total must not rename the local sum into a second `total`
# (the old 5-edit result created a C duplicate declaration, rc 13 -> build fail).
_m516_method_case("collision rename to existing var", SHADOW_SRC, "total", 13)

# capture: method sum -> points alongside a local sum and an inner points=9;
# the local sum/use stay, so the use is not captured by the inner points (22->26).
CAPTURE_SRC = METHOD_SRC.replace(
    "    return total",
    "    let sum = 5\n"
    "    if true:\n"
    "        let points = 9\n"
    "        return total + sum + points\n"
    "    return total",
)
_m516_method_case("capture local not rebound", CAPTURE_SRC, "points", 22)

# two-types: Other also defines sum(); only Sample's def + two calls are edited.
TWO_TYPES_SRC = (
    METHOD_SRC.replace(
        "    return total",
        "    let q = Other(x = 4)\n    return total + q.sum()",
    )
    + "\nstruct Other:\n    x: int\n\nextending Other:\n    function sum() -> int:\n        return this.x\n"
)
_m516_method_case("other-type method excluded", TWO_TYPES_SRC, "renamed_sum", 12)

# closed imported definition: flat_mod.mt is on disk but never didOpen.  Its
# declaration span is not an editable buffer, so refuse with zero edits rather
# than ship a main-only partial change (rc 7 -> unknown member / build failure).
r_closed = drive_project(
    {"main.mt": IMP_MAIN_SRC, "flat_mod.mt": FLAT_MOD_SRC},
    "main.mt",
    IMP_POS,
    "renamed_flat_fn",
    closed_files=("flat_mod.mt",),
)
_closed_err = r_closed.get("error")
_closed_reply = r_closed.get("reply") or {}
_closed_ok = (
    _closed_err is not None
    and "rename/incomplete" in str(_closed_err)
    and not r_closed["changes"]
    and not r_closed["applied"]
    and "result" not in _closed_reply
    and r_closed["before"][0] == 7
    and r_closed["after"][:2] == r_closed["before"][:2]
)
if not _closed_ok:
    FAILURES.append(
        (
            "closed imported definition refuses",
            "reply=%r before=%r after=%r"
            % (_closed_reply, r_closed["before"], r_closed["after"]),
        )
    )
    print("FAIL %-36s %r" % ("closed imported definition refuses", _closed_reply))
else:
    print(
        "PASS %-36s zero-edit refusal, rc=%s unchanged"
        % ("closed imported definition refuses", r_closed["after"][0])
    )


# ---------------------------------------------------------------------------
# M5.1.7: cursor-independent symbol classification.  The resolved declaration
# kind (method vs free/module function vs field) drives bare-occurrence policy,
# so a declaration-cursor rename equals the use-cursor rename; a field rename
# that cannot include its declaration/constructor labels fails closed; and a
# free function's legitimate bare intra-module calls are proven references.
# ---------------------------------------------------------------------------

# P0 cursor parity: the shadow/capture locals stay untouched when the rename
# starts at the method declaration (`function sum()`), not only at `s.sum()`.
_m516_method_case(
    "shadow decl cursor parity",
    SHADOW_SRC,
    "renamed_sum",
    13,
    pos=_m515_pos(SHADOW_SRC, "function sum()", "sum"),
)
_m516_method_case(
    "capture decl cursor parity",
    CAPTURE_SRC,
    "points",
    22,
    pos=_m515_pos(CAPTURE_SRC, "function sum()", "sum"),
)

# Field rename is only able to edit the read (`s.x`); the struct declaration
# (`x: int`) and constructor label (`x = 4`) are not proven, so the plan is
# partial.  Refuse atomically with zero edits and leave the rc=4 program intact.
FIELD_SRC = (
    "function main() -> int:\n"
    "    let s = Sample(x = 4)\n"
    "    return s.x\n"
    "\n"
    "struct Sample:\n"
    "    x: int\n"
)
r_field = drive_project(
    {"main.mt": FIELD_SRC},
    "main.mt",
    _m515_pos(FIELD_SRC, "s.x", "x"),
    "value",
)
_field_err = r_field.get("error")
_field_reply = r_field.get("reply") or {}
_field_ok = (
    _field_err is not None
    and "rename/incomplete" in str(_field_err)
    and not r_field["changes"]
    and not r_field["applied"]
    and "result" not in _field_reply
    and r_field["before"][0] == 4
    and r_field["after"][:2] == r_field["before"][:2]
)
if not _field_ok:
    FAILURES.append(
        (
            "field partial rename refuses",
            "reply=%r before=%r after=%r"
            % (_field_reply, r_field["before"], r_field["after"]),
        )
    )
    print("FAIL %-36s %r" % ("field partial rename refuses", _field_reply))
else:
    print(
        "PASS %-36s zero-edit refusal, rc=%s unchanged"
        % ("field partial rename refuses", r_field["after"][0])
    )

# Cross-file free function with a legitimate bare intra-module call:
# flat_mod.wrapper calls flat_fn(4) unqualified; main calls flat_mod.flat_fn(5)
# and flat_mod.wrapper().  All three flat_fn references (definition, internal
# bare call, qualified use) must rename; the M5.1.6 member filter had dropped
# the internal call and left wrapper invoking the old name (rc 13 -> build fail).
MOD_MAIN_SRC = (
    "import flat_mod\n"
    "\n"
    "function main() -> int:\n"
    "    return flat_mod.flat_fn(5) + flat_mod.wrapper()\n"
)
MOD_FLAT_SRC = (
    "public function flat_fn(value: int) -> int:\n"
    "    return value + 2\n"
    "\n"
    "public function wrapper() -> int:\n"
    "    return flat_fn(4)\n"
)
MOD_POS = _m515_pos(MOD_MAIN_SRC, "flat_mod.flat_fn", "flat_fn")
r_mod = drive_project(
    {"main.mt": MOD_MAIN_SRC, "flat_mod.mt": MOD_FLAT_SRC},
    "main.mt",
    MOD_POS,
    "renamed_flat_fn",
)
_mod_by = {}
for _uri, _edits in (r_mod.get("changes") or {}).items():
    _name = Path(_uri[7:]).name if _uri.startswith("file://") else _uri
    _mod_by[_name] = _edits
_mod_main = r_mod["applied"].get("main.mt", "")
_mod_flat = r_mod["applied"].get("flat_mod.mt", "")
_mod_ok = (
    r_mod["error"] is None
    and len(r_mod["changes"]) == 2
    and sum(len(v) for v in r_mod["changes"].values()) == 3
    and len(_mod_by.get("main.mt", [])) == 1
    and len(_mod_by.get("flat_mod.mt", [])) == 2
    and "flat_mod.renamed_flat_fn(5) + flat_mod.wrapper()" in _mod_main
    and "function renamed_flat_fn" in _mod_flat
    and "return renamed_flat_fn(4)" in _mod_flat
    and "function wrapper()" in _mod_flat
    and r_mod["before"][0] == 13
    and r_mod["after"][:2] == r_mod["before"][:2]
)
if not _mod_ok:
    FAILURES.append(
        (
            "module internal bare call included",
            "reply=%r before=%r after=%r main=%r flat=%r"
            % (r_mod["reply"], r_mod["before"], r_mod["after"], _mod_main, _mod_flat),
        )
    )
    print("FAIL %-36s %r" % ("module internal bare call included", r_mod["reply"]))
else:
    print(
        "PASS %-36s 3 edits incl internal call, apply+run rc=%s"
        % ("module internal bare call included", r_mod["after"][0])
    )


# ---- M5.1.8: comment placement, destination collision, module constant ----

# P0: a column-zero comment between `extending Sample:` and the method must not
# make an indentation scan mistake the method for a free function.  From either
# cursor the rename edits exactly the method (def + 2 calls); the competing
# local sum and the inner points=9 stay untouched (rc22, not 26).
_m518_tail = (
    "let sum = 5\n    if true:\n        let points = 9\n"
    "        return total + sum + points\n    return total"
)
_m518_cap = METHOD_SRC.replace("return total", _m518_tail)
_m518_comment = _m518_cap.replace("    function sum()", "# docs\n    function sum()")
_m518_comment_want = _m518_comment.replace(".sum()", ".points()").replace(
    "function sum()", "function points()"
)
for _tag, _frag in [("use", "s.sum()"), ("decl", "function sum()")]:
    _pos = _m515_pos(_m518_comment, _frag, "sum")
    _r = drive_project({"main.mt": _m518_comment}, "main.mt", _pos, "points")
    _edits = sum(len(v) for v in (_r["changes"] or {}).values())
    _name = "m518 column-zero comment %s" % _tag
    if (
        not _r["error"]
        and _edits == 3
        and _r["applied"] == {"main.mt": _m518_comment_want}
        and _r["before"][0] == 22
        and _r["after"][0] == 22
    ):
        print("PASS %-36s 3 method edits, local preserved, rc=22" % _name)
    else:
        FAILURES.append(
            (
                _name,
                "reply=%r before=%r after=%r applied=%r"
                % (_r["reply"], _r["before"], _r["after"], _r["applied"]),
            )
        )
        print("FAIL %-36s %r" % (_name, _r["reply"]))

# P1: module constant BONUS -> REWARD restores the exact declaration + bound use
# (the M5.1.7 function-only def_included gate had wrongly refused non-function
# module values); struct-field refusal is covered separately above.
_m518_const = "const BONUS: int = 3\n\nfunction main() -> int:\n    return BONUS\n"
_r = drive_project(
    {"main.mt": _m518_const},
    "main.mt",
    _m515_pos(_m518_const, "const BONUS", "BONUS"),
    "REWARD",
)
_edits = sum(len(v) for v in (_r["changes"] or {}).values())
_m518_const_want = _m518_const.replace("BONUS", "REWARD")
if (
    not _r["error"]
    and _edits == 2
    and _r["applied"] == {"main.mt": _m518_const_want}
    and _r["before"][0] == 3
    and _r["after"][0] == 3
):
    print("PASS %-36s 2 constant edits, rc=3" % "m518 module constant")
else:
    FAILURES.append(
        (
            "m518 module constant",
            "reply=%r applied=%r after=%r" % (_r["reply"], _r["applied"], _r["after"]),
        )
    )
    print("FAIL %-36s %r" % ("m518 module constant", _r["reply"]))

# P0: Sample already declares points(); renaming sum -> points collides in the
# same owner/namespace (two same-signature methods).  Refuse before any edit.
_m518_coll = METHOD_SRC.replace(
    "    function sum()",
    "    function points() -> int:\n        return 5\n\n    function sum()",
)
_r = drive_project({"main.mt": _m518_coll}, "main.mt", METHOD_USE, "points")
if (
    _r["error"]
    and not _r["changes"]
    and not _r["applied"]
    and "rename/incomplete" in str(_r["error"])
    and "result" not in (_r["reply"] or {})
):
    print("PASS %-36s zero-edit rename/incomplete refusal" % "m518 collision refuses")
else:
    FAILURES.append(
        ("m518 collision refuses", "reply=%r changes=%r" % (_r["reply"], _r["changes"]))
    )
    print("FAIL %-36s %r" % ("m518 collision refuses", _r["reply"]))

# Control: the same destination name on a DIFFERENT type must not block the
# rename.  Collision detection is owner/namespace scoped: Other.points is not
# Sample.points, so Sample.sum -> points still edits def + 2 calls.
_m518_ctrl = METHOD_SRC + (
    "\nstruct Other:\n"
    "    v: int\n"
    "\n"
    "extending Other:\n"
    "    function points() -> int:\n"
    "        return this.v\n"
)
_ctrl_pos = _m515_pos(_m518_ctrl, "s.sum()", "sum")
_r = drive_project({"main.mt": _m518_ctrl}, "main.mt", _ctrl_pos, "points")
_edits = sum(len(v) for v in (_r["changes"] or {}).values())
_m518_ctrl_want = _m518_ctrl.replace(".sum()", ".points()").replace(
    "function sum()", "function points()"
)
if (
    not _r["error"]
    and _edits == 3
    and _r["applied"] == {"main.mt": _m518_ctrl_want}
    and _r["before"][0] == 8
    and _r["after"][0] == 8
):
    print(
        "PASS %-36s 3 edits, Other.points not a Sample collision, rc=8"
        % "m518 other-type control"
    )
else:
    FAILURES.append(
        (
            "m518 other-type control",
            "reply=%r applied=%r after=%r" % (_r["reply"], _r["applied"], _r["after"]),
        )
    )
    print("FAIL %-36s %r" % ("m518 other-type control", _r["reply"]))


# ---------------------------------------------------------------------------
# M5.1.9: unified destination validation.  Module constants, free functions and
# static methods must refuse a destination that is already declared in their
# owning namespace or that would be captured by an in-scope local; cursor
# independence and apply+run equivalence are preserved for the positive cases.
# Permanent form of the M5.1.9 review-kit cases (10 rows + order variants).
# ---------------------------------------------------------------------------
def _m519_const(tag, src, pos, new_name, expect_edits_count, expect_rc):
    r = drive_project({"main.mt": src}, "main.mt", pos, new_name)
    edits = sum(len(v) for v in (r["changes"] or {}).values())
    want = src.replace("BONUS", new_name) if "BONUS" in src else src
    if expect_edits_count is None:
        ok = (
            r["error"] is not None
            and not r["changes"]
            and not r["applied"]
            and "rename/incomplete" in str(r["error"])
            and "result" not in (r["reply"] or {})
            and r["before"][0] == expect_rc
            and r["after"][:2] == r["before"][:2]
        )
    else:
        ok = (
            r["error"] is None
            and edits == expect_edits_count
            and r["applied"] == {"main.mt": want}
            and r["before"][0] == expect_rc
            and r["after"][0] == expect_rc
        )
    if ok:
        print(
            "PASS %-36s %s"
            % (tag, "refused" if expect_edits_count is None else "%d edits" % edits)
        )
    else:
        FAILURES.append(
            (
                tag,
                "reply=%r before=%r after=%r applied=%r edits=%d"
                % (r["reply"], r["before"], r["after"], r["applied"], edits),
            )
        )
        print("FAIL %-36s %r" % (tag, r["reply"]))


# constant: safe (no competing binding) restores declaration + use.
_m519_const_src_safe = (
    "const BONUS: int = 3\n\nfunction main() -> int:\n    return BONUS\n"
)
_m519_const(
    "m519 constant safe decl",
    _m519_const_src_safe,
    _m515_pos(_m519_const_src_safe, "const BONUS", "BONUS"),
    "REWARD",
    2,
    3,
)
_m519_const(
    "m519 constant safe use",
    _m519_const_src_safe,
    _m515_pos(_m519_const_src_safe, "return BONUS", "BONUS"),
    "REWARD",
    2,
    3,
)

# capture: a same-named local in the same function captures the use (3 -> would be 9).
_m519_const_src_cap = (
    "const BONUS: int = 3\n\nfunction main() -> int:\n"
    "    let REWARD = 9\n    return BONUS\n"
)
for _frag in ("const BONUS", "return BONUS"):
    _m519_const(
        "m519 constant capture %s" % ("decl" if _frag.startswith("const") else "use"),
        _m519_const_src_cap,
        _m515_pos(_m519_const_src_cap, _frag, "BONUS"),
        "REWARD",
        None,
        3,
    )

# other: a same-named local in an unrelated function must not block.
_m519_const_src_other = (
    _m519_const_src_safe
    + "\nfunction unrelated() -> int:\n    let REWARD = 9\n    return REWARD\n"
)
_m519_const(
    "m519 constant other decl",
    _m519_const_src_other,
    _m515_pos(_m519_const_src_other, "const BONUS", "BONUS"),
    "REWARD",
    2,
    3,
)
_m519_const(
    "m519 constant other use",
    _m519_const_src_other,
    _m515_pos(_m519_const_src_other, "return BONUS", "BONUS"),
    "REWARD",
    2,
    3,
)

# duplicate: a module-level REWARD already exists.
_m519_const_src_dup = (
    "const BONUS: int = 3\nconst REWARD: int = 9\n\n"
    "function main() -> int:\n    return BONUS + REWARD\n"
)
_m519_const("m519 duplicate constant", _m519_const_src_dup, (0, 6), "REWARD", None, 12)

# nested scope: enclosing local captures; a non-enclosing sibling local does not.
_m519_const_src_nested_cap = (
    "const BONUS: int = 3\n\nfunction main() -> int:\n"
    "    if true:\n        let REWARD = 9\n        return BONUS\n"
)
_m519_const(
    "m519 nested capture",
    _m519_const_src_nested_cap,
    _m515_pos(_m519_const_src_nested_cap, "return BONUS", "BONUS"),
    "REWARD",
    None,
    3,
)
_m519_const_src_nested_ok = (
    "const BONUS: int = 3\n\nfunction main() -> int:\n"
    "    if true:\n        let REWARD = 9\n    return BONUS\n"
)
_m519_const(
    "m519 nested non-enclosing",
    _m519_const_src_nested_ok,
    _m515_pos(_m519_const_src_nested_ok, "return BONUS", "BONUS"),
    "REWARD",
    2,
    3,
)

# dirty buffer: an unsaved REWARD local makes the capture refuse.
_r_dirty_cap = drive(
    "const BONUS: int = 3\n\nfunction main() -> int:\n    return BONUS\n",
    _m515_pos(
        "const BONUS: int = 3\n\nfunction main() -> int:\n    return BONUS\n",
        "return BONUS",
        "BONUS",
    ),
    "REWARD",
    dirty_text="const BONUS: int = 3\n\nfunction main() -> int:\n    let REWARD = 9\n    return BONUS\n",
)
expect_refusal("m519 dirty-buffer capture refuses", _r_dirty_cap)

# static method: ordinary rename succeeds; collision with an existing static
# points() refuses (both extension-block orderings).
_m519_static_src = (
    "function main() -> int:\n    return Sample.sum()\n\n"
    "struct Sample:\n    x: int\n\n"
    "extending Sample:\n"
    "    static function points() -> int:\n        return 5\n\n"
    "    static function sum() -> int:\n        return 3\n"
)
_m519_spos = _m515_pos(_m519_static_src, "Sample.sum", "sum")
_r = drive_project({"main.mt": _m519_static_src}, "main.mt", _m519_spos, "new_sum")
_edits = sum(len(v) for v in (_r["changes"] or {}).values())
_want = _m519_static_src.replace("sum()", "new_sum()")
if (
    not _r["error"]
    and _edits == 2
    and _r["applied"] == {"main.mt": _want}
    and _r["before"][0] == 3
    and _r["after"][0] == 3
):
    print("PASS %-36s 2 static edits, rc=3" % "m519 static new_sum")
else:
    FAILURES.append(
        (
            "m519 static new_sum",
            "reply=%r before=%r after=%r applied=%r"
            % (_r["reply"], _r["before"], _r["after"], _r["applied"]),
        )
    )
    print("FAIL %-36s %r" % ("m519 static new_sum", _r["reply"]))
_r = drive_project({"main.mt": _m519_static_src}, "main.mt", _m519_spos, "points")
if (
    _r["error"]
    and not _r["changes"]
    and not _r["applied"]
    and "rename/incomplete" in str(_r["error"])
    and "result" not in (_r["reply"] or {})
):
    print("PASS %-36s zero-edit rename/incomplete refusal" % "m519 static points")
else:
    FAILURES.append(
        ("m519 static points", "reply=%r changes=%r" % (_r["reply"], _r["changes"]))
    )
    print("FAIL %-36s %r" % ("m519 static points", _r["reply"]))

# order variants: instance method before or after the statics must both refuse.
for _tag, _body in [
    ("first", ""),
    ("after", "    function other() -> int:\n        return 1\n\n"),
]:
    _src = (
        "function main() -> int:\n    return Sample.sum()\n\nstruct Sample:\n    x: int\n\n"
        "extending Sample:\n"
        + _body
        + "    static function points() -> int:\n        return 5\n\n"
        "    static function sum() -> int:\n        return 3\n"
    )
    _pos = _m515_pos(_src, "Sample.sum", "sum")
    _r = drive_project({"main.mt": _src}, "main.mt", _pos, "points")
    if (
        _r["error"]
        and not _r["changes"]
        and not _r["applied"]
        and "rename/incomplete" in str(_r["error"])
        and "result" not in (_r["reply"] or {})
        and _r["before"][0] == 3
    ):
        print("PASS %-36s order variant refused" % ("m519 order %s" % _tag))
    else:
        FAILURES.append(
            ("m519 order %s" % _tag, "reply=%r before=%r" % (_r["reply"], _r["before"]))
        )
        print("FAIL %-36s %r" % ("m519 order %s" % _tag, _r["reply"]))

# duplicate free function: score -> points where points already declared.
_m519_dup_fn_src = (
    "function score() -> int:\n    return 3\n\nfunction points() -> int:\n"
    "    return 5\n\nfunction main() -> int:\n    return score()\n"
)
_r = drive_project({"main.mt": _m519_dup_fn_src}, "main.mt", (0, 9), "points")
if (
    _r["error"]
    and not _r["changes"]
    and not _r["applied"]
    and "rename/incomplete" in str(_r["error"])
    and "result" not in (_r["reply"] or {})
    and _r["before"][0] == 3
):
    print("PASS %-36s zero-edit rename/incomplete refusal" % "m519 duplicate function")
else:
    FAILURES.append(
        ("m519 duplicate function", "reply=%r before=%r" % (_r["reply"], _r["before"]))
    )
    print("FAIL %-36s %r" % ("m519 duplicate function", _r["reply"]))

# control: same destination name on a different type must not block.  Sample has
# no `points` of its own, so the only `points` is on Other (different owner);
# Sample.sum -> points must still edit def + the call (rc=3).
_m519_ctrl_base = (
    "function main() -> int:\n    return Sample.sum()\n\n"
    "struct Sample:\n    x: int\n\n"
    "extending Sample:\n"
    "    static function sum() -> int:\n        return 3\n"
)
_m519_ctrl_src = _m519_ctrl_base + (
    "\nstruct Other:\n    v: int\n\n"
    "extending Other:\n    function points() -> int:\n        return this.v\n"
)
_ctrl_pos = _m515_pos(
    _m519_ctrl_src, "s.sum()" if "s.sum()" in _m519_ctrl_src else "Sample.sum()", "sum"
)
_r = drive_project({"main.mt": _m519_ctrl_src}, "main.mt", _ctrl_pos, "points")
_edits = sum(len(v) for v in (_r["changes"] or {}).values())
_want = _m519_ctrl_src.replace("sum()", "points()")
if (
    not _r["error"]
    and _edits == 2
    and _r["applied"] == {"main.mt": _want}
    and _r["before"][0] == 3
    and _r["after"][0] == 3
):
    print(
        "PASS %-36s 2 edits, unrelated owner not a collision, rc=3"
        % "m519 other-type control"
    )
else:
    FAILURES.append(
        (
            "m519 other-type control",
            "reply=%r before=%r after=%r" % (_r["reply"], _r["before"], _r["after"]),
        )
    )
    print("FAIL %-36s %r" % ("m519 other-type control", _r["reply"]))


if FAILURES:
    print("\n%d LSP rename check failure(s):" % len(FAILURES))
    for name, message in FAILURES:
        print("[FAIL] %s: %s" % (name, message))
    sys.exit(1)

print("\nAll LSP rename safety checks passed.")


# --- M5.1.12 cross-document (imports) cases ---
import tempfile as _tmpmod


def _imports_drive(files, entry, position, new_name, exe):
    import json as _j, subprocess as _sp, re as _re

    root = None
    with _tmpmod.TemporaryDirectory() as td:
        root = __import__("pathlib").Path(td)
        for name, text in files.items():
            (root / name).write_text(text)
        frames = []
        rid = [0]

        def add(method, params, request=True):
            obj = dict(jsonrpc="2.0", method=method, params=params)
            if request:
                rid[0] += 1
                obj["id"] = rid[0]
            body = _j.dumps(obj).encode()
            frames.append(b"Content-Length: %d\r\n\r\n" % len(body) + body)

        add("initialize", dict(processId=None, rootUri=root.as_uri(), capabilities={}))
        add("initialized", {}, False)
        for name, text in files.items():
            add(
                "textDocument/didOpen",
                dict(
                    textDocument=dict(
                        uri=(root / name).as_uri(),
                        languageId="milktea",
                        version=1,
                        text=text,
                    )
                ),
                False,
            )
        line, character = position
        add(
            "textDocument/rename",
            dict(
                textDocument=dict(uri=(root / entry).as_uri()),
                position=dict(line=line, character=character),
                newName=new_name,
            ),
        )
        add("shutdown", None)
        add("exit", None, False)
        result = _sp.run(
            [exe, "lsp", "--stdio"],
            cwd=root,
            input=b"".join(frames),
            capture_output=True,
            timeout=30,
        )
        responses = [
            _j.loads(c)
            for c in _re.split(rb"Content-Length: \d+\r\n\r\n", result.stdout)
            if c.strip()
        ]
        reply = None
        for response in responses:
            if "method" in response or response.get("id") != 2:
                continue
            res = response.get("result")
            if "error" in response or (isinstance(res, dict) and "changes" in res):
                reply = response
                break
        changes = {}
        error = (reply or {}).get("error")
        res = (reply or {}).get("result")
        if isinstance(res, dict) and "changes" in res:
            changes = res["changes"]

        def run_entry(e):
            r = _sp.run(
                [exe, "run", "-I", ".", e], cwd=root, capture_output=True, timeout=90
            )
            return [r.returncode, r.stdout.decode(), r.stderr.decode()[:80]]

        before = run_entry("main.mt")
        applied = {}
        if changes:
            for uri, edits in changes.items():
                path = (
                    __import__("pathlib").Path(uri[7:])
                    if uri.startswith("file://")
                    else __import__("pathlib").Path(uri)
                )
                lines = path.read_text().splitlines(True)
                for e in sorted(
                    edits,
                    key=lambda x: (
                        x["range"]["start"]["line"],
                        x["range"]["start"]["character"],
                    ),
                    reverse=True,
                ):
                    s, en = e["range"]["start"], e["range"]["end"]
                    i = s["line"]
                    b = lines[i].encode("utf-16-le")
                    lines[i] = (
                        b[: 2 * s["character"]]
                        + e["newText"].encode("utf-16-le")
                        + b[2 * en["character"] :]
                    ).decode("utf-16-le")
                path.write_text("".join(lines))
                applied[path.name] = path.read_text()
        after = run_entry("main.mt") if changes else before
        return dict(
            reply=reply,
            error=error,
            changes=changes,
            before=before,
            after=after,
            applied=applied,
        )


def _m515_pos(text, frag, token):
    for i, line in enumerate(text.splitlines()):
        if frag in line:
            return (i, line.index(token))
    raise AssertionError(frag)


_ok = True
for pad in [0, 6, 8, 9, 10]:
    for cursor in ["decl", "use"]:
        main = "import flat_mod\n\nfunction main() -> int:\n    return flat_mod.BONUS\n"
        provider = (
            "public const BONUS: int = 3\n\npublic function internal() -> int:\n    return "
            + " " * pad
            + "BONUS + 1\n"
        )
        files = {"main.mt": main, "flat_mod.mt": provider}
        entry = "flat_mod.mt" if cursor == "decl" else "main.mt"
        pos = _m515_pos(
            files[entry],
            "const BONUS" if cursor == "decl" else "flat_mod.BONUS",
            "BONUS",
        )
        r = _imports_drive(files, entry, pos, "REWARD", str(EXE))
        # exe not available here; skip if no exe
        if r is None:
            continue
        ok = r["before"] == r["after"] == [3, "", ""] and r["applied"] == {
            k: v.replace("BONUS", "REWARD") for k, v in files.items()
        }
        print("PASS" if ok else "FAIL", "import-pad%d-%s" % (pad, cursor))
        if not ok:
            _ok = False

# M5.2.1 freshness / isolated selected-span mutation proof (tracked integration)
import subprocess as _sp2, sys as _sys2, os as _os2

_here = _os2.path.dirname(_os2.path.abspath(__file__))
_exe_arg = sys.argv[1] if len(sys.argv) > 1 else "./build/stage2/mtc"
for _name in (
    "rename_m52_lsp_freshness_check.py",
    "rename_m52_lsp_dirty_dep_check.py",
    "rename_m52_lsp_symlink_identity_check.py",
    "rename_m52_prepare_consistency_check.py",
    "rename_m52_lsp_target_alias_check.py",
):
    _r = _sp2.run(
        [_sys2.executable, _os2.path.join(_here, _name), _exe_arg],
        capture_output=True,
        text=True,
    )
    print(_r.stdout.strip())
    if _r.returncode != 0:
        print(_r.stderr.strip())
        sys.exit(1)

if not _ok:
    sys.exit(1)
