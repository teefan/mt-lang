"""Negative cases for the rename memory harness frame assertions.

Loads the branch's real ``parse_lsp_frames`` without starting the stress
suite and feeds malformed/hostile byte streams.  The parser must skip
unframed bytes and invalid length headers without fabricating an applicable
WorkspaceEdit, recover the real frame after a bad header, and keep the
truncated-frame fail-closed marker.  Mirrors ``diagnostic_control.py``:
exits 0 only when every negative input is handled safely.

Run from the repo root:
    python3 tools/rename_frame_control.py [tools/rename_memory_check.py] [mtc]
"""
import ast
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_TEST = HERE / "rename_memory_check.py"
test = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_TEST
binary = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else Path("tmp/mtc-dev").resolve()

tree = ast.parse(test.read_text())
tree.body = [n for n in tree.body if isinstance(
    n, (ast.ClassDef, ast.FunctionDef, ast.Import, ast.ImportFrom))]
ns = {"EXE": binary, "ORIGINAL_NAME": "BONUS"}
exec(compile(tree, str(test), "exec"), ns)
parse_lsp_frames = ns["parse_lsp_frames"]


def frame(obj):
    body = json.dumps(obj).encode("utf-8")
    return b"Content-Length: %d\r\n\r\n" % len(body) + body


REFUSAL = {
    "jsonrpc": "2.0",
    "id": None,
    "error": {"code": -32603, "message": "rename/incomplete: member after dot"},
}

# 1. Unframed/garbage bytes before a real frame are skipped, not parsed.
out = parse_lsp_frames(b"this is not a frame\n" + frame(REFUSAL))
assert len(out) == 1 and "_parse_error" not in out[0], out
assert out[0]["error"]["message"].startswith("rename/incomplete"), out
assert "result" not in out[0], out
print("PASS: unframed prefix skipped, real refusal frame recovered")

# 1b. Unframed bytes with no frame yield no fabricated message/result.
assert parse_lsp_frames(b"just garbage, no headers") == [], (
    "unframed-only stream must produce no frames")
print("PASS: unframed-only stream yields no fabricated frame")

# 2. An invalid (non-numeric) Content-Length header is skipped; the valid
#    frame immediately after it still parses (no crash, no fake result).
bad_header = b"Content-Length: notanumber\r\n\r\n"
out = parse_lsp_frames(bad_header + frame(REFUSAL))
assert len(out) == 1 and "_parse_error" not in out[0], out
assert out[0]["error"]["message"].startswith("rename/incomplete"), out
assert "result" not in out[0], out
print("PASS: invalid length header skipped, following frame recovered")

# 3. A truncated declared payload fails closed with a parse-error marker
#    instead of silently under-counting a good frame.
out = parse_lsp_frames(b"Content-Length: 100\r\n\r\n" + b"only a few bytes")
assert len(out) == 1 and "_parse_error" in out[0], out
print("PASS: truncated frame reported as a parse error marker")

# 4. Inter-frame unframed bytes between two valid frames are skipped.
out = parse_lsp_frames(frame(REFUSAL) + b"\nGARBAGE\n" + frame(REFUSAL))
assert len(out) == 2 and all("_parse_error" not in f for f in out), out
assert all("result" not in f for f in out), out
print("PASS: inter-frame garbage skipped, both frames recovered")

print("PASS: frame parser negative cases")
