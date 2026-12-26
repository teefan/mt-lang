#!/usr/bin/env python3
"""Response-asserting wrapper for tools/rename_cache_isolation.mt (M5.1.15).

The in-process probe drives the REAL rename handler against a warmed
workspace and encodes live-cache preservation as its process exit code
(0 = preserved; 42-48 = a cache/source/binding/diagnostic invariant broke).
Exit code alone, however, does not prove what was EMITTED on the wire.  This
wrapper builds the probe, runs it, captures its framed JSON-RPC stdout, and
asserts:

  * path 1 (normal preview): a successful WorkspaceEdit result with exactly
    two REWARD edits at the known declaration/use ranges;
  * path 2 (explicit test entry point injecting a malformed plan): an error
    response whose message contains `rename/incomplete`, with NO result and
    NO edits (atomic refusal).

It also requires the probe's exit code to be 0 (cache isolation held on both
paths).  Stdlib only.

    tools/rename_cache_isolation_check.py /path/to/mtc

The probe imports the compiler as a library (mtc.lsp.*), so it is built in
amalgamated `--single-file` mode with `-I . -I projects/mtc/src`; the default
split-C backend has a pre-existing unit-ordering typedef issue for such
compiler-importing tool entries (unrelated to rename).
"""
import json
import os
import resource
import subprocess
import sys
import tempfile
from pathlib import Path

if len(sys.argv) != 2:
    print("usage: tools/rename_cache_isolation_check.py /path/to/mtc", file=sys.stderr)
    sys.exit(2)

MTC = Path(sys.argv[1]).resolve()
ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "rename_cache_isolation.mt"

EXIT_MEANING = {
    11: "initial parse failed",
    13: "cache entry missing after success",
    42: "content hash changed after success",
    43: "content hash changed after refusal",
    44: "live source changed",
    45: "BONUS binding missing after success",
    46: "BONUS binding missing after refusal",
    47: "diagnostics changed",
    48: "cache entry missing after refusal",
}


def build_probe(bin_path: Path) -> None:
    cmd = [
        str(MTC), "build", str(TOOL),
        "-I", ".", "-I", "projects/mtc/src",
        "--single-file", "--no-cache",
        "-o", str(bin_path),
    ]
    proc = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=500)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout[-2000:] + "\n" + proc.stderr[-3000:])
        raise SystemExit("failed to build rename_cache_isolation.mt")


def _cap_virtual_memory():
    # mtc-built C binary: cap address space (~20 GiB) against runaway, matching
    # the project's sandbox convention.  Runs in the child after fork.
    try:
        limit = 20 * 1024 * 1024 * 1024
        resource.setrlimit(resource.RLIMIT_AS, (limit, limit))
    except (ValueError, OSError):
        pass


def run_probe(bin_path: Path):
    proc = subprocess.run(
        [str(bin_path)], cwd=ROOT, capture_output=True, timeout=90,
        preexec_fn=_cap_virtual_memory,
    )
    return proc.returncode, proc.stdout, proc.stderr


def parse_frames(data: bytes):
    """Parse Content-Length framed JSON-RPC messages from captured stdout."""
    frames = []
    pos = 0
    while True:
        h = data.find(b"Content-Length:", pos)
        if h < 0:
            break
        # The header block ends at the first blank line.  Search from the
        # header start `h`, not from the first LF: the CRLF separator begins
        # with the CR that precedes that LF, so starting at the LF would skip
        # the match and land on a later frame's separator.
        sep = data.find(b"\r\n\r\n", h)
        if sep >= 0:
            header_block = data[h:sep]
            body_start = sep + 4
        else:
            sep_lf = data.find(b"\n\n", h)
            if sep_lf < 0:
                break
            header_block = data[h:sep_lf]
            body_start = sep_lf + 2
        length = None
        for line in header_block.split(b"\n"):
            if b":" in line:
                key, _, value = line.partition(b":")
                if key.strip().lower() == b"content-length":
                    try:
                        length = int(value.strip())
                    except ValueError:
                        length = None
        if length is None:
            break
        body = data[body_start:body_start + length]
        if len(body) < length:
            break  # truncated final frame
        try:
            frames.append(json.loads(body.decode("utf-8", errors="replace")))
        except json.JSONDecodeError:
            pass
        pos = body_start + length
    return frames


def main():
    with tempfile.TemporaryDirectory() as td:
        bin_path = Path(td) / "rename_cache_isolation"
        print(f"building probe with {MTC} ...")
        build_probe(bin_path)
        rc, out, err = run_probe(bin_path)

    print("--- probe stdout (raw frames) ---")
    sys.stdout.write(out.decode("utf-8", errors="replace"))
    print("---------------------------------")
    if err.strip():
        print("--- probe stderr (tail) ---")
        sys.stderr.write(err.decode("utf-8", errors="replace")[-800:])

    if rc != 0:
        meaning = EXIT_MEANING.get(rc, "unknown")
        raise SystemExit(f"FAIL: probe exit {rc} ({meaning}); cache isolation broken")

    frames = parse_frames(out)
    assert len(frames) >= 2, f"expected >=2 JSON-RPC frames, got {len(frames)}: {out[:400]!r}"

    # Frame 1: successful preview -> WorkspaceEdit with exactly 2 REWARD edits.
    ok = frames[0]
    assert "error" not in ok, f"path1 unexpected error: {ok.get('error')}"
    result = ok.get("result")
    assert isinstance(result, dict) and "changes" in result, f"path1 no WorkspaceEdit result: {ok}"
    changes = result["changes"]
    assert len(changes) == 1, f"path1 expected one URI key, got {list(changes)}"
    uri, edits = next(iter(changes.items()))
    assert len(edits) == 2, f"path1 expected 2 edits, got {len(edits)}"
    for e in edits:
        assert e["newText"] == "REWARD", f"path1 bad newText: {e}"
    ranges = sorted(
        (e["range"]["start"]["line"], e["range"]["start"]["character"],
         e["range"]["end"]["character"])
        for e in edits
    )
    # const BONUS decl (line 0, char 6-11) and the single `return BONUS` use
    # (line 3, char 11-16) in the probe's fixed source.
    assert ranges == [(0, 6, 11), (3, 11, 16)], f"path1 exact ranges mismatch: {ranges}"
    print(f"PASS path1 success: 2 REWARD edits at {ranges} on {uri}")

    # Frame 2: injected malformed plan -> atomic rename/incomplete error, no result.
    bad = frames[1]
    assert "result" not in bad, f"path2 refusal must carry no result: {bad}"
    assert "error" in bad, f"path2 expected error response: {bad}"
    message = bad["error"].get("message", "")
    assert "rename/incomplete" in message, f"path2 not rename/incomplete: {message!r}"
    assert "newText" not in json.dumps(bad), f"path2 refusal must carry zero edits: {bad}"
    print(f"PASS path2 refusal: rename/incomplete, zero edits ({message[:80]}...)")

    print("rename_cache_isolation_check: PASS (exit 0, cache state + emitted responses)")


if __name__ == "__main__":
    main()
